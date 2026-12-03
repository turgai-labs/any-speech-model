public import HTTPTypes

#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// How a model opens a WebSocket: a value holding the function that does it.
public struct WebSocketTransport: Sendable {
  /// Opens a WebSocket with a `GET` request to a `ws` or `wss` URL.
  public var connect: @Sendable (_ request: HTTPRequest) async throws -> WebSocketConnection

  public init(connect: @escaping @Sendable (_ request: HTTPRequest) async throws -> WebSocketConnection) {
    self.connect = connect
  }

  /// The transport a model uses unless it's given another.
  public static var `default`: WebSocketTransport { .urlSession() }
}

/// An open WebSocket: what it can send, what it receives, and how it's closed.
public struct WebSocketConnection: Sendable {
  public var send: @Sendable (WebSocketMessage) async throws -> Void
  /// The messages it receives, until it closes: it finishes when the other side closes it,
  /// and throws when the connection fails.
  public var messages: AsyncThrowingStream<WebSocketMessage, any Error>
  public var close: @Sendable () async -> Void

  public init(
    send: @escaping @Sendable (WebSocketMessage) async throws -> Void,
    messages: AsyncThrowingStream<WebSocketMessage, any Error>,
    close: @escaping @Sendable () async -> Void
  ) {
    self.send = send
    self.messages = messages
    self.close = close
  }
}

public enum WebSocketMessage: Equatable, Sendable {
  case text(String)
  case binary(Data)
}

/// Why a WebSocket couldn't be opened or used.
public enum WebSocketError: Error, Equatable, Sendable {
  /// The request doesn't make a URL.
  case invalidRequest
  /// The server answered the opening request with `status` instead of switching protocols:
  /// usually 401 for a missing or wrong key.
  case handshakeFailed(status: Int)
}
