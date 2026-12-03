@testable import AnySpeechModel
import Foundation
import HTTPTypes
import Testing

let example = OpenAIEndpoint.compatible(baseURL: URL(string: "https://api.example.com/v1")!, apiKey: "sk")

@Suite struct OpenAISpeechSynthesisModelTests {
  @Test func pcmArrivesAsChunksWhateverTheByteBoundaries() async throws {
    let recorder = Recorder<Sent>()
    // 0.5, -0.5, 0.25 as 16-bit PCM, cut mid-sample.
    let pcm = Data([0x00, 0x40, 0x00, 0xC0, 0x00, 0x20])
    let model = OpenAISpeechSynthesisModel(
      endpoint: example, model: "gpt-4o-mini-tts",
      transport: .answering(chunks: [pcm.prefix(3), pcm.dropFirst(3)], recorder: recorder)
    )
    var samples: [Float] = []
    for try await chunk in model.synthesize(try Utterance("Hi.", voice: "marin", instructions: "Calm.")) {
      #expect(chunk.sampleRate.hertz == 24_000)
      samples += chunk.samples
    }
    #expect(samples.count == 3)
    #expect(abs(samples[0] - 0.5) < 0.001 && abs(samples[1] + 0.5) < 0.001 && abs(samples[2] - 0.25) < 0.001)
    let sent = try #require(recorder.all.first)
    #expect(sent.request.method == .post)
    #expect(sent.request.url?.absoluteString == "https://api.example.com/v1/audio/speech")
    #expect(sent.request.headerFields[.authorization] == "Bearer sk")
    let body = try JSONSerialization.jsonObject(with: try #require(sent.body)) as? [String: Any]
    #expect(body?["voice"] as? String == "marin")
    #expect(body?["instructions"] as? String == "Calm.")
    #expect(body?["response_format"] as? String == "pcm")
  }

  @Test func aServerErrorSaysWhatTheServerSaid() async throws {
    let model = OpenAISpeechSynthesisModel(
      endpoint: .openAI(apiKey: "wrong"), model: "gpt-4o-mini-tts",
      transport: .answering(.unauthorized, chunks: [Data(#"{"error":{"message":"Bad key.","code":"invalid_api_key"}}"#.utf8)], recorder: Recorder())
    )
    await #expect(throws: SpeechModelError.server(status: 401, message: "Bad key.", code: "invalid_api_key")) {
      for try await _ in model.synthesize(try Utterance("Hi.")) {}
    }
  }

  @Test func wavFromAServerThatSendsItIsRead() async throws {
    var wav = Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WAVEfmt ".utf8)
    wav += Data([16, 0, 0, 0, 1, 0, 1, 0, 0x80, 0x3E, 0, 0, 0, 0x7D, 0, 0, 2, 0, 16, 0])  // PCM mono 16 kHz
    wav += Data("data".utf8) + Data([0xFF, 0xFF, 0xFF, 0xFF]) + Data([0x00, 0x40])
    let model = OpenAISpeechSynthesisModel(
      endpoint: .compatible(baseURL: URL(string: "http://localhost:8880/v1")!), model: "kokoro", defaultVoice: "af_bella", audioFormat: .wav,
      transport: .answering(chunks: [wav], recorder: Recorder())
    )
    var chunks: [AudioChunk] = []
    for try await chunk in model.synthesize(try Utterance("Hi.")) { chunks.append(chunk) }
    #expect(chunks.map(\.sampleRate.hertz) == [16_000])
    #expect(chunks.first?.samples.count == 1)
  }

}

@Suite struct OpenAISpeechTranscriptionModelTests {
  @Test func samplesAreUploadedAsWAVAndTheTextComesBack() async throws {
    let recorder = Recorder<Sent>()
    let model = OpenAISpeechTranscriptionModel(
      endpoint: example, model: "gpt-4o-mini-transcribe",
      transport: .answering(chunks: [Data(#"{"text":" Hello there. "}"#.utf8)], recorder: recorder),
      makeBoundary: { "B" }
    )
    let audio = AudioChunk(samples: [0, 0.1, 0.2], sampleRate: hz16k)
    let transcript = try await SpeechTranscriptionSession(model: model, options: TranscriptionOptions(language: try Language(tag: "en-GB")))
      .transcribe(.audio(audio))
    #expect(transcript == Transcript(text: "Hello there."))
    let sent = try #require(recorder.all.first)
    #expect(sent.request.headerFields[.contentType] == "multipart/form-data; boundary=B")
    let body = String(decoding: try #require(sent.body), as: UTF8.self)
    #expect(body.contains("name=\"language\"\r\n\r\nen\r\n"))
    #expect(body.contains("filename=\"audio.wav\"\r\nContent-Type: audio/wav"))
    #expect(body.contains("RIFF"))
  }

  @Test func whisperSegmentsBecomeTheTranscriptsSegments() async throws {
    let model = OpenAISpeechTranscriptionModel(
      endpoint: example, model: "whisper-1",
      transport: .answering(chunks: [Data(#"{"text":"Hi. Bye.","language":"en","segments":[{"text":" Hi.","start":0,"end":1},{"text":" Bye.","start":1,"end":2.5}]}"#.utf8)], recorder: Recorder())
    )
    let transcript = try await model.transcribe(.encoded(Data("ID3".utf8), .mp3), options: TranscriptionOptions())
    #expect(transcript.language?.tag == "en")
    #expect(transcript.segments == [.init(text: "Hi.", start: .zero, end: .seconds(1)), .init(text: "Bye.", start: .seconds(1), end: .seconds(2.5))])
  }

  @Test func aFileOfAnUnknownTypeIsRefused() {
    #expect(throws: SpeechModelError.self) { try OpenAISpeechTranscriptionModel.file(.file(URL(fileURLWithPath: "/tmp/notes.txt"))) }
  }
}

@Suite struct OpenAIRealtimeTranscriptionModelTests {
  /// A server that transcribes the first audio it gets as "Hello." and has nothing left to commit.
  func fakeServer(sent: Recorder<String>, requests: Recorder<HTTPRequest>) -> WebSocketTransport {
    WebSocketTransport { request in
      requests.record(request)
      let (messages, server) = AsyncThrowingStream<WebSocketMessage, any Error>.makeStream()
      let appended = Recorder<Bool>()
      return WebSocketConnection(
        send: { message in
          guard case .text(let text) = message else { return }
          sent.record(text)
          if text.contains("input_audio_buffer.append"), appended.all.isEmpty {
            appended.record(true)
            for event in [
              #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a","delta":"Hel"}"#,
              #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a","delta":"lo"}"#,
              #"{"type":"input_audio_buffer.committed","item_id":"a","previous_item_id":null}"#,
              #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"Hello."}"#,
            ] {
              server.yield(.text(event))
            }
          }
          if text.contains("input_audio_buffer.commit\"") {
            server.yield(.text(#"{"type":"error","error":{"code":"input_audio_buffer_commit_empty","message":"Buffer too small."}}"#))
          }
        },
        messages: messages,
        close: { server.finish() }
      )
    }
  }

  @Test func audioIsResampledSentAndTranscribedTurnByTurn() async throws {
    let sent = Recorder<String>()
    let requests = Recorder<HTTPRequest>()
    let model = OpenAIRealtimeTranscriptionModel(endpoint: example, webSocket: fakeServer(sent: sent, requests: requests))
    let audio = stream([AudioChunk(samples: Array(repeating: 0.1, count: 4_800), sampleRate: hz48k)])
    var events: [TranscriptionEvent] = []
    for try await event in LiveTranscriptionSession(model: model, options: TranscriptionOptions(language: try Language(tag: "en"))).transcribe(audio) {
      events.append(event)
    }
    #expect(events == [.partial(TurnID("a"), "Hel"), .partial(TurnID("a"), "Hello"), .final(TurnID("a"), "Hello.")])
    #expect(requests.all.first?.url?.absoluteString == "wss://api.example.com/v1/realtime?intent=transcription")
    #expect(requests.all.first?.headerFields[.authorization] == "Bearer sk")
    let messages = sent.all
    #expect(messages.first?.contains(#""type":"session.update""#) == true)
    #expect(messages.first?.contains(#""languages":["en"]"#) == true)
    // 4,800 samples at 48 kHz are 2,400 at 24 kHz: 4,800 bytes, 6,400 in base64.
    let append = try #require(messages.first { $0.contains("input_audio_buffer.append") })
    let json = try JSONSerialization.jsonObject(with: Data(append.utf8)) as? [String: String]
    #expect(Data(base64Encoded: json?["audio"] ?? "")?.count == 4_800)
  }

  @Test func aSessionErrorFailsTheStream() async throws {
    let transport = WebSocketTransport { _ in
      let (messages, server) = AsyncThrowingStream<WebSocketMessage, any Error>.makeStream()
      server.yield(.text(#"{"type":"error","error":{"code":"invalid_api_key","message":"Bad key."}}"#))
      return WebSocketConnection(send: { _ in }, messages: messages, close: { server.finish() })
    }
    let model = OpenAIRealtimeTranscriptionModel(endpoint: .openAI(apiKey: "bad"), webSocket: transport)
    let (audio, _) = AsyncStream<AudioChunk>.makeStream()
    await #expect(throws: SpeechModelError.sessionFailed(code: "invalid_api_key", message: "Bad key.")) {
      for try await _ in model.transcribe(live: audio, options: TranscriptionOptions()) {}
    }
  }
}
