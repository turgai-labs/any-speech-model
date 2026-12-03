import HTTPTypes
import HTTPTypesFoundation
import Synchronization

#if canImport(FoundationNetworking)
  public import Foundation
  public import FoundationNetworking
#else
  public import Foundation
#endif

extension HTTPTransport {
  /// Sends each request with a URL session made with `configuration`, reading the body as it
  /// arrives.
  public static func urlSession(configuration: URLSessionConfiguration = .default) -> HTTPTransport {
    HTTPTransport { request, body in
      guard var urlRequest = URLRequest(httpRequest: request) else { throw URLError(.badURL) }
      urlRequest.httpBody = body
      let (chunks, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
      let delegate = StreamingDelegate(body: continuation)
      // A session of its own, for a delegate of its own: the one way to read a body as it
      // arrives on every platform. It lets go of the delegate once its one task ends.
      let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
      let task = session.dataTask(with: urlRequest)
      session.finishTasksAndInvalidate()
      let cancel = TaskCanceller(task)
      continuation.onTermination = { _ in cancel() }
      let response = try await withTaskCancellationHandler {
        try await delegate.response(starting: task)
      } onCancel: {
        cancel()
      }
      guard let head = (response as? HTTPURLResponse)?.httpResponse else { throw URLError(.badServerResponse) }
      return HTTPStreamingResponse(head: head, body: chunks)
    }
  }
}

extension WebSocketTransport {
  /// Opens each WebSocket with a URL session made with `configuration`.
  public static func urlSession(configuration: URLSessionConfiguration = .default) -> WebSocketTransport {
    WebSocketTransport { request in
      guard let urlRequest = URLRequest(httpRequest: request) else { throw WebSocketError.invalidRequest }
      let session = URLSession(configuration: configuration)
      let socket = Socket(session.webSocketTask(with: urlRequest))
      socket.task.resume()
      let messages = AsyncThrowingStream<WebSocketMessage, any Error> { continuation in
        let reader = Task {
          do {
            while true {
              switch try await socket.task.receive() {
              case .string(let text): continuation.yield(.text(text))
              case .data(let data): continuation.yield(.binary(data))
              @unknown default: break
              }
            }
          } catch {
            if socket.task.closeCode == .normalClosure {
              continuation.finish()
            } else if let status = (socket.task.response as? HTTPURLResponse)?.statusCode, status != 101 {
              continuation.finish(throwing: WebSocketError.handshakeFailed(status: status))
            } else {
              continuation.finish(throwing: error)
            }
          }
        }
        continuation.onTermination = { _ in reader.cancel() }
      }
      return WebSocketConnection(
        send: { message in
          switch message {
          case .text(let text): try await socket.task.send(.string(text))
          case .binary(let data): try await socket.task.send(.data(data))
          }
        },
        messages: messages,
        close: {
          socket.task.cancel(with: .normalClosure, reason: nil)
          session.finishTasksAndInvalidate()
        }
      )
    }
  }
}

/// A WebSocket task, which URLSession lets any thread use.
private final class Socket: @unchecked Sendable {
  let task: URLSessionWebSocketTask
  init(_ task: URLSessionWebSocketTask) { self.task = task }
}

/// Cancels a data task, from whichever thread stops waiting for it.
private struct TaskCanceller: @unchecked Sendable {
  let task: URLSessionDataTask
  init(_ task: URLSessionDataTask) { self.task = task }
  func callAsFunction() { task.cancel() }
}

/// Hands a data task's response to the request that waits for it, and its body to the stream.
///
/// The response is taken from the task when its first bytes arrive, or when it ends without any:
/// the delegate method that gives it directly differs between platforms, so it isn't used.
private final class StreamingDelegate: NSObject, URLSessionDataDelegate, Sendable {
  private let body: AsyncThrowingStream<Data, any Error>.Continuation
  /// The request waiting for the response, until it's given it.
  private let waiting = Mutex<CheckedContinuation<URLResponse, any Error>?>(nil)

  init(body: AsyncThrowingStream<Data, any Error>.Continuation) {
    self.body = body
  }

  /// Starts `task` and waits for its response. The task starts only once the wait is set up,
  /// so nothing it delivers is missed.
  func response(starting task: URLSessionDataTask) async throws -> URLResponse {
    try await withCheckedThrowingContinuation { continuation in
      waiting.withLock { $0 = continuation }
      task.resume()
    }
  }

  private func deliver(_ result: Result<URLResponse, any Error>) {
    waiting.withLock { $0.take() }?.resume(with: result)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if let response = dataTask.response { deliver(.success(response)) }
    body.yield(data)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
    if let error {
      deliver(.failure(error))
      body.finish(throwing: error)
    } else {
      deliver(task.response.map { .success($0) } ?? .failure(URLError(.badServerResponse)))
      body.finish()
    }
  }
}
