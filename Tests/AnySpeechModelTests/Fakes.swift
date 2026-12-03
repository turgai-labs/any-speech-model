@testable import AnySpeechModel
import Foundation
import HTTPTypes
import Synchronization

/// Remembers what a fake was sent.
final class Recorder<Value: Sendable>: Sendable {
  private let values = Mutex<[Value]>([])
  func record(_ value: Value) { values.withLock { $0.append(value) } }
  var all: [Value] { values.withLock { $0 } }
}

struct Sent: Sendable {
  let request: HTTPRequest
  let body: Data?
}

extension HTTPTransport {
  /// Answers every request with `status` and `chunks`, remembering each.
  static func answering(_ status: HTTPResponse.Status = .ok, chunks: [Data], recorder: Recorder<Sent>) -> HTTPTransport {
    HTTPTransport { request, body in
      recorder.record(Sent(request: request, body: body))
      return HTTPStreamingResponse(
        head: HTTPResponse(status: status),
        body: AsyncThrowingStream { continuation in
          for chunk in chunks { continuation.yield(chunk) }
          continuation.finish()
        }
      )
    }
  }
}

/// A synthesis model that "speaks" each utterance as one chunk per character, after `delay`
/// for utterances that start with "Slow".
struct FakeSynthesisModel: SpeechSynthesisModel {
  let spoken = Recorder<Utterance>()

  var modelID: String { "fake" }
  func availability() async -> SpeechModelAvailability { .ready }
  func languages() async -> LanguageSupport { .unlisted }
  func voices() async throws -> [Voice] { [] }

  func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
    spoken.record(utterance)
    return AsyncThrowingStream { continuation in
      let work = Task {
        if utterance.text.hasPrefix("Slow") { try? await Task.sleep(for: .milliseconds(80)) }
        continuation.yield(AudioChunk(samples: [Float(utterance.text.count)], sampleRate: hz24k))
        continuation.finish()
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }
}

let hz16k = SampleRate(checked: 16_000)
let hz24k = SampleRate(checked: 24_000)
let hz48k = SampleRate(checked: 48_000)

func stream<Element: Sendable>(_ elements: [Element]) -> AsyncStream<Element> {
  AsyncStream { continuation in
    for element in elements { continuation.yield(element) }
    continuation.finish()
  }
}
