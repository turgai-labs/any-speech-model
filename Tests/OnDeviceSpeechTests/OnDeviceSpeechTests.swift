#if FluidAudio && canImport(Speech)
  import AnySpeechModel
  import Foundation
  import Testing

  /// Whether these may download models (Kokoro ~325 MB, Supertonic ~400 MB, Apple's recognizers):
  /// only when `ANY_SPEECH_INSTALL_ASSETS=1` asks.
  enum Downloads {
    case allowed
    case refused

    static var fromEnvironment: Downloads {
      switch ProcessInfo.processInfo.environment["ANY_SPEECH_INSTALL_ASSETS"] {
      case "1": .allowed
      default: .refused
      }
    }

    static var areAllowed: Bool {
      switch fromEnvironment {
      case .allowed: true
      case .refused: false
      }
    }
  }

  /// Speaks with an on-device voice, then hears it with Apple's recognizer: what comes back shows
  /// whether the voice read the numbers.
  @Suite(.serialized, .timeLimit(.minutes(20)), .enabled("Model downloads are allowed", { Downloads.areAllowed }))
  struct OnDeviceSpeechTests {
    func roundTrip(_ text: String, with model: some SpeechSynthesisModel, language: String) async throws -> String {
      let tag = try Language(tag: language)
      let audio = try await SpeechSynthesisSession(model: model, language: tag).synthesize(text)
      #expect(audio.duration > .milliseconds(500))
      let recognizer = SystemSpeechTranscriptionModel(locale: Locale(identifier: language))
      switch await recognizer.availability() {
      case .ready: break
      default: try await recognizer.installAssets()
      }
      let heard = try await recognizer.transcribe(.audio(audio), options: TranscriptionOptions()).text
      print("[\(model.modelID) \(language)] said: \(text)\n  heard: \(heard)")
      return heard.lowercased()
    }

    @Test func kokoroReadsEnglishNumbers() async throws {
      let model = KokoroSpeechSynthesisModel(language: .english)
      try await model.prepare()
      #expect(await model.availability() == .ready)
      let heard = try await roundTrip("I bought 25 apples for $3.50 on March 3rd.", with: model, language: "en_US")
      #expect(heard.contains("25") || heard.contains("twenty-five") || heard.contains("twenty five"))
    }

    @Test func supertonicReadsGermanNumbers() async throws {
      let model = try SupertonicSpeechSynthesisModel(language: Language(tag: "de"), preset: .f1)
      try await model.prepare()
      let heard = try await roundTrip("Ich habe 25 Äpfel und 3 Bananen gekauft.", with: model, language: "de_DE")
      #expect(heard.contains("25") || heard.contains("fünfundzwanzig"))
    }

    @Test func supertonicReadsRussianNumbers() async throws {
      let model = try SupertonicSpeechSynthesisModel(language: Language(tag: "ru"), preset: .m1)
      try await model.prepare()
      let heard = try await roundTrip("У меня есть 25 яблок и 3 банана.", with: model, language: "ru_RU")
      #expect(heard.contains("25") || heard.contains("двадцать пять"))
    }

    @Test func aLanguageSupertonicDoesntSpeakIsRefused() {
      #expect(throws: ValidationError.unsupportedLanguage("haw")) { try SupertonicSpeechSynthesisModel(language: Language(tag: "haw")) }
    }
  }
#endif
