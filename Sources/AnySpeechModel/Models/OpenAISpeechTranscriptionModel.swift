import HTTPTypes
import OpenAIAudio
import SpeechAudio
public import SpeechNetworking

#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// A model behind an OpenAI-compatible `POST /audio/transcriptions`.
///
/// OpenAI's own, and the servers that copy it: OpenRouter, Groq, Together, Ollama, Speaches, vLLM.
public struct OpenAISpeechTranscriptionModel: SpeechTranscriptionModel {
  public let endpoint: OpenAIEndpoint
  public let model: String
  public let transport: HTTPTransport
  /// Makes the boundary between a request's parts: a test can give a fixed one.
  public let makeBoundary: @Sendable () -> String

  /// - Parameter model: The model, such as `gpt-4o-mini-transcribe` or `whisper-1`.
  public init(
    endpoint: OpenAIEndpoint,
    model: String = "gpt-4o-mini-transcribe",
    transport: HTTPTransport = .default,
    makeBoundary: @escaping @Sendable () -> String = { "AnySpeechModel-\(UUID().uuidString)" }
  ) {
    self.endpoint = endpoint
    self.model = model
    self.transport = transport
    self.makeBoundary = makeBoundary
  }

  public var modelID: String { model }

  public func availability() async -> SpeechModelAvailability { .ready }

  /// The server's model decides.
  public func languages() async -> LanguageSupport { .unlisted }

  public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcript {
    let request = TranscriptionRequest(
      model: model,
      file: try Self.file(audio),
      language: options.language?.code,
      prompt: options.prompt,
      detail: TranscriptionRequest.detail(for: model)
    )
    let (server, boundary) = (Server(endpoint), makeBoundary())
    let outgoing = try mapping { () throws(OpenAIAudioError) in try request.request(to: server, boundary: boundary) }
    let body = try await transport.send(HTTPRequest(outgoing), outgoing.body).successful().collect()
    do {
      return Transcript(try TranscriptionResponse.decode(body))
    } catch {
      throw SpeechModelError.invalidResponse(String(decoding: body.prefix(500), as: UTF8.self))
    }
  }

  /// The audio as the file uploaded: samples go as WAV.
  static func file(_ audio: AudioInput) throws -> TranscriptionRequest.File {
    switch audio {
    case .audio(let chunk) where chunk.samples.isEmpty:
      throw SpeechModelError.invalid(.noAudio)
    case .audio(let chunk):
      return .init(data: WAV.encode(try PCMAudio(chunk)), filename: "audio.wav", contentType: AudioFileType.wav.mimeType)
    case .encoded(let data, let type):
      return .init(data: data, filename: "audio.\(type.rawValue)", contentType: type.mimeType)
    case .file(let url):
      let type: AudioFileType
      do {
        type = try AudioFileType(fileExtension: url.pathExtension)
      } catch {
        throw SpeechModelError.invalid(error)
      }
      return .init(data: try Data(contentsOf: url), filename: url.lastPathComponent, contentType: type.mimeType)
    }
  }
}
