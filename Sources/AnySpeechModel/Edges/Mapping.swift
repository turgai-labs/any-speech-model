import HTTPTypes
import HTTPTypesFoundation
import OpenAIAudio
import SpeechAudio
import SpeechNetworking

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

// Where this module's domain meets the others': each type turned into the other, and each other
// domain's error into this one's.

extension Server {
  init(_ endpoint: OpenAIEndpoint) {
    switch endpoint {
    case .openAI(let key): self = .openAI(apiKey: key)
    case .compatible(let url, let key): self = .compatible(baseURL: url, apiKey: key)
    }
  }
}

extension HTTPRequest {
  /// OpenAI's request as an HTTP request.
  init(_ request: OpenAIAudio.Request) throws(SpeechModelError) {
    var fields = HTTPFields()
    for header in request.headers {
      guard let name = HTTPField.Name(header.name) else { throw .invalidRequest("\(header.name) isn't a header name.") }
      fields.append(HTTPField(name: name, value: header.value))
    }
    let method: HTTPRequest.Method =
      switch request.method {
      case .get: .get
      case .post: .post
      }
    self.init(method: method, url: request.url, headerFields: fields)
  }
}

extension AudioChunk {
  /// Audio whose rate another domain has already checked.
  init(_ audio: PCMAudio) {
    self.init(samples: audio.samples, sampleRate: SampleRate(checked: audio.sampleRate.hertz))
  }
}

extension PCMAudio {
  init(_ chunk: AudioChunk) throws(SpeechModelError) {
    do {
      self.init(samples: chunk.samples, sampleRate: try SpeechAudio.SampleRate(hertz: chunk.sampleRate.hertz))
    } catch {
      throw .invalidAudio(error.description)
    }
  }
}

extension SpeechModelError {
  init(_ error: APIError) {
    self = .server(status: error.status, message: error.message, code: error.code)
  }

  init(_ error: OpenAIAudioError) {
    switch error {
    case .unencodable, .invalidPath, .invalidURL: self = .invalidRequest(error.description)
    case .malformedEvent, .missingField: self = .invalidResponse(error.description)
    }
  }
}

/// Runs `work`, with OpenAI's wire errors as this domain's.
func mapping<Value>(_ work: () throws(OpenAIAudioError) -> Value) throws(SpeechModelError) -> Value {
  do {
    return try work()
  } catch {
    throw SpeechModelError(error)
  }
}

extension Transcript {
  init(_ response: TranscriptionResponse) {
    self.init(
      text: response.text.trimmingWhitespace(),
      // Whisper names a language in English ("english"), not by tag: a language that isn't a tag
      // is left out, not a failure of the transcript.
      language: response.language.flatMap { try? Language(tag: $0) },
      segments: (response.segments ?? []).map {
        Segment(text: $0.text.trimmingWhitespace(), start: .seconds($0.start), end: .seconds($0.end))
      }
    )
  }
}

extension HTTPStreamingResponse {
  /// The response, when it's a success; the server's error when it isn't.
  func successful() async throws -> HTTPStreamingResponse {
    switch head.status.kind {
    case .successful: self
    default: throw SpeechModelError(APIError(status: head.status.code, body: try await collect()))
    }
  }
}
