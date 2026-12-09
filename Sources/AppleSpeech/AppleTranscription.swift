#if canImport(Speech) && canImport(AVFAudio)
  import AVFAudio
  import CoreMedia
  public import Foundation
  import Speech
  import Synchronization

  /// A stretch of recognized text, with where it is in the audio.
  public struct AppleSegment: Equatable, Sendable {
    public let text: String
    /// Seconds from the start.
    public let start: Double
    public let end: Double
  }

  /// A live result: volatile text replaces the volatile text before it, until final text comes.
  public enum AppleLiveResult: Equatable, Sendable {
    case volatile(String)
    case final(String)
  }

  /// Whether Apple's speech recognition can transcribe a language now.
  public enum AppleTranscriptionStatus: Equatable, Sendable {
    case ready
    /// Its model is downloading.
    case downloading
    /// Its model can be installed, and isn't.
    case notInstalled
    case unsupportedLocale
    case unsupportedDevice
  }

  /// Apple's on-device speech recognition, with SpeechAnalyzer.
  ///
  /// A language is transcribed by `SpeechTranscriber` where it has the language, and by
  /// `DictationTranscriber` where only it does, such as Russian. Nothing here downloads a model
  /// but ``install(_:)``.
  public enum AppleTranscription {
    public static func status(of locale: Locale) async -> AppleTranscriptionStatus {
      let recognizer: Recognizer
      do {
        recognizer = try await Recognizer.find(for: locale)
      } catch .unsupportedDevice {
        return .unsupportedDevice
      } catch {
        return .unsupportedLocale
      }
      switch await AssetInventory.status(forModules: [recognizer.module(.recorded).module]) {
      case .installed: return .ready
      case .downloading: return .downloading
      case .supported: return .notInstalled
      case .unsupported: return .unsupportedLocale
      @unknown default: return .unsupportedDevice
      }
    }

    /// Every locale either recognizer has, on this device and system.
    public static func supportedLocales() async -> [Locale] {
      let transcriber = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
      let dictation = await DictationTranscriber.supportedLocales
      var seen = Set<String>()
      return (transcriber + dictation).filter { seen.insert($0.identifier).inserted }
    }

    /// Downloads and installs the model for `locale`, if it isn't already.
    public static func install(_ locale: Locale) async throws {
      let module = try await Recognizer.find(for: locale).module(.recorded).module
      try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
    }

    /// The text of an audio file, in segments.
    public static func transcribe(file url: URL, locale: Locale) async throws -> [AppleSegment] {
      let (module, results) = try await ready(locale).module(.recorded)
      let analyzer = SpeechAnalyzer(modules: [module])
      async let segments = collect(results)
      do {
        let file = try AVAudioFile(forReading: url)
        try await finish(analyzer, through: try await analyzer.analyzeSequence(from: file))
      } catch {
        await analyzer.cancelAndFinishNow()
        throw error
      }
      return try await segments
    }

    /// The text of audio in memory, in segments.
    public static func transcribe(_ audio: AppleAudio, locale: Locale) async throws -> [AppleSegment] {
      let (module, results) = try await ready(locale).module(.recorded)
      guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
        throw AppleSpeechError.audioConversionFailed
      }
      guard let buffer = try AudioConverter(target: format).convert(audio) else { return [] }
      let analyzer = SpeechAnalyzer(modules: [module])
      async let segments = collect(results)
      let input = AsyncStream<AnalyzerInput> { continuation in
        continuation.yield(AnalyzerInput(buffer: buffer))
        continuation.finish()
      }
      do {
        try await finish(analyzer, through: try await analyzer.analyzeSequence(input))
      } catch {
        await analyzer.cancelAndFinishNow()
        throw error
      }
      return try await segments
    }

    /// How long a turn's text stays as it is before a recognizer that doesn't end turns itself is
    /// taken to have heard a pause.
    static let pause: Duration = .milliseconds(1500)

    /// The text of audio as it's heard: volatile results as words come, each replaced until a
    /// final one. It ends once the audio does and the last of it is final.
    ///
    /// SpeechTranscriber ends a turn itself, at a pause. DictationTranscriber doesn't: it goes on
    /// with one turn until the audio ends. So for it a turn is ended here, once its text hasn't
    /// changed for ``pause``: what's been heard is made final, and what's said next is another.
    public static func transcribe(live audio: AsyncStream<AppleAudio>, locale: Locale) -> AsyncThrowingStream<AppleLiveResult, any Error> {
      AsyncThrowingStream { continuation in
        let work = Task {
          do {
            let recognizer = try await ready(locale)
            let (module, results) = recognizer.module(.live)
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
              throw AppleSpeechError.audioConversionFailed
            }
            let analyzer = SpeechAnalyzer(modules: [module])
            let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream()
            try await analyzer.start(inputSequence: inputs)
            // When the turn being heard last changed: none while none is.
            let changed = Mutex<ContinuousClock.Instant?>(nil)
            try await withThrowingTaskGroup { group in
              group.addTask {
                for try await result in results {
                  switch result.finality {
                  case .volatile:
                    changed.withLock { $0 = .now }
                    continuation.yield(.volatile(result.text))
                  case .final:
                    changed.withLock { $0 = nil }
                    continuation.yield(.final(result.text))
                  }
                }
              }
              if case .dictation = recognizer {
                group.addTask {
                  // A turn that's stayed as it is for a pause is ended: what's heard so far is
                  // made final, and the audio goes on.
                  while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(100))
                    let paused = changed.withLock { last -> Bool in
                      guard let heard = last, heard.duration(to: .now) >= pause else { return false }
                      last = nil
                      return true
                    }
                    if paused { try await analyzer.finalize(through: nil) }
                  }
                }
              }
              do {
                let converter = AudioConverter(target: format)
                for await chunk in audio {
                  try Task.checkCancellation()
                  if let buffer = try converter.convert(chunk) { feed.yield(AnalyzerInput(buffer: buffer)) }
                }
                feed.finish()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
              } catch {
                feed.finish()
                await analyzer.cancelAndFinishNow()
                throw error
              }
              // The results end as the analysis does: what watched for pauses is done.
              try await group.next()
              group.cancelAll()
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }

    /// The recognizer for `locale`, once its model is installed.
    private static func ready(_ locale: Locale) async throws -> Recognizer {
      let recognizer = try await Recognizer.find(for: locale)
      switch await status(of: locale) {
      case .ready: return recognizer
      case .downloading, .notInstalled: throw AppleSpeechError.assetsNotInstalled(locale.identifier)
      case .unsupportedLocale: throw AppleSpeechError.unsupportedLocale(locale.identifier)
      case .unsupportedDevice: throw AppleSpeechError.unsupportedDevice
      }
    }

    private static func finish(_ analyzer: SpeechAnalyzer, through end: CMTime?) async throws {
      switch end {
      case .some(let end): try await analyzer.finalizeAndFinish(through: end)
      case .none: await analyzer.cancelAndFinishNow()
      }
    }

    private static func collect(_ results: AsyncThrowingStream<Recognized, any Error>) async throws -> [AppleSegment] {
      var segments: [AppleSegment] = []
      for try await result in results {
        switch result.finality {
        case .final where result.text.contains(where: { !$0.isWhitespace }):
          segments.append(AppleSegment(text: result.text, start: result.start, end: result.end))
        case .final, .volatile:
          continue
        }
      }
      return segments
    }
  }

  /// Which of Apple's recognizers transcribes a language.
  enum Recognizer: Sendable {
    /// SpeechTranscriber: Apple's newer model, for the languages it has.
    case transcriber(Locale)
    /// DictationTranscriber: the dictation model, for languages SpeechTranscriber hasn't.
    case dictation(Locale)

    enum Mode {
      /// Final results only.
      case recorded
      /// Volatile results as words come, then final ones.
      case live
    }

    /// The recognizer that has `locale`: SpeechTranscriber where it can, DictationTranscriber
    /// where only it can.
    static func find(for locale: Locale) async throws(AppleSpeechError) -> Recognizer {
      if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
        return .transcriber(supported)
      }
      if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
        return .dictation(supported)
      }
      throw .unsupportedLocale(locale.identifier)
    }

    /// A module of the recognizer, and its results as recognized text.
    func module(_ mode: Mode) -> (module: any SpeechModule, results: AsyncThrowingStream<Recognized, any Error>) {
      switch self {
      case .transcriber(let locale):
        let module = SpeechTranscriber(
          locale: locale,
          preset: {
            switch mode {
            case .recorded: .transcription
            case .live: .progressiveTranscription
            }
          }())
        return (module, Recognized.stream(module.results) { $0.text })
      case .dictation(let locale):
        let module = DictationTranscriber(
          locale: locale,
          preset: {
            switch mode {
            case .recorded: .longDictation
            case .live: .progressiveLongDictation
            }
          }())
        return (module, Recognized.stream(module.results) { $0.text })
      }
    }
  }

  /// A result of either recognizer.
  struct Recognized: Sendable {
    enum Finality: Sendable {
      case volatile
      case final
    }

    let text: String
    let finality: Finality
    let start: Double
    let end: Double

    static func stream<Result: SpeechModuleResult & Sendable>(
      _ results: some AsyncSequence<Result, any Error> & Sendable,
      text: @escaping @Sendable (Result) -> AttributedString
    ) -> AsyncThrowingStream<Recognized, any Error> {
      AsyncThrowingStream { continuation in
        let work = Task {
          do {
            for try await result in results {
              continuation.yield(
                Recognized(
                  text: String(text(result).characters),
                  finality: result.isFinal ? .final : .volatile,
                  start: result.range.start.seconds,
                  end: result.range.end.seconds
                ))
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }
  }
#endif
