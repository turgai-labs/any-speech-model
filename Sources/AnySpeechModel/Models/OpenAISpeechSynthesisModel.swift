import HTTPTypes
import OpenAIAudio
import SpeechAudio
public import SpeechNetworking

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A model behind an OpenAI-compatible `POST /audio/speech`.
///
/// OpenAI's own, and the servers that copy it: OpenRouter, Ollama, Speaches, Kokoro-FastAPI.
/// Its audio comes back uncompressed and is read as it arrives, so speech starts before it's all made.
public struct OpenAISpeechSynthesisModel: SpeechSynthesisModel {
  /// How the server sends audio back.
  public enum AudioFormat: Sendable {
    /// Raw 16-bit PCM at 24 kHz: OpenAI's, and the quickest to start.
    case pcm
    /// A WAV file, for a server that doesn't send raw PCM.
    case wav
  }

  /// OpenAI's built-in voices. `tts-1` and `tts-1-hd` have only the first nine.
  public static let openAIVoices: [Voice] = ["alloy", "ash", "coral", "echo", "fable", "onyx", "nova", "sage", "shimmer", "ballad", "verse", "marin", "cedar"]
    .map { Voice(id: Voice.ID(rawValue: $0), name: $0.capitalized) }

  public let endpoint: OpenAIEndpoint
  public let model: String
  /// The voice an utterance that names none is spoken with.
  public let defaultVoice: Voice.ID
  public let voiceList: [Voice]
  public let audioFormat: AudioFormat
  public let transport: HTTPTransport

  /// - Parameters:
  ///   - model: The model, such as `gpt-4o-mini-tts`.
  ///   - voices: The voices the server has: OpenAI's unless given.
  public init(
    endpoint: OpenAIEndpoint,
    model: String,
    defaultVoice: Voice.ID = "alloy",
    voices: [Voice] = openAIVoices,
    audioFormat: AudioFormat = .pcm,
    transport: HTTPTransport = .default
  ) {
    self.endpoint = endpoint
    self.model = model
    self.defaultVoice = defaultVoice
    voiceList = voices
    self.audioFormat = audioFormat
    self.transport = transport
  }

  public var modelID: String { model }

  public func availability() async -> SpeechModelAvailability { .ready }

  /// The server's model decides.
  public func languages() async -> LanguageSupport { .unlisted }

  public func voices() async throws -> [Voice] { voiceList }

  public func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
    let request = SpeechRequest(
      model: model,
      input: utterance.text,
      voice: (utterance.voice ?? defaultVoice).rawValue,
      instructions: utterance.instructions,
      speed: utterance.rate?.multiplier,
      format: {
        switch audioFormat {
        case .pcm: .pcm
        case .wav: .wav
        }
      }()
    )
    let (server, transport) = (Server(endpoint), transport)
    return AsyncThrowingStream { continuation in
      let work = Task {
        do {
          let outgoing = try mapping { () throws(OpenAIAudioError) in try request.request(to: server) }
          let response = try await transport.send(HTTPRequest(outgoing), outgoing.body).successful()
          var decoder = AudioDecoder(request.format)
          for try await bytes in response.body {
            let audio = try decoder.decode(bytes)
            if !audio.isEmpty { continuation.yield(AudioChunk(audio)) }
          }
          try decoder.finish()
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }
}

/// Reads the response's audio in the format asked for.
private enum AudioDecoder {
  case pcm(PCMDecoder)
  case wav(WAV.StreamDecoder)

  init(_ format: SpeechRequest.AudioFormat) {
    switch format {
    case .pcm: self = .pcm(PCMDecoder(layout: .int16Mono))
    case .wav: self = .wav(WAV.StreamDecoder())
    }
  }

  /// The audio in `bytes`: none while a WAV header is still arriving.
  mutating func decode(_ bytes: Data) throws(SpeechModelError) -> PCMAudio {
    switch self {
    case .pcm(var decoder):
      let samples = decoder.decode(bytes)
      self = .pcm(decoder)
      return PCMAudio(samples: samples, sampleRate: .hz24k)
    case .wav(var decoder):
      do {
        let audio = try decoder.decode(bytes)
        self = .wav(decoder)
        return audio ?? PCMAudio(samples: [], sampleRate: .hz24k)
      } catch {
        throw .invalidResponse("The audio isn't WAV this package reads: \(error).")
      }
    }
  }

  mutating func finish() throws(SpeechModelError) {
    switch self {
    case .pcm: return
    case .wav(var decoder):
      do {
        _ = try decoder.finish()
      } catch {
        throw .invalidResponse("The audio ended before its samples started.")
      }
    }
  }
}
