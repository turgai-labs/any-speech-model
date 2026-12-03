/// Transcribes recorded audio with a model.
public struct SpeechTranscriptionSession: Sendable {
  public let model: any SpeechTranscriptionModel
  public var options: TranscriptionOptions

  public init(model: any SpeechTranscriptionModel, options: TranscriptionOptions = TranscriptionOptions()) {
    self.model = model
    self.options = options
  }

  public func transcribe(_ audio: AudioInput) async throws -> Transcript {
    try await model.transcribe(audio, options: options)
  }
}

/// Transcribes audio as it's heard with a model.
public struct LiveTranscriptionSession: Sendable {
  public let model: any LiveSpeechTranscriptionModel
  public var options: TranscriptionOptions

  public init(model: any LiveSpeechTranscriptionModel, options: TranscriptionOptions = TranscriptionOptions()) {
    self.model = model
    self.options = options
  }

  /// What's said in `audio`, turn by turn, as it's heard.
  public func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
    model.transcribe(live: audio, options: options)
  }

  /// The whole transcript so far, after each event.
  public func transcript(of audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<LiveTranscript, any Error> {
    let events = transcribe(audio)
    return AsyncThrowingStream { continuation in
      let work = Task {
        do {
          var transcript = LiveTranscript()
          for try await event in events {
            transcript.apply(event)
            continuation.yield(transcript)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }
}
