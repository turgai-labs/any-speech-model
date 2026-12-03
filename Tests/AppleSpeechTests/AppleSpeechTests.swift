#if canImport(Speech) && canImport(AVFAudio)
  import AppleSpeech
  import Foundation
  import Testing

  /// Whether a test may download a model: only when `ANY_SPEECH_INSTALL_ASSETS=1` asks.
  enum Downloads {
    case allowed
    case refused

    static var fromEnvironment: Downloads {
      switch ProcessInfo.processInfo.environment["ANY_SPEECH_INSTALL_ASSETS"] {
      case "1": .allowed
      default: .refused
      }
    }
  }

  /// Whether recognition of `locale` can run: installed for this process, or installed now when
  /// downloads are allowed.
  func recognitionIsReady(_ locale: Locale) async -> Bool {
    switch (await AppleTranscription.status(of: locale), Downloads.fromEnvironment) {
    case (.ready, _):
      return true
    case (.notInstalled, .allowed), (.downloading, .allowed):
      return (try? await AppleTranscription.install(locale)) != nil
    case (.notInstalled, .refused), (.downloading, .refused), (.unsupportedLocale, _), (.unsupportedDevice, _):
      return false
    }
  }

  func englishRecognitionIsReady() async -> Bool { await recognitionIsReady(Locale(identifier: "en_US")) }

  /// These use the device's real voices and recognizer.
  @Suite(.serialized, .timeLimit(.minutes(2))) struct AppleSpeechTests {
    func speak(_ text: String) async throws -> AppleAudio {
      var samples: [Float] = []
      var rate = 0.0
      for try await audio in AppleSpeechSynthesis.synthesize(text, voice: nil, language: "en-US", rate: nil) {
        samples += audio.samples
        rate = audio.sampleRate
      }
      return AppleAudio(samples: samples, sampleRate: rate)
    }

    @Test func aVoiceSpeaks() async throws {
      let audio = try await speak("Hello there.")
      #expect(audio.sampleRate > 0)
      #expect(audio.samples.count > Int(audio.sampleRate / 4))
      #expect(audio.samples.contains { abs($0) > 0.01 })
    }

    @Test func languagesOnlyDictationHasAreFoundToo() async {
      let locales = await AppleTranscription.supportedLocales().map(\.identifier)
      #expect(locales.contains("en_US"))
      // Whatever either recognizer has is listed, once each.
      #expect(Set(locales).count == locales.count)
    }

    @Test func thereAreVoices() {
      #expect(!AppleSpeechSynthesis.voices().isEmpty)
      #expect(AppleSpeechSynthesis.bestVoice(for: "en")?.language.hasPrefix("en") == true)
    }

    @Test(.enabled("English recognition is installed", englishRecognitionIsReady))
    func whatIsSpokenIsRecognized() async throws {
      let audio = try await speak("The quick brown fox jumps over the lazy dog.")
      let segments = try await AppleTranscription.transcribe(audio, locale: Locale(identifier: "en_US"))
      let text = segments.map(\.text).joined(separator: " ").lowercased()
      #expect(text.contains("fox"))
      #expect(text.contains("dog"))
    }

    @Test(.enabled("English recognition is installed", englishRecognitionIsReady))
    func liveAudioIsRecognizedAsItArrives() async throws {
      let audio = try await speak("Testing live speech recognition today.")
      let chunks = AsyncStream<AppleAudio> { continuation in
        for start in stride(from: 0, to: audio.samples.count, by: 2_205) {
          continuation.yield(AppleAudio(samples: Array(audio.samples[start..<min(start + 2_205, audio.samples.count)]), sampleRate: audio.sampleRate))
        }
        continuation.finish()
      }
      var finals: [String] = []
      for try await result in AppleTranscription.transcribe(live: chunks, locale: Locale(identifier: "en_US")) {
        switch result {
        case .final(let text): finals.append(text)
        case .volatile: continue
        }
      }
      #expect(finals.joined(separator: " ").lowercased().contains("recognition"))
    }
  }
#endif
