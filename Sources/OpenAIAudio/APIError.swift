#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// What a server said went wrong, from a response that wasn't a success.
public struct APIError: Error, Equatable, Sendable, CustomStringConvertible {
  public let status: Int
  public let message: String
  public let code: String?

  public init(status: Int, message: String, code: String?) {
    self.status = status
    self.message = message
    self.code = code
  }

  /// The error in `body`, OpenAI's `{"error": {"message", "code"}}`,
  /// or the body itself as text when a server answers some other way.
  public init(status: Int, body: Data) {
    let envelope = try? JSONDecoder().decode(Envelope.self, from: body)
    self.status = status
    message = envelope?.error.message ?? String(decoding: body.prefix(2_000), as: UTF8.self)
    code = envelope?.error.code
  }

  public var description: String {
    "HTTP \(status)\(code.map { " (\($0))" } ?? ""): \(message)"
  }

  private struct Envelope: Decodable {
    struct Body: Decodable {
      let message: String
      let code: String?
    }
    let error: Body
  }
}
