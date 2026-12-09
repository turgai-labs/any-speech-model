#if canImport(AVFAudio)
  import AppleSpeech

  /// Apple's on-device speech synthesis: the system's voices, with no network and no key.
  ///
  /// The voices that sound natural are the enhanced and premium ones, which a person downloads in
  /// Settings › Accessibility › Spoken Content; without them it's the small robotic ones.
  public struct SystemSpeechSynthesisModel: SpeechSynthesisModel, LocalSpeechModel {
    public init() {}

    public var modelID: String { "apple/speech-synthesis" }

    public func availability() async -> SpeechModelAvailability { .ready }

    public func languages() async -> LanguageSupport {
      var seen = Set<String>()
      let tags = AppleSpeechSynthesis.voices().map(\.language).filter { seen.insert($0).inserted }.sorted()
      // A tag Apple gives that isn't BCP 47 is left out of the list.
      return .listed(tags.compactMap { try? Language(tag: $0) })
    }

    public func voices() async throws -> [Voice] {
      try AppleSpeechSynthesis.voices().map { voice throws(SpeechModelError) in try Voice(voice) }
    }

    public func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
      AppleSpeechSynthesis.synthesize(
        utterance.text,
        voice: utterance.voice?.rawValue,
        language: utterance.language?.tag,
        rate: utterance.rate?.multiplier
      )
      .mapAudio()
    }
  }

  extension Voice {
    init(_ voice: AppleVoice) throws(SpeechModelError) {
      do {
        self.init(
          id: Voice.ID(rawValue: voice.identifier),
          name: voice.name,
          language: try Language(tag: voice.language),
          quality: {
            switch voice.quality {
            case .default: .default
            case .enhanced: .enhanced
            case .premium: .premium
            }
          }()
        )
      } catch {
        throw .invalidResponse("The voice \(voice.identifier) has \(error)")
      }
    }
  }

  extension AudioChunk {
    init(_ audio: AppleAudio) throws(SpeechModelError) {
      do {
        self.init(samples: audio.samples, sampleRate: try SampleRate(hertz: audio.sampleRate))
      } catch {
        throw .invalidAudio(error.description)
      }
    }
  }

  extension AppleAudio {
    init(_ chunk: AudioChunk) {
      self.init(samples: chunk.samples, sampleRate: Double(chunk.sampleRate.hertz))
    }
  }

  extension SpeechModelError {
    init(_ error: AppleSpeechError) {
      switch error {
      case .unsupportedDevice: self = .unavailable(.unsupportedDevice)
      case .unsupportedLocale: self = .unavailable(.unsupportedLanguage)
      case .assetsNotInstalled: self = .unavailable(.missingAssets)
      case .audioConversionFailed: self = .invalidAudio("It can't be converted to the format the recognizer takes.")
      case .microphoneUnavailable: self = .invalidAudio("The microphone gives no audio.")
      }
    }

    /// `error` as this domain's, when it's one of Apple speech's.
    static func mapping(_ error: any Error) -> any Error {
      switch error {
      case let apple as AppleSpeechError: SpeechModelError(apple)
      default: error
      }
    }
  }

  extension AsyncThrowingStream where Element == AppleAudio, Failure == any Error {
    func mapAudio() -> AsyncThrowingStream<AudioChunk, any Error> {
      let source = self
      return AsyncThrowingStream<AudioChunk, any Error> { continuation in
        let work = Task {
          do {
            for try await audio in source where !audio.samples.isEmpty {
              continuation.yield(try AudioChunk(audio))
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: SpeechModelError.mapping(error))
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }
  }

  extension AsyncStream where Element == AudioChunk {
    func mapToApple() -> AsyncStream<AppleAudio> {
      let source = self
      return AsyncStream<AppleAudio> { continuation in
        let work = Task {
          for await chunk in source { continuation.yield(AppleAudio(chunk)) }
          continuation.finish()
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }
  }
#endif

#if canImport(Speech) && canImport(AVFAudio)
  import AppleSpeech
  public import Foundation

  /// Apple's on-device speech recognition, with SpeechAnalyzer: recorded and live.
  ///
  /// Its language's model must be installed first, with ``prepare()``: nothing else
  /// downloads it.
  public struct SystemSpeechTranscriptionModel: SpeechTranscriptionModel, LiveSpeechTranscriptionModel, PreparableSpeechModel, LocalSpeechModel {
    public let locale: Locale

    public init(locale: Locale = .current) {
      self.locale = locale
    }

    public var modelID: String { "apple/speech/\(locale.identifier)" }

    public func availability() async -> SpeechModelAvailability {
      SpeechModelAvailability(await AppleTranscription.status(of: locale))
    }

    /// Every language Apple's recognizers have on this device: SpeechTranscriber's, and the ones
    /// only DictationTranscriber has.
    public func languages() async -> LanguageSupport {
      .listed(await AppleTranscription.supportedLocales().compactMap { try? Language(tag: $0.identifier) })
    }

    /// Downloads and installs the model for its language, if it isn't already.
    public func prepare() async throws {
      do {
        try await AppleTranscription.install(locale)
      } catch {
        throw SpeechModelError.mapping(error)
      }
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcript {
      let locale = locale(for: options)
      let segments: [AppleSegment]
      do {
        switch audio {
        case .audio(let chunk):
          segments = try await AppleTranscription.transcribe(AppleAudio(chunk), locale: locale)
        case .file(let url):
          segments = try await AppleTranscription.transcribe(file: url, locale: locale)
        case .encoded(let data, let type):
          let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(type.rawValue)")
          try data.write(to: url)
          defer { try? FileManager.default.removeItem(at: url) }
          segments = try await AppleTranscription.transcribe(file: url, locale: locale)
        }
      } catch {
        throw SpeechModelError.mapping(error)
      }
      return Transcript(
        text: segments.map { $0.text.trimmingWhitespace() }.joined(separator: " "),
        language: options.language ?? (try? Language(tag: locale.identifier)),
        segments: segments.map {
          Transcript.Segment(text: $0.text.trimmingWhitespace(), start: .seconds($0.start), end: .seconds($0.end))
        }
      )
    }

    /// Apple's results as turns: each final result ends one, and the volatile results before it
    /// are its partial text.
    public func transcribe(live audio: AsyncStream<AudioChunk>, options: TranscriptionOptions) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
      let results = AppleTranscription.transcribe(live: audio.mapToApple(), locale: locale(for: options))
      return AsyncThrowingStream { continuation in
        let work = Task {
          do {
            var turn = 1
            for try await result in results {
              switch result {
              case .volatile(let text):
                continuation.yield(.partial(TurnID(String(turn)), text.trimmingWhitespace()))
              case .final(let text):
                continuation.yield(.final(TurnID(String(turn)), text.trimmingWhitespace()))
                turn += 1
              }
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: SpeechModelError.mapping(error))
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }

    private func locale(for options: TranscriptionOptions) -> Locale {
      options.language.map { Locale(identifier: $0.tag) } ?? locale
    }
  }

  extension SpeechModelAvailability {
    init(_ status: AppleTranscriptionStatus) {
      self =
        switch status {
        case .ready: .ready
        case .downloading: .preparing
        case .notInstalled: .missingAssets
        case .unsupportedLocale: .unsupportedLanguage
        case .unsupportedDevice: .unsupportedDevice
        }
    }
  }
#endif
