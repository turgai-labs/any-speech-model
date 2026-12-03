public import HTTPTypes

#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// How a model sends an HTTP request: a value holding the function that does it.
///
/// A model is given one. ``urlSession(configuration:)`` is the default, AsyncHTTPClient's with the
/// `AsyncHTTPClient` trait; give your own to send requests some other way, such as through a pool
/// that limits how many run at once, or to answer them in a test.
public struct HTTPTransport: Sendable {
  /// Sends a request with its body, and answers with the response's head once it arrives,
  /// and its body as it arrives.
  public var send: @Sendable (_ request: HTTPRequest, _ body: Data?) async throws -> HTTPStreamingResponse

  public init(send: @escaping @Sendable (_ request: HTTPRequest, _ body: Data?) async throws -> HTTPStreamingResponse) {
    self.send = send
  }

  /// The transport a model uses unless it's given another.
  public static var `default`: HTTPTransport {
    #if AsyncHTTPClient
      .asyncHTTPClient()
    #else
      .urlSession()
    #endif
  }
}

/// A response whose body is still arriving.
///
/// Stopping reading the body, by cancelling the task that reads it or by dropping it, cancels the
/// request.
public struct HTTPStreamingResponse: Sendable {
  public let head: HTTPResponse
  public let body: AsyncThrowingStream<Data, any Error>

  public init(head: HTTPResponse, body: AsyncThrowingStream<Data, any Error>) {
    self.head = head
    self.body = body
  }

  /// A response whose whole body is `data`.
  public init(head: HTTPResponse, data: Data) {
    self.head = head
    body = AsyncThrowingStream { continuation in
      if !data.isEmpty { continuation.yield(data) }
      continuation.finish()
    }
  }

  /// The whole body.
  public func collect() async throws -> Data {
    var data = Data()
    for try await chunk in body { data.append(chunk) }
    return data
  }
}
