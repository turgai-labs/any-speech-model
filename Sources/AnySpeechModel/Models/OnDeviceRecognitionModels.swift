#if AnySpeechRecognizer
  import OnDeviceRecognition
  import Foundation

  /// NVIDIA's Parakeet on the device, with AnySpeechRecognizer: recorded and live.
  ///
  /// Its model is installed with ``prepare()``: nothing else downloads it. It tells the
  /// language itself, so a transcription's language option doesn't change it.
  public struct ParakeetSpeechTranscriptionModel: SpeechTranscriptionModel, LiveSpeechTranscriptionModel, PreparableSpeechModel, LocalSpeechModel {
    public enum Variant: Sendable {
      /// 25 European languages, English, German and Russian among them.
      case v3
      /// A larger English model.
      case ultra
      /// One model for recorded and live English.
      case unified
    }

    public let variant: Variant

    public init(variant: Variant = .v3) {
      self.variant = variant
    }

    public var modelID: String { "parakeet/\(variant)" }

    public func availability() async -> SpeechModelAvailability {
      SpeechModelAvailability(await OnDeviceRecognition.status(of: recognizer))
    }

    /// The model doesn't list its languages: v3 hears 25 European ones.
    public func languages() async -> LanguageSupport { .unlisted }

    /// Downloads and installs its model, if it isn't already.
    public func prepare() async throws {
      try await recognizing { try await OnDeviceRecognition.install(recognizer) }
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcript {
      try await OnDeviceTranscription.transcribe(audio, with: recognizer, language: nil)
    }

    public func transcribe(live audio: AsyncStream<AudioChunk>, options: TranscriptionOptions) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
      OnDeviceTranscription.live(audio, with: recognizer)
    }

    private var recognizer: Recognizer {
      .parakeet({
        switch variant {
        case .v3: .v3
        case .ultra: .ultra
        case .unified: .unified
        }
      }())
    }
  }

  /// Alibaba's Qwen3-ASR on the device, with AnySpeechRecognizer: recorded audio, 30 languages,
  /// Russian and German among them.
  ///
  /// Its model is installed with ``prepare()``: nothing else downloads it.
  public struct QwenSpeechTranscriptionModel: SpeechTranscriptionModel, PreparableSpeechModel, LocalSpeechModel {
    public enum Variant: Sendable {
      /// 0.6 billion parameters.
      case small
      /// 1.7 billion parameters.
      case large
    }

    public let variant: Variant
    /// The language it hears, or `nil` for it to tell.
    public let language: Language?

    /// - Throws: ``ValidationError/unsupportedLanguage(_:)`` for a language Qwen doesn't hear.
    public init(variant: Variant = .large, language: Language? = nil) throws(ValidationError) {
      if let language { try Self.check(language) }
      self.variant = variant
      self.language = language
    }

    public var modelID: String { "qwen3-asr/\(variant)" }

    public func availability() async -> SpeechModelAvailability {
      SpeechModelAvailability(await OnDeviceRecognition.status(of: recognizer(language: language)))
    }

    public func languages() async -> LanguageSupport {
      .listed(Recognizer.qwenLanguages.sorted().compactMap { try? Language(tag: $0) })
    }

    /// Downloads and installs its model, if it isn't already.
    public func prepare() async throws {
      try await recognizing { try await OnDeviceRecognition.install(recognizer(language: language)) }
    }

    /// A transcription's language, when it gives one, is heard instead of the model's own.
    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcript {
      let heard = options.language ?? language
      if let heard {
        do { try Self.check(heard) } catch { throw SpeechModelError.invalid(error) }
      }
      return try await OnDeviceTranscription.transcribe(audio, with: recognizer(language: heard), language: heard)
    }

    private func recognizer(language: Language?) -> Recognizer {
      .qwen(
        {
          switch variant {
          case .small: .small
          case .large: .large
          }
        }(), language: language?.code)
    }

    private static func check(_ language: Language) throws(ValidationError) {
      guard Recognizer.qwenLanguages.contains(language.code) else { throw .unsupportedLanguage(language.tag) }
    }
  }

  /// What both models do with the recognizers, mapped to this domain.
  enum OnDeviceTranscription {
    static func transcribe(_ audio: AudioInput, with recognizer: Recognizer, language: Language?) async throws -> Transcript {
      let segments: [RecognizedSegment] = try await recognizing {
        switch audio {
        case .audio(let chunk):
          return try await OnDeviceRecognition.transcribe(chunk.samples, sampleRate: Double(chunk.sampleRate.hertz), with: recognizer)
        case .file(let url):
          return try await OnDeviceRecognition.transcribe(file: url, with: recognizer)
        case .encoded(let data, let type):
          let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(type.rawValue)")
          try data.write(to: url)
          defer { try? FileManager.default.removeItem(at: url) }
          return try await OnDeviceRecognition.transcribe(file: url, with: recognizer)
        }
      }
      return Transcript(
        text: segments.map { $0.text.trimmingWhitespace() }.joined(separator: " "),
        language: language,
        segments: segments.map {
          Transcript.Segment(text: $0.text.trimmingWhitespace(), start: .seconds($0.start), end: .seconds($0.end))
        }
      )
    }

    /// Results as turns: each final result ends one, and the volatile results before it are its
    /// partial text.
    static func live(_ audio: AsyncStream<AudioChunk>, with recognizer: Recognizer) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
      let samples = AsyncStream<(samples: [Float], sampleRate: Double)> { continuation in
        let work = Task {
          for await chunk in audio { continuation.yield((chunk.samples, Double(chunk.sampleRate.hertz))) }
          continuation.finish()
        }
        continuation.onTermination = { _ in work.cancel() }
      }
      let results = OnDeviceRecognition.transcribe(live: samples, with: recognizer)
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
          } catch let error as RecognizerError {
            continuation.finish(throwing: SpeechModelError(error))
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }
  }

  /// Runs `work`, with the recognizers' errors as this domain's.
  private func recognizing<Value>(_ work: () async throws -> Value) async throws -> Value {
    do {
      return try await work()
    } catch let error as RecognizerError {
      throw SpeechModelError(error)
    }
  }

  extension SpeechModelError {
    init(_ error: RecognizerError) {
      switch error {
      case .notInstalled: self = .unavailable(.missingAssets)
      case .notLive: self = .invalidAudio("The model hears only recorded audio.")
      case .unsupportedLanguage: self = .unavailable(.unsupportedLanguage)
      case .unsupportedDevice: self = .unavailable(.unsupportedDevice)
      case .audioConversionFailed: self = .invalidAudio("It can't be made into a buffer the recognizer takes.")
      }
    }
  }

  extension SpeechModelAvailability {
    init(_ status: RecognizerStatus) {
      self =
        switch status {
        case .ready: .ready
        case .preparing: .preparing
        case .notInstalled: .missingAssets
        case .unsupportedLanguage: .unsupportedLanguage
        case .unsupportedDevice: .unsupportedDevice
        }
    }
  }
#endif
