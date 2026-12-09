#if FluidAudio
  import FluidSpeech

  /// Kokoro-82M on the device: a natural voice with no network, in one language per model.
  ///
  /// About 325 MB, downloaded by ``prepare()`` the first time and loaded by it each launch.
  /// It reads numbers, dates and money aloud itself.
  public struct KokoroSpeechSynthesisModel: SpeechSynthesisModel, PreparableSpeechModel, LocalSpeechModel {
    public enum Language: CaseIterable, Sendable {
      case english, mandarin, japanese, spanish, french
    }

    public let language: Language

    public init(language: Language = .english) {
      self.language = language
    }

    public var modelID: String { "kokoro-82m/\(kokoro.rawValue)" }

    public func availability() async -> SpeechModelAvailability {
      SpeechModelAvailability(await Kokoro.shared.state(kokoro))
    }

    public func languages() async -> LanguageSupport {
      .listed((try? AnySpeechModel.Language(tag: kokoro.rawValue)).map { [$0] } ?? [])
    }

    /// Downloads the model if it isn't on the device, and loads it.
    public func prepare() async throws {
      try await Kokoro.shared.prepare(kokoro)
    }

    public func voices() async throws -> [Voice] {
      kokoro.voices.map { Voice(id: Voice.ID(rawValue: $0), name: $0, language: try? AnySpeechModel.Language(tag: kokoro.rawValue)) }
    }

    public func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
      let language = kokoro
      return speaking {
        try await Kokoro.shared.synthesize(
          utterance.text, language: language, voice: utterance.voice?.rawValue, speed: Float(utterance.rate?.multiplier ?? 1))
      }
    }

    private var kokoro: KokoroLanguage {
      switch language {
      case .english: .english
      case .mandarin: .mandarin
      case .japanese: .japanese
      case .spanish: .spanish
      case .french: .french
      }
    }
  }

  /// Supertonic 3 on the device: one model, 31 languages, from English and German to Russian and
  /// Ukrainian.
  ///
  /// About 400 MB, downloaded by ``prepare()`` the first time and loaded by it each launch.
  public struct SupertonicSpeechSynthesisModel: SpeechSynthesisModel, PreparableSpeechModel, LocalSpeechModel {
    public enum Preset: String, CaseIterable, Sendable {
      case f1 = "F1", f2 = "F2", f3 = "F3", f4 = "F4", f5 = "F5"
      case m1 = "M1", m2 = "M2", m3 = "M3", m4 = "M4", m5 = "M5"
    }

    /// The language an utterance that names none is in.
    public let language: Language
    /// The voice an utterance that names none is spoken with.
    public let preset: Preset

    /// - Throws: ``ValidationError/unsupportedLanguage(_:)`` for a language Supertonic doesn't speak.
    public init(language: Language, preset: Preset = .m1) throws(ValidationError) {
      guard Supertonic.languages.contains(language.code) else { throw .unsupportedLanguage(language.tag) }
      self.language = language
      self.preset = preset
    }

    public var modelID: String { "supertonic-3" }

    public func availability() async -> SpeechModelAvailability {
      SpeechModelAvailability(await Supertonic.shared.state)
    }

    public func languages() async -> LanguageSupport {
      .listed(Supertonic.languages.compactMap { try? Language(tag: $0) })
    }

    /// Downloads the model and its voices if they aren't on the device, and loads them.
    public func prepare() async throws {
      try await Supertonic.shared.prepare()
    }

    public func voices() async throws -> [Voice] {
      Preset.allCases.map { Voice(id: Voice.ID(rawValue: $0.rawValue), name: $0.rawValue) }
    }

    public func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
      let language = (utterance.language ?? language).code
      let preset = preset
      return speaking {
        let chosen: SupertonicPreset
        switch utterance.voice {
        case .none:
          chosen = SupertonicPreset(preset)
        case .some(let id):
          guard let named = Preset(rawValue: id.rawValue.uppercased()) else { throw SpeechModelError.invalid(.unknownVoice(id.rawValue)) }
          chosen = SupertonicPreset(named)
        }
        return try await Supertonic.shared.synthesize(
          utterance.text, language: language, preset: chosen, speed: Float(utterance.rate?.multiplier ?? 1))
      }
    }
  }

  extension SupertonicPreset {
    init(_ preset: SupertonicSpeechSynthesisModel.Preset) {
      switch preset {
      case .f1: self = .f1
      case .f2: self = .f2
      case .f3: self = .f3
      case .f4: self = .f4
      case .f5: self = .f5
      case .m1: self = .m1
      case .m2: self = .m2
      case .m3: self = .m3
      case .m4: self = .m4
      case .m5: self = .m5
      }
    }
  }

  extension SpeechModelAvailability {
    init(_ state: EngineState) {
      self =
        switch state {
        case .loaded: .ready
        case .loading: .preparing
        case .notLoaded: .notPrepared
        }
    }
  }

  extension SpeechModelError {
    init(_ error: FluidSpeechError) {
      switch error {
      case .notPrepared: self = .unavailable(.notPrepared)
      case .unsupportedLanguage(let language): self = .invalid(.unsupportedLanguage(language))
      case .unknownVoice(let voice): self = .invalid(.unknownVoice(voice))
      }
    }
  }

  /// The audio `synthesize` makes, as a stream of one chunk, with the engine's errors as this
  /// domain's.
  private func speaking(_ synthesize: @escaping @Sendable () async throws -> FluidAudioOutput) -> AsyncThrowingStream<AudioChunk, any Error> {
    AsyncThrowingStream { continuation in
      let work = Task {
        do {
          let output = try await synthesize()
          let rate: SampleRate
          do throws(ValidationError) {
            rate = try SampleRate(hertz: output.sampleRate)
          } catch {
            throw SpeechModelError.engineFailed(error.description)
          }
          continuation.yield(AudioChunk(samples: output.samples, sampleRate: rate))
          continuation.finish()
        } catch let error as FluidSpeechError {
          continuation.finish(throwing: SpeechModelError(error))
        } catch let error as SpeechModelError {
          continuation.finish(throwing: error)
        } catch {
          continuation.finish(throwing: SpeechModelError.engineFailed(String(describing: error)))
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }
#endif
