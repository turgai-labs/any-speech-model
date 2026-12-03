#if AnySpeechRecognizer && canImport(AVFAudio)
  import AnySpeechModel
  import Foundation
  import Testing

  /// Apple's voice speaks; an on-device recognizer hears it back. They download their models
  /// (Parakeet, Qwen3-ASR 0.6B), so they run only when `ANY_SPEECH_INSTALL_ASSETS=1` asks.
  @Suite(.serialized, .timeLimit(.minutes(20)), .enabled("Model downloads are allowed", { Downloads.areAllowed }))
  struct OnDeviceRecognitionTests {
    func heard(_ text: String, language: String, by model: some SpeechTranscriptionModel) async throws -> String {
      let audio = try await SpeechSynthesisSession(model: SystemSpeechSynthesisModel(), language: try Language(tag: language))
        .synthesize(text)
      let heard = try await model.transcribe(.audio(audio), options: TranscriptionOptions()).text
      print("[\(model.modelID)] said: \(text)\n  heard: \(heard)")
      return heard.lowercased()
    }

    @Test func parakeetHearsEnglish() async throws {
      let model = ParakeetSpeechTranscriptionModel()
      if await model.availability() != .ready { try await model.installAssets() }
      #expect(await model.availability() == .ready)
      let heard = try await heard("The quick brown fox jumps over the lazy dog.", language: "en-US", by: model)
      #expect(heard.contains("fox"))
      #expect(heard.contains("dog"))
    }

    @Test func parakeetHearsLiveAudio() async throws {
      let model = ParakeetSpeechTranscriptionModel()
      if await model.availability() != .ready { try await model.installAssets() }
      let audio = try await SpeechSynthesisSession(model: SystemSpeechSynthesisModel(), language: try Language(tag: "en-US"))
        .synthesize("Testing live speech recognition today.")
      let chunks = AsyncStream<AudioChunk> { continuation in
        for start in stride(from: 0, to: audio.samples.count, by: 2_205) {
          continuation.yield(
            AudioChunk(samples: Array(audio.samples[start..<min(start + 2_205, audio.samples.count)]), sampleRate: audio.sampleRate))
        }
        continuation.finish()
      }
      var transcript = LiveTranscript()
      for try await event in LiveTranscriptionSession(model: model).transcribe(chunks) { transcript.apply(event) }
      print("[parakeet live] heard: \(transcript.text)")
      #expect(transcript.text.lowercased().contains("recognition"))
    }

    @Test func qwenHearsRussianNumbers() async throws {
      let model = try QwenSpeechTranscriptionModel(variant: .small, language: Language(tag: "ru"))
      if await model.availability() != .ready { try await model.installAssets() }
      let heard = try await heard("У меня есть 25 яблок и 3 банана.", language: "ru-RU", by: model)
      #expect(heard.contains("яблок"))
      #expect(heard.contains("25") || heard.contains("двадцать пять"))
    }

    @Test func qwenRefusesALanguageItDoesntHear() {
      #expect(throws: ValidationError.unsupportedLanguage("haw")) { try QwenSpeechTranscriptionModel(language: Language(tag: "haw")) }
    }
  }
#endif
