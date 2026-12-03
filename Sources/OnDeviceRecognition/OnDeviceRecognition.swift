#if AnySpeechRecognizer
  import AVFAudio
  import AnySpeechRecognizer
  import CoreMedia
  import Speech
  public import Foundation

  /// Which on-device recognizer, and how it's set.
  public enum Recognizer: Hashable, Sendable {
    public enum ParakeetVariant: Sendable {
      /// NVIDIA's Parakeet v3: 25 European languages.
      case v3
      /// A larger English model.
      case ultra
      /// One model for recorded and live English.
      case unified
    }

    public enum QwenVariant: Sendable {
      /// Qwen3-ASR 0.6B.
      case small
      /// Qwen3-ASR 1.7B.
      case large
    }

    /// Parakeet: recorded audio and live.
    case parakeet(ParakeetVariant)
    /// Qwen3-ASR: recorded audio only, in a language it's told (an ISO 639 code) or one it tells.
    case qwen(QwenVariant, language: String?)

    /// The ISO 639 codes Qwen can be told to hear.
    public static var qwenLanguages: Set<String> { QwenSpeechModel.supportedLanguageCodes }

    var model: any SpeechRecognitionModel {
      switch self {
      case .parakeet(let variant):
        ParakeetSpeechModel(
          variant: {
            switch variant {
            case .v3: .v3
            case .ultra: .ultra
            case .unified: .unified
            }
          }())
      case .qwen(let variant, let language):
        QwenSpeechModel(
          variant: {
            switch variant {
            case .small: .small
            case .large: .large
            }
          }(),
          language: language.map { Locale.Language(identifier: $0) })
      }
    }

    /// Whether it hears audio as it comes, or only once it's all there.
    public enum Input: Sendable {
      case recordedAndLive
      case recordedOnly
    }

    public var input: Input {
      switch self {
      case .parakeet: .recordedAndLive
      case .qwen: .recordedOnly
      }
    }
  }

  /// A stretch of recognized text, with where it is in the audio, in seconds.
  public struct RecognizedSegment: Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double
  }

  /// A live result: volatile text replaces the volatile text before it, until final text comes.
  public enum RecognizedLive: Equatable, Sendable {
    case volatile(String)
    case final(String)
  }

  /// Whether a recognizer can hear now.
  public enum RecognizerStatus: Equatable, Sendable {
    case ready
    /// Its model is downloading or loading.
    case preparing
    /// Its model can be installed, and isn't.
    case notInstalled
    case unsupportedLanguage
    case unsupportedDevice
  }

  /// Why a recognizer couldn't hear.
  public enum RecognizerError: Error, Equatable, Sendable {
    /// Its model isn't installed: install it first.
    case notInstalled
    /// It hears only recorded audio.
    case notLive
    case unsupportedLanguage
    case unsupportedDevice
    /// Audio couldn't be made into a buffer the recognizer takes.
    case audioConversionFailed
  }

  /// AnySpeechRecognizer's on-device recognizers. Nothing here downloads a model but ``install(_:)``.
  public enum OnDeviceRecognition {
    public static func status(of recognizer: Recognizer) async -> RecognizerStatus {
      switch await recognizer.model.availability() {
      case .ready: .ready
      case .preparing: .preparing
      case .missingAssets: .notInstalled
      case .unsupportedLanguage: .unsupportedLanguage
      case .unsupportedHardware: .unsupportedDevice
      }
    }

    /// Downloads and installs the recognizer's model, if it isn't already.
    public static func install(_ recognizer: Recognizer) async throws {
      let transcriber = AnySpeechRecognizer.SpeechTranscriber(model: recognizer.model, preset: .transcription)
      try await AnySpeechRecognizer.AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
    }

    /// The text of an audio file, in segments.
    public static func transcribe(file url: URL, with recognizer: Recognizer) async throws -> [RecognizedSegment] {
      try await ready(recognizer)
      let transcriber = AnySpeechRecognizer.SpeechTranscriber(model: recognizer.model, preset: .transcription)
      let analyzer = AnySpeechRecognizer.SpeechAnalyzer(modules: [transcriber])
      async let segments = collect(transcriber)
      do {
        let file = try AVAudioFile(forReading: url)
        _ = try await analyzer.analyzeSequence(from: file)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
      } catch {
        await analyzer.cancelAndFinishNow()
        throw error
      }
      return try await segments
    }

    /// The text of mono float samples at `sampleRate`, in segments.
    public static func transcribe(_ samples: [Float], sampleRate: Double, with recognizer: Recognizer) async throws
      -> [RecognizedSegment]
    {
      try await ready(recognizer)
      let buffer = try int16Buffer(samples, sampleRate: sampleRate)
      let transcriber = AnySpeechRecognizer.SpeechTranscriber(model: recognizer.model, preset: .transcription)
      let (inputs, feed) = AsyncStream<AnySpeechRecognizer.AnalyzerInput>.makeStream()
      let analyzer = AnySpeechRecognizer.SpeechAnalyzer(inputSequence: inputs, modules: [transcriber])
      async let segments = collect(transcriber)
      feed.yield(AnySpeechRecognizer.AnalyzerInput(buffer: buffer))
      feed.finish()
      do {
        try await analyzer.finalizeAndFinishThroughEndOfInput()
      } catch {
        await analyzer.cancelAndFinishNow()
        throw error
      }
      return try await segments
    }

    /// The text of audio as it's heard, for a recognizer that hears live: volatile results as words
    /// come, each replaced until a final one. It ends once the audio does and the last of it is final.
    public static func transcribe(
      live audio: AsyncStream<(samples: [Float], sampleRate: Double)>, with recognizer: Recognizer
    ) -> AsyncThrowingStream<RecognizedLive, any Error> {
      AsyncThrowingStream { continuation in
        let work = Task {
          do {
            switch recognizer.input {
            case .recordedOnly: throw RecognizerError.notLive
            case .recordedAndLive: try await ready(recognizer)
            }
            let transcriber = AnySpeechRecognizer.SpeechTranscriber(model: recognizer.model, preset: .progressiveTranscription)
            let (inputs, feed) = AsyncStream<AnySpeechRecognizer.AnalyzerInput>.makeStream()
            let analyzer = AnySpeechRecognizer.SpeechAnalyzer(inputSequence: inputs, modules: [transcriber])
            try await withThrowingTaskGroup { group in
              group.addTask {
                for try await result in transcriber.results {
                  let text = String(result.text.characters)
                  continuation.yield(result.isFinal ? .final(text) : .volatile(text))
                }
              }
              do {
                for await chunk in audio where !chunk.samples.isEmpty {
                  try Task.checkCancellation()
                  feed.yield(AnySpeechRecognizer.AnalyzerInput(buffer: try int16Buffer(chunk.samples, sampleRate: chunk.sampleRate)))
                }
                feed.finish()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
              } catch {
                feed.finish()
                await analyzer.cancelAndFinishNow()
                throw error
              }
              try await group.waitForAll()
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }

    private static func ready(_ recognizer: Recognizer) async throws(RecognizerError) {
      switch await status(of: recognizer) {
      case .ready: return
      case .preparing, .notInstalled: throw .notInstalled
      case .unsupportedLanguage: throw .unsupportedLanguage
      case .unsupportedDevice: throw .unsupportedDevice
      }
    }

    private static func collect(_ transcriber: AnySpeechRecognizer.SpeechTranscriber) async throws -> [RecognizedSegment] {
      var segments: [RecognizedSegment] = []
      for try await result in transcriber.results where result.isFinal {
        let text = String(result.text.characters)
        guard text.contains(where: { !$0.isWhitespace }) else { continue }
        segments.append(RecognizedSegment(text: text, start: result.range.start.seconds, end: result.range.end.seconds))
      }
      return segments
    }

    /// The samples as 16-bit integers: the analyzer converts any PCM it's given, but on macOS 27.0.1
    /// Apple's input traps on float buffers.
    private static func int16Buffer(_ samples: [Float], sampleRate: Double) throws(RecognizerError) -> AVAudioPCMBuffer {
      guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: false),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channels = buffer.int16ChannelData
      else { throw .audioConversionFailed }
      buffer.frameLength = AVAudioFrameCount(samples.count)
      for (index, sample) in samples.enumerated() {
        channels[0][index] = Int16((max(-1, min(1, sample.isNaN ? 0 : sample)) * 32_767).rounded())
      }
      return buffer
    }
  }
#endif
