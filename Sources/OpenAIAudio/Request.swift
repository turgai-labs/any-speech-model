#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// Which server takes the request: OpenAI's own, which always takes a key, or one that copies its
/// audio API, which may not: OpenRouter, Ollama, Groq, Speaches, Kokoro-FastAPI, vLLM.
public enum Server: Hashable, Sendable {
  case openAI(apiKey: String)
  /// A server whose API's paths go under `baseURL`, such as `http://localhost:11434/v1`.
  case compatible(baseURL: URL, apiKey: String?)

  /// The URL of `path` on the server.
  func url(_ path: String) throws(OpenAIAudioError) -> URL {
    switch self {
    case .openAI:
      var components = URLComponents()
      components.scheme = "https"
      components.host = "api.openai.com"
      components.path = "/v1/" + path
      guard let url = components.url else { throw .invalidPath(path) }
      return url
    case .compatible(let baseURL, _):
      return baseURL.appending(path: path)
    }
  }

  var authorization: [Request.Header] {
    switch self {
    case .openAI(let key), .compatible(_, .some(let key)): [Request.Header(name: "Authorization", value: "Bearer \(key)")]
    case .compatible(_, .none): []
    }
  }
}

/// Why a request couldn't be made, or an answer read.
public enum OpenAIAudioError: Error, Equatable, Sendable, CustomStringConvertible {
  /// A value can't be written as JSON, such as a speed that isn't a number.
  case unencodable(String)
  /// A path doesn't make a URL on the server.
  case invalidPath(String)
  /// The server's URL can't take a WebSocket scheme.
  case invalidURL(URL)
  /// An event isn't JSON with a `type`.
  case malformedEvent(String)
  /// An event lacks a field its type has.
  case missingField(type: String, field: String)

  public var description: String {
    switch self {
    case .unencodable(let reason): "The request can't be written as JSON: \(reason)"
    case .invalidPath(let path): "\(path) isn't a path on the server."
    case .invalidURL(let url): "\(url) can't be opened as a WebSocket."
    case .malformedEvent(let text): "The server sent an event that isn't JSON with a type: \(text.prefix(200))"
    case .missingField(let type, let field): "The server's \(type) event has no \(field)."
    }
  }
}

/// A request to make, as this API has it: what to send, not how it's sent.
public struct Request: Equatable, Sendable {
  public struct Header: Hashable, Sendable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
      self.name = name
      self.value = value
    }
  }

  public enum Method: String, Sendable {
    case get = "GET"
    case post = "POST"
  }

  public let method: Method
  public let url: URL
  public let headers: [Header]
  public let body: Data?
}
