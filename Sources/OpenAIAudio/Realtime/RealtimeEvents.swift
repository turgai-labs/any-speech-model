#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// A realtime transcription session's settings: what it hears and how it splits it into turns.
public struct RealtimeTranscriptionSettings: Equatable, Sendable {
  /// How the server decides a turn of speech has ended, and transcribes it.
  public enum TurnDetection: Equatable, Sendable {
    /// The server listens for silence: each pause of at least `silence` ends a turn.
    case serverVAD(silence: Duration)
    /// Nothing ends a turn but the end of the audio.
    case none
  }

  public let model: String
  /// What's spoken, as an ISO-639-1 code such as `en`: none to let the model tell, as it does turn
  /// by turn, so whoever speaks can change language.
  public let language: String?
  public let prompt: String?
  public let turnDetection: TurnDetection

  public init(model: String, language: String?, prompt: String?, turnDetection: TurnDetection) {
    self.model = model
    self.language = language
    self.prompt = prompt
    self.turnDetection = turnDetection
  }

  /// The rate the session's audio is sent at: PCM16 mono.
  public static let sampleRate = 24_000

  /// The request that opens the session's WebSocket on `server`: its base URL with a `ws` scheme.
  public func request(to server: Server) throws(OpenAIAudioError) -> Request {
    let url = try server.url("realtime")
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw .invalidURL(url) }
    components.scheme = components.scheme == "http" ? "ws" : "wss"
    components.queryItems = [URLQueryItem(name: "intent", value: "transcription")]
    guard let socket = components.url else { throw .invalidURL(url) }
    return Request(method: .get, url: socket, headers: server.authorization, body: nil)
  }

  /// The event that configures the session, sent first.
  public var update: RealtimeClientEvent { .update(self) }
}

/// What the client sends on a realtime session.
public enum RealtimeClientEvent: Equatable, Sendable {
  case update(RealtimeTranscriptionSettings)
  /// PCM16 mono at 24 kHz, little-endian.
  case append(audio: Data)
  /// Ends the turn being heard, for the server to transcribe.
  case commit

  /// The event as the text message it's sent as.
  public func json() throws(OpenAIAudioError) -> String {
    let value: JSONValue
    switch self {
    case .update(let settings):
      var transcription: [String: JSONValue] = ["model": .string(settings.model)]
      if let language = settings.language { transcription["language"] = .string(language) }
      if let prompt = settings.prompt { transcription["prompt"] = .string(prompt) }
      let turnDetection: JSONValue =
        switch settings.turnDetection {
        case .serverVAD(let silence):
          .object([
            "type": .string("server_vad"),
            "silence_duration_ms": .int(Int(silence / .milliseconds(1))),
          ])
        case .none: .null
        }
      value = .object([
        "type": .string("session.update"),
        "session": .object([
          "type": .string("transcription"),
          "audio": .object([
            "input": .object([
              "format": .object(["type": .string("audio/pcm"), "rate": .int(RealtimeTranscriptionSettings.sampleRate)]),
              "transcription": .object(transcription),
              "turn_detection": turnDetection,
            ])
          ]),
        ]),
      ])
    case .append(let audio):
      value = .object(["type": .string("input_audio_buffer.append"), "audio": .string(audio.base64EncodedString())])
    case .commit:
      value = .object(["type": .string("input_audio_buffer.commit")])
    }
    return String(decoding: try JSON.encode(value), as: UTF8.self)
  }
}

/// What the server sends on a realtime transcription session, as far as transcribing goes.
public enum RealtimeServerEvent: Equatable, Sendable {
  /// Someone started speaking, in what will be the item `itemID`: the turn opens before any of its
  /// words are transcribed.
  case speechStarted(itemID: String)
  /// A turn's audio is in, as the item `itemID`.
  case committed(itemID: String)
  /// More of a turn's text.
  case delta(itemID: String, text: String)
  /// A turn's whole text.
  case completed(itemID: String, transcript: String)
  /// A turn that couldn't be transcribed.
  case failed(itemID: String, message: String)
  /// The session went wrong.
  case error(code: String?, message: String)
  /// Anything else, which transcribing doesn't need, such as `session.created`.
  case other(type: String)

  /// Reads a text message from the server: an event of a type transcribing uses must have its fields.
  public static func decode(_ text: String) throws(OpenAIAudioError) -> RealtimeServerEvent {
    let wire: Wire
    do {
      wire = try JSONDecoder().decode(Wire.self, from: Data(text.utf8))
    } catch {
      throw .malformedEvent(text)
    }
    func required(_ value: String?, _ field: String) throws(OpenAIAudioError) -> String {
      guard let value else { throw .missingField(type: wire.type, field: field) }
      return value
    }
    switch wire.type {
    case "input_audio_buffer.speech_started":
      return .speechStarted(itemID: try required(wire.item_id, "item_id"))
    case "input_audio_buffer.committed":
      return .committed(itemID: try required(wire.item_id, "item_id"))
    case "conversation.item.input_audio_transcription.delta":
      return .delta(itemID: try required(wire.item_id, "item_id"), text: try required(wire.delta, "delta"))
    case "conversation.item.input_audio_transcription.completed":
      return .completed(itemID: try required(wire.item_id, "item_id"), transcript: try required(wire.transcript, "transcript"))
    case "conversation.item.input_audio_transcription.failed":
      return .failed(itemID: try required(wire.item_id, "item_id"), message: try required(wire.error?.message, "error.message"))
    case "error":
      return .error(code: wire.error?.code, message: try required(wire.error?.message, "error.message"))
    default:
      return .other(type: wire.type)
    }
  }

  private struct Wire: Decodable {
    struct Failure: Decodable {
      let message: String?
      let code: String?
    }
    let type: String
    let item_id: String?
    let delta: String?
    let transcript: String?
    let error: Failure?
  }
}

/// JSON with an explicit `null`, which `Encodable`'s synthesized optionals leave out.
indirect enum JSONValue: Encodable {
  case string(String)
  case int(Int)
  case array([JSONValue])
  case object([String: JSONValue])
  case null

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let value): try container.encode(value)
    case .int(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }
}
