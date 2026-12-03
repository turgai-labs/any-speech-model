import HTTPTypes
import OpenAIAudio
import SpeechAudio
public import SpeechNetworking

/// OpenAI's realtime transcription, over a WebSocket: text as the words are spoken.
public struct OpenAIRealtimeTranscriptionModel: LiveSpeechTranscriptionModel {
  /// How the server splits what it hears into turns.
  public enum TurnDetection: Equatable, Sendable {
    /// Each pause of at least `silence` ends a turn.
    case serverVAD(silence: Duration)
    /// Only the end of the audio ends the turn.
    case none
  }

  public let endpoint: OpenAIEndpoint
  public let model: String
  public let turnDetection: TurnDetection
  /// How long to wait, once the audio ends, for the turns still being transcribed.
  public let drainTimeout: Duration
  public let webSocket: WebSocketTransport

  public init(
    endpoint: OpenAIEndpoint,
    model: String = "gpt-live-transcribe",
    turnDetection: TurnDetection = .serverVAD(silence: .milliseconds(500)),
    drainTimeout: Duration = .seconds(10),
    webSocket: WebSocketTransport = .default
  ) {
    self.endpoint = endpoint
    self.model = model
    self.turnDetection = turnDetection
    self.drainTimeout = drainTimeout
    self.webSocket = webSocket
  }

  public var modelID: String { model }

  public func availability() async -> SpeechModelAvailability { .ready }

  /// The server's model decides.
  public func languages() async -> LanguageSupport { .unlisted }

  public func transcribe(live audio: AsyncStream<AudioChunk>, options: TranscriptionOptions) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
    let settings = RealtimeTranscriptionSettings(
      model: model,
      languages: options.language.map { [$0.code] } ?? [],
      prompt: options.prompt,
      turnDetection: {
        switch turnDetection {
        case .serverVAD(let silence): .serverVAD(silence: silence)
        case .none: .none
        }
      }()
    )
    let (server, webSocket, drainTimeout) = (Server(endpoint), webSocket, drainTimeout)
    return AsyncThrowingStream { continuation in
      let work = Task {
        do {
          let opening = try mapping { () throws(OpenAIAudioError) in try settings.request(to: server) }
          let update = try mapping { () throws(OpenAIAudioError) in try settings.update.json() }
          let connection = try await webSocket.connect(HTTPRequest(opening))
          do {
            try await connection.send(.text(update))
            try await Self.run(connection, audio: audio, drainTimeout: drainTimeout) { continuation.yield($0) }
            await connection.close()
          } catch {
            await connection.close()
            throw error
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  /// Sends the audio while it reads the server's events, and carries out what the session's
  /// state says each event calls for, until it says it's done.
  private static func run(
    _ connection: WebSocketConnection,
    audio: AsyncStream<AudioChunk>,
    drainTimeout: Duration,
    yield: @escaping @Sendable (TranscriptionEvent) -> Void
  ) async throws {
    let (inputs, feed) = AsyncThrowingStream<RealtimeTranscription.Input, any Error>.makeStream()
    try await withThrowingTaskGroup { group in
      group.addTask {
        do {
          for try await message in connection.messages {
            switch message {
            case .text(let text): feed.yield(.server(try mapping { () throws(OpenAIAudioError) in try RealtimeServerEvent.decode(text) }))
            case .binary: continue
            }
          }
          feed.finish()
        } catch {
          feed.finish(throwing: error)
        }
      }
      group.addTask {
        do {
          var resampling = Resampling.none
          for await chunk in audio {
            let samples = resampling.resample(try PCMAudio(chunk))
            if samples.isEmpty { continue }
            let append = try mapping { () throws(OpenAIAudioError) in try RealtimeClientEvent.append(audio: PCMEncoder.int16(samples)).json() }
            try await connection.send(.text(append))
          }
          feed.yield(.audioEnded)
          try await Task.sleep(for: drainTimeout)
          feed.yield(.timedOut)
        } catch is CancellationError {
        } catch {
          feed.finish(throwing: error)
        }
      }
      var state = RealtimeTranscription()
      events: for try await input in inputs {
        for effect in state.handle(input) {
          switch effect {
          case .send(let event): try await connection.send(.text(try mapping { () throws(OpenAIAudioError) in try event.json() }))
          case .partial(let item, let text): yield(.partial(TurnID(item), text))
          case .final(let item, let text): yield(.final(TurnID(item), text))
          case .failed(let item, let message): yield(.failed(TurnID(item), reason: message))
          case .finish: break events
          case .fail(let code, let message): throw SpeechModelError.sessionFailed(code: code, message: message)
          }
        }
      }
      group.cancelAll()
    }
  }
}

/// Audio on its way to the session's 24 kHz: a resampler for the rate it's coming at, made when
/// the first chunk says what that is, and again if it changes.
private enum Resampling {
  case none
  case from(Resampler)

  mutating func resample(_ audio: PCMAudio) -> [Float] {
    var resampler: Resampler
    switch self {
    case .from(let current) where current.source == audio.sampleRate: resampler = current
    case .from, .none: resampler = Resampler(from: audio.sampleRate, to: .hz24k)
    }
    let samples = resampler.resample(audio.samples)
    self = .from(resampler)
    return samples
  }
}
