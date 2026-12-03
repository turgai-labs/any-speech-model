#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// A request to `POST /audio/transcriptions`: an audio file, as text.
public struct TranscriptionRequest: Equatable, Sendable {
  /// An audio file as it's uploaded.
  public struct File: Equatable, Sendable {
    public let data: Data
    /// A name with the extension the server reads its format from, such as `audio.wav`.
    public let filename: String
    public let contentType: String

    public init(data: Data, filename: String, contentType: String) {
      self.data = data
      self.filename = filename
      self.contentType = contentType
    }
  }

  /// What the response has. `whisper-1` gives segments with ``verbose``;
  /// the `gpt-*-transcribe` models take only ``text``.
  public enum Detail: String, Sendable {
    case text = "json"
    case verbose = "verbose_json"
  }

  public let model: String
  public let file: File
  /// An ISO-639-1 code, such as `en`.
  public let language: String?
  public let prompt: String?
  public let detail: Detail

  public init(model: String, file: File, language: String?, prompt: String?, detail: Detail) {
    self.model = model
    self.file = file
    self.language = language
    self.prompt = prompt
    self.detail = detail
  }

  /// The detail `model` gives most of.
  public static func detail(for model: String) -> Detail {
    model == "whisper-1" ? .verbose : .text
  }

  /// The request to `server`, its parts separated by `boundary`.
  ///
  /// The boundary is given, not made here, so the same request always has the same bytes.
  public func request(to server: Server, boundary: String) throws(OpenAIAudioError) -> Request {
    var form = Multipart(boundary: boundary)
    form.add(field: "model", value: model)
    form.add(field: "response_format", value: detail.rawValue)
    if let language { form.add(field: "language", value: language) }
    if let prompt { form.add(field: "prompt", value: prompt) }
    form.add(file: "file", filename: file.filename, contentType: file.contentType, data: file.data)
    return Request(
      method: .post,
      url: try server.url("audio/transcriptions"),
      headers: server.authorization + [
        Request.Header(name: "Content-Type", value: "multipart/form-data; boundary=\(boundary)")
      ],
      body: form.finished()
    )
  }
}

/// What `POST /audio/transcriptions` answers.
public struct TranscriptionResponse: Equatable, Sendable, Decodable {
  public struct Segment: Equatable, Sendable, Decodable {
    public let text: String
    /// Seconds from the start.
    public let start: Double
    public let end: Double
  }

  public let text: String
  public let language: String?
  /// Seconds.
  public let duration: Double?
  public let segments: [Segment]?

  public init(text: String, language: String?, duration: Double?, segments: [Segment]?) {
    self.text = text
    self.language = language
    self.duration = duration
    self.segments = segments
  }

  public static func decode(_ data: Data) throws -> TranscriptionResponse {
    try JSONDecoder().decode(TranscriptionResponse.self, from: data)
  }
}

/// A `multipart/form-data` body.
struct Multipart {
  let boundary: String
  private var body = Data()

  init(boundary: String) {
    self.boundary = boundary
  }

  mutating func add(field name: String, value: String) {
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
    append("\(value)\r\n")
  }

  mutating func add(file name: String, filename: String, contentType: String, data: Data) {
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
    append("Content-Type: \(contentType)\r\n\r\n")
    body.append(data)
    append("\r\n")
  }

  func finished() -> Data {
    body + Data("--\(boundary)--\r\n".utf8)
  }

  private mutating func append(_ string: String) {
    body.append(contentsOf: Array(string.utf8))
  }
}
