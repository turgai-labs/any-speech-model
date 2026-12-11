import Foundation
import OpenAIAudio
import Testing

let server = Server.compatible(baseURL: URL(string: "https://api.example.com/v1")!, apiKey: "sk-test")

@Suite struct SpeechRequestTests {
  @Test func itPostsJSONWithTheKey() throws {
    let request = try SpeechRequest(model: "gpt-4o-mini-tts", input: "Hi there.", voice: "marin", instructions: "Warm.", speed: 1.25, format: .pcm)
      .request(to: server)
    #expect(request.method == .post)
    #expect(request.url.absoluteString == "https://api.example.com/v1/audio/speech")
    #expect(request.headers.contains(.init(name: "Authorization", value: "Bearer sk-test")))
    #expect(request.headers.contains(.init(name: "Content-Type", value: "application/json")))
    let body = String(decoding: try #require(request.body), as: UTF8.self)
    #expect(body == #"{"input":"Hi there.","instructions":"Warm.","model":"gpt-4o-mini-tts","response_format":"pcm","speed":1.25,"voice":"marin"}"#)
  }

  @Test func aServerWithoutAKeyGetsNoAuthorization() throws {
    let local = Server.compatible(baseURL: URL(string: "http://localhost:8880/v1")!, apiKey: nil)
    let request = try SpeechRequest(model: "kokoro", input: "Hi.", voice: "af_bella", instructions: nil, speed: nil, format: .wav).request(to: local)
    #expect(!request.headers.contains { $0.name == "Authorization" })
    #expect(String(decoding: request.body ?? Data(), as: UTF8.self) == #"{"input":"Hi.","model":"kokoro","response_format":"wav","voice":"af_bella"}"#)
  }

  @Test func openAIsOwnServerIsBuiltWithoutAURLToGetWrong() throws {
    let request = try SpeechRequest(model: "tts-1", input: "Hi.", voice: "alloy", instructions: nil, speed: nil, format: .pcm).request(to: .openAI(apiKey: "sk"))
    #expect(request.url.absoluteString == "https://api.openai.com/v1/audio/speech")
  }

  @Test func aSpeedThatIsntANumberIsRefused() {
    #expect(throws: OpenAIAudioError.self) {
      try SpeechRequest(model: "tts-1", input: "Hi.", voice: "alloy", instructions: nil, speed: .nan, format: .pcm).request(to: server)
    }
  }
}

@Suite struct TranscriptionRequestTests {
  @Test func itPostsMultipartWithTheBoundaryGiven() throws {
    let file = TranscriptionRequest.File(data: Data("RIFF".utf8), filename: "audio.wav", contentType: "audio/wav")
    let request = try TranscriptionRequest(model: "whisper-1", file: file, language: "en", prompt: nil, detail: TranscriptionRequest.detail(for: "whisper-1"))
      .request(to: server, boundary: "B")
    #expect(request.url.absoluteString == "https://api.example.com/v1/audio/transcriptions")
    #expect(request.headers.contains(.init(name: "Content-Type", value: "multipart/form-data; boundary=B")))
    let body = String(decoding: try #require(request.body), as: UTF8.self)
    #expect(
      body == [
        "--B", #"Content-Disposition: form-data; name="model""#, "", "whisper-1",
        "--B", #"Content-Disposition: form-data; name="response_format""#, "", "verbose_json",
        "--B", #"Content-Disposition: form-data; name="language""#, "", "en",
        "--B", #"Content-Disposition: form-data; name="file"; filename="audio.wav""#, "Content-Type: audio/wav", "", "RIFF",
        "--B--", "",
      ].joined(separator: "\r\n"))
  }

  @Test func onlyWhisperGivesSegments() {
    #expect(TranscriptionRequest.detail(for: "whisper-1") == .verbose)
    #expect(TranscriptionRequest.detail(for: "gpt-4o-mini-transcribe") == .text)
  }

  @Test func responsesDecodeWithAndWithoutSegments() throws {
    let plain = try TranscriptionResponse.decode(Data(#"{"text":"Hello.","usage":{"type":"tokens","input_tokens":3}}"#.utf8))
    #expect(plain == TranscriptionResponse(text: "Hello.", language: nil, duration: nil, segments: nil))
    let verbose = try TranscriptionResponse.decode(
      Data(#"{"text":"Hi. Bye.","language":"english","duration":2.5,"segments":[{"id":0,"text":"Hi.","start":0,"end":1.2},{"id":1,"text":"Bye.","start":1.2,"end":2.5}]}"#.utf8))
    #expect(verbose.segments?.map(\.text) == ["Hi.", "Bye."])
    #expect(verbose.segments?.last?.end == 2.5)
  }

  @Test func errorsSayWhatTheServerSaid() {
    let error = APIError(status: 401, body: Data(#"{"error":{"message":"Incorrect API key provided.","type":"invalid_request_error","code":"invalid_api_key"}}"#.utf8))
    #expect(error == APIError(status: 401, message: "Incorrect API key provided.", code: "invalid_api_key"))
    #expect(APIError(status: 502, body: Data("Bad Gateway".utf8)).message == "Bad Gateway")
  }
}

@Suite struct RealtimeEventTests {
  let settings = RealtimeTranscriptionSettings(model: "gpt-4o-transcribe", language: "en", prompt: nil, turnDetection: .serverVAD(silence: .milliseconds(500)))

  @Test func theSessionOpensOnAWebSocketURL() throws {
    let request = try settings.request(to: server)
    #expect(request.method == .get)
    #expect(request.url.absoluteString == "wss://api.example.com/v1/realtime?intent=transcription")
    #expect(request.headers.contains(.init(name: "Authorization", value: "Bearer sk-test")))
    let local = Server.compatible(baseURL: URL(string: "http://localhost:8000/v1")!, apiKey: nil)
    #expect(try settings.request(to: local).url.absoluteString == "ws://localhost:8000/v1/realtime?intent=transcription")
  }

  @Test func theUpdateConfiguresTranscription() throws {
    #expect(
      try settings.update.json()
        == #"{"session":{"audio":{"input":{"format":{"rate":24000,"type":"audio/pcm"},"transcription":{"language":"en","model":"gpt-4o-transcribe"},"turn_detection":{"silence_duration_ms":500,"type":"server_vad"}}},"type":"transcription"},"type":"session.update"}"#
    )
    let manual = RealtimeTranscriptionSettings(model: "m", language: nil, prompt: "Names: Turgai.", turnDetection: .none)
    #expect(try manual.update.json().contains(#""turn_detection":null"#))
    // With no language, the model tells it turn by turn.
    #expect(try !manual.update.json().contains(#""language""#))
    #expect(try manual.update.json().contains(#""prompt":"Names: Turgai.""#))
  }

  @Test func audioIsSentAsBase64() throws {
    #expect(try RealtimeClientEvent.append(audio: Data([0, 1, 2])).json() == #"{"audio":"AAEC","type":"input_audio_buffer.append"}"#)
    #expect(try RealtimeClientEvent.commit.json() == #"{"type":"input_audio_buffer.commit"}"#)
  }

  @Test func eventsMissingWhatTheirTypeHasAreRefused() {
    #expect(throws: OpenAIAudioError.missingField(type: "conversation.item.input_audio_transcription.delta", field: "delta")) {
      try RealtimeServerEvent.decode(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a"}"#)
    }
    #expect(throws: OpenAIAudioError.malformedEvent("nope")) { try RealtimeServerEvent.decode("nope") }
  }

  @Test func serverEventsDecode() throws {
    #expect(try RealtimeServerEvent.decode(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"i1","delta":"Hel"}"#) == .delta(itemID: "i1", text: "Hel"))
    #expect(
      try RealtimeServerEvent.decode(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"i1","transcript":"Hello."}"#)
        == .completed(itemID: "i1", transcript: "Hello."))
    #expect(try RealtimeServerEvent.decode(#"{"type":"input_audio_buffer.committed","item_id":"i1","previous_item_id":null}"#) == .committed(itemID: "i1"))
    #expect(
      try RealtimeServerEvent.decode(#"{"type":"error","error":{"type":"invalid_request_error","code":"bad","message":"No."}}"#) == .error(code: "bad", message: "No."))
    #expect(try RealtimeServerEvent.decode(#"{"type":"session.created","session":{}}"#) == .other(type: "session.created"))
  }
}

@Suite struct RealtimeTranscriptionTests {
  @Test func deltasBuildATurnUntilItsComplete() {
    var state = RealtimeTranscription()
    #expect(state.handle(.server(.delta(itemID: "a", text: "Hel"))) == [.partial(itemID: "a", text: "Hel")])
    #expect(state.handle(.server(.delta(itemID: "a", text: "lo"))) == [.partial(itemID: "a", text: "Hello")])
    #expect(state.handle(.server(.completed(itemID: "a", transcript: "Hello."))) == [.final(itemID: "a", text: "Hello.")])
    #expect(state.handle(.server(.delta(itemID: "a", text: "late"))) == [])
  }

  @Test func aTurnOpensAsSpeechStarts() throws {
    var state = RealtimeTranscription()
    #expect(state.handle(.server(.speechStarted(itemID: "a"))) == [.partial(itemID: "a", text: "")])
    #expect(state.handle(.server(.speechStarted(itemID: "a"))) == [])
    #expect(state.handle(.server(.delta(itemID: "a", text: "Hi"))) == [.partial(itemID: "a", text: "Hi")])
    _ = state.handle(.server(.completed(itemID: "a", transcript: "Hi.")))
    #expect(state.handle(.server(.speechStarted(itemID: "a"))) == [])
    #expect(
      try RealtimeServerEvent.decode(#"{"type":"input_audio_buffer.speech_started","item_id":"b","audio_start_ms":10}"#)
        == .speechStarted(itemID: "b"))
  }

  @Test func theEndOfAudioCommitsAndFinishesOnceEveryTurnIsIn() {
    var state = RealtimeTranscription()
    _ = state.handle(.server(.committed(itemID: "a")))
    #expect(state.handle(.audioEnded) == [.send(.commit)])
    #expect(state.handle(.server(.committed(itemID: "b"))) == [])
    #expect(state.handle(.server(.completed(itemID: "a", transcript: "One."))) == [.final(itemID: "a", text: "One.")])
    #expect(state.handle(.server(.completed(itemID: "b", transcript: "Two."))) == [.final(itemID: "b", text: "Two."), .finish])
    #expect(state.handle(.server(.delta(itemID: "c", text: "after the end"))) == [])
  }

  @Test func nothingLeftToCommitFinishes() {
    var state = RealtimeTranscription()
    _ = state.handle(.audioEnded)
    #expect(state.handle(.server(.error(code: "input_audio_buffer_commit_empty", message: "Buffer too small."))) == [.finish])
  }

  @Test func aTurnCompletedBeforeItsCommitIsNotWaitedFor() {
    var state = RealtimeTranscription()
    _ = state.handle(.audioEnded)
    _ = state.handle(.server(.completed(itemID: "a", transcript: "Quick.")))
    #expect(state.handle(.server(.committed(itemID: "a"))) == [.finish])
  }

  @Test func otherErrorsFailTheSession() {
    var state = RealtimeTranscription()
    #expect(state.handle(.server(.error(code: "invalid_api_key", message: "No."))) == [.fail(code: "invalid_api_key", message: "No.")])
    #expect(state.handle(.audioEnded) == [])
  }

  @Test func timingOutFinishesOnlyAfterTheAudioEnds() {
    var state = RealtimeTranscription()
    #expect(state.handle(.timedOut) == [])
    _ = state.handle(.audioEnded)
    _ = state.handle(.server(.committed(itemID: "a")))
    #expect(state.handle(.timedOut) == [.finish])
  }
}
