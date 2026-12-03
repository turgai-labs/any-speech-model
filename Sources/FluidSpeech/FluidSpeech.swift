#if FluidAudio
  import FluidAudio

  /// Samples an on-device voice made, at its rate.
  public struct FluidAudioOutput: Sendable {
    public let samples: [Float]
    public let sampleRate: Int
  }

  /// Why an on-device voice couldn't speak.
  public enum FluidSpeechError: Error, Equatable, Sendable {
    /// Its model isn't loaded: prepare it first.
    case notPrepared
    case unsupportedLanguage(String)
    case unknownVoice(String)
  }

  /// An engine's model in this process: being loaded, or loaded.
  ///
  /// Loading is kept as a task, so two callers preparing at once share one load.
  enum Slot<Engine: Sendable>: Sendable {
    case loading(Task<Engine, any Error>)
    case loaded(Engine)

    var engine: Engine {
      get async throws {
        switch self {
        case .loading(let task): try await task.value
        case .loaded(let engine): engine
        }
      }
    }
  }

  /// Whether an engine's model is ready in this process.
  public enum EngineState: Equatable, Sendable {
    case notLoaded
    case loading
    case loaded
  }

  // MARK: - Kokoro

  /// Kokoro-82M's languages, each a model of its own.
  public enum KokoroLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case mandarin = "zh"
    case japanese = "ja"
    case spanish = "es"
    case french = "fr"

    var variant: KokoroAneVariant {
      switch self {
      case .english: .english
      case .mandarin: .mandarin
      case .japanese: .japanese
      case .spanish: .spanish
      case .french: .french
      }
    }

    public var voices: [String] {
      switch self {
      case .english: KokoroAneConstants.englishVoices
      case .mandarin: KokoroAneConstants.mandarinVoices
      case .japanese: KokoroAneConstants.japaneseVoices
      case .spanish: KokoroAneConstants.spanishVoices
      case .french: KokoroAneConstants.frenchVoices
      }
    }

    public var defaultVoice: String { variant.defaultVoice }
  }

  /// Kokoro-82M on the Neural Engine: what's loaded, and speaking with it.
  ///
  /// Its text goes through Kokoro's own front end, which reads numbers, dates and money aloud.
  public actor Kokoro {
    public static let shared = Kokoro()

    private var slots: [KokoroLanguage: Slot<KokoroAneManager>] = [:]

    public func state(_ language: KokoroLanguage) -> EngineState {
      switch slots[language] {
      case .none: .notLoaded
      case .loading: .loading
      case .loaded: .loaded
      }
    }

    /// Downloads the language's model if it isn't on the device, and loads it.
    public func prepare(_ language: KokoroLanguage) async throws {
      let slot: Slot<KokoroAneManager>
      switch slots[language] {
      case .some(let existing):
        slot = existing
      case .none:
        slot = .loading(
          Task {
            let manager = KokoroAneManager(variant: language.variant)
            try await manager.initialize()
            return manager
          })
        slots[language] = slot
      }
      do {
        slots[language] = .loaded(try await slot.engine)
      } catch {
        slots[language] = nil
        throw error
      }
    }

    /// `text` spoken by `voice`, at `speed` times its usual pace.
    public func synthesize(_ text: String, language: KokoroLanguage, voice: String?, speed: Float) async throws -> FluidAudioOutput {
      if let voice, !language.voices.contains(voice) { throw FluidSpeechError.unknownVoice(voice) }
      guard case .loaded(let manager) = slots[language] else { throw FluidSpeechError.notPrepared }
      let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: speed)
      return FluidAudioOutput(samples: result.samples, sampleRate: result.sampleRate)
    }
  }

  // MARK: - Supertonic

  /// Supertonic 3's preset voices.
  public enum SupertonicPreset: String, CaseIterable, Sendable {
    case f1 = "F1", f2 = "F2", f3 = "F3", f4 = "F4", f5 = "F5"
    case m1 = "M1", m2 = "M2", m3 = "M3", m4 = "M4", m5 = "M5"

    var voice: Supertonic3Voice {
      switch self {
      case .f1: .f1
      case .f2: .f2
      case .f3: .f3
      case .f4: .f4
      case .f5: .f5
      case .m1: .m1
      case .m2: .m2
      case .m3: .m3
      case .m4: .m4
      case .m5: .m5
      }
    }
  }

  /// Supertonic 3 on the Neural Engine: one model for 31 languages.
  public actor Supertonic {
    public static let shared = Supertonic()

    /// ISO 639-1 codes it speaks.
    public static let languages: [String] = Supertonic3Constants.availableLanguages.filter { $0 != "na" }

    /// The model and every preset's style, loaded together.
    struct Engine: Sendable {
      let manager: Supertonic3Manager
      let styles: [SupertonicPreset: Supertonic3VoiceStyle]
    }

    private var slot: Slot<Engine>?

    public var state: EngineState {
      switch slot {
      case .none: .notLoaded
      case .loading: .loading
      case .loaded: .loaded
      }
    }

    /// Downloads the model and its preset voices if they aren't on the device, and loads them.
    public func prepare() async throws {
      let current: Slot<Engine>
      switch slot {
      case .some(let existing):
        current = existing
      case .none:
        current = .loading(
          Task {
            let manager = Supertonic3Manager()
            try await manager.initialize()
            var styles: [SupertonicPreset: Supertonic3VoiceStyle] = [:]
            for preset in SupertonicPreset.allCases {
              styles[preset] = try await Supertonic3ResourceDownloader.loadVoiceStyle(preset.voice)
            }
            return Engine(manager: manager, styles: styles)
          })
        slot = current
      }
      do {
        slot = .loaded(try await current.engine)
      } catch {
        slot = nil
        throw error
      }
    }

    /// `text` in `language` spoken by `preset`, at `speed` times its usual pace.
    public func synthesize(_ text: String, language: String, preset: SupertonicPreset, speed: Float) async throws -> FluidAudioOutput {
      guard Self.languages.contains(language) else { throw FluidSpeechError.unsupportedLanguage(language) }
      guard case .loaded(let engine) = slot, let style = engine.styles[preset] else { throw FluidSpeechError.notPrepared }
      let audio = try await engine.manager.synthesize(
        text: text, language: language, style: style, speed: Supertonic3Constants.defaultSpeed * speed)
      return FluidAudioOutput(samples: audio.samples, sampleRate: Supertonic3Constants.sampleRate)
    }
  }
#endif
