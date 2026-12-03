#if AsyncHTTPClient
  public import AsyncHTTPClient
  import HTTPTypes
  import HTTPTypesFoundation
  public import NIOCore
  import NIOHTTP1

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  extension HTTPTransport {
    /// Sends each request with `client`, waiting up to `timeout` for its response to start.
    public static func asyncHTTPClient(_ client: HTTPClient = .shared, timeout: TimeAmount = .seconds(180)) -> HTTPTransport {
      HTTPTransport { request, body in
        guard let url = request.url else { throw HTTPClientError.invalidURL }
        var outgoing = HTTPClientRequest(url: url.absoluteString)
        outgoing.method = .init(rawValue: request.method.rawValue)
        for field in request.headerFields {
          outgoing.headers.add(name: field.name.rawName, value: field.value)
        }
        if let body { outgoing.body = .bytes(ByteBuffer(bytes: body)) }
        let response = try await client.execute(outgoing, timeout: timeout)
        var fields = HTTPFields()
        for (name, value) in response.headers {
          if let name = HTTPField.Name(name) { fields.append(HTTPField(name: name, value: value)) }
        }
        let head = HTTPResponse(status: .init(code: Int(response.status.code)), headerFields: fields)
        let chunks = AsyncThrowingStream<Data, any Error> { continuation in
          let reader = Task {
            do {
              for try await buffer in response.body {
                continuation.yield(Data(buffer.readableBytesView))
              }
              continuation.finish()
            } catch {
              continuation.finish(throwing: error)
            }
          }
          continuation.onTermination = { _ in reader.cancel() }
        }
        return HTTPStreamingResponse(head: head, body: chunks)
      }
    }
  }
#endif
