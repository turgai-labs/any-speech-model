#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A request to `POST /audio/speech`: text to speak, as audio.
public struct SpeechRequest: Equatable, Sendable {
  /// How the audio comes back. Only the uncompressed formats are here: they can be read as they
  /// arrive, with nothing to decode them but this package.
  public enum AudioFormat: String, Sendable {
    /// Signed 16-bit little-endian mono at 24 kHz, without a header.
    case pcm
    /// A WAV file: a header, then its samples.
    case wav
  }

  public let model: String
  public let input: String
  public let voice: String
  public let instructions: String?
  public let speed: Double?
  public let format: AudioFormat

  public init(model: String, input: String, voice: String, instructions: String?, speed: Double?, format: AudioFormat) {
    self.model = model
    self.input = input
    self.voice = voice
    self.instructions = instructions
    self.speed = speed
    self.format = format
  }

  /// The rate of ``AudioFormat/pcm``.
  public static let pcmSampleRate = 24_000

  /// The request to `server`. It throws only when a value can't be JSON: a speed that isn't a number.
  public func request(to server: Server) throws(OpenAIAudioError) -> Request {
    Request(
      method: .post,
      url: try server.url("audio/speech"),
      headers: server.authorization + [Request.Header(name: "Content-Type", value: "application/json")],
      body: try JSON.encode(Body(self))
    )
  }

  private struct Body: Encodable {
    let model: String
    let input: String
    let voice: String
    let instructions: String?
    let speed: Double?
    let response_format: String

    init(_ request: SpeechRequest) {
      model = request.model
      input = request.input
      voice = request.voice
      instructions = request.instructions
      speed = request.speed
      response_format = request.format.rawValue
    }
  }
}

enum JSON {
  /// `value` as JSON with its keys sorted, so the same value always has the same bytes.
  static func encode(_ value: some Encodable) throws(OpenAIAudioError) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    do {
      return try encoder.encode(value)
    } catch {
      throw .unencodable(String(describing: error))
    }
  }
}
