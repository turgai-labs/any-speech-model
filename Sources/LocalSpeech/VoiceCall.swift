#if LocalSpeech
  public import AnySpeechModel

  /// A spoken conversation on the device: it listens for what the person says and speaks what
  /// they're answered, both with models that run on the device. When the person starts speaking,
  /// whatever it's saying stops.
  public actor VoiceCall {
    /// Who listens for it, and who speaks for it: each says how it's doing.
    public nonisolated let listener: SpeechListener
    public nonisolated let speaker: SpeechSpeaker
    private let audio: CallAudio

    /// A call that hears with `hearing` and speaks with `voice`, through `audio`.
    public init(
      hearing: any LiveSpeechTranscriptionModel & LocalSpeechModel,
      options: TranscriptionOptions = TranscriptionOptions(),
      voice: any SpeechSynthesisModel & LocalSpeechModel, voiceID: Voice.ID? = nil, language: Language? = nil,
      rate: SpeakingRate? = nil, audio: CallAudio
    ) {
      self.listener = SpeechListener(model: hearing, options: options, source: audio.source)
      self.speaker = SpeechSpeaker(model: voice, voice: voiceID, language: language, rate: rate, output: audio.output)
      self.audio = audio
    }

    /// Starts the call: what the person says, turn by turn, each turn's text so far and then its
    /// text for good, until the stream is dropped or the call ends. What it's saying stops as
    /// soon as the person is heard.
    public func start() async throws(SpeechListener.Failure) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
      let heard = try await listener.listen()
      let speaker = speaker
      return AsyncThrowingStream { continuation in
        let work = Task {
          do {
            for try await event in heard {
              switch event {
              case .partial, .final:
                // The person is speaking: it stops, mid-sentence.
                if await speaker.state == .speaking { await speaker.stop() }
              case .failed:
                break
              }
              continuation.yield(event)
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }

    /// Says `text`, as it arrives, in place of whatever it was saying: it returns once the last of
    /// it has been heard, or it was cut off, by the person speaking or by what it says next.
    public func say<Text: AsyncSequence & Sendable>(_ text: Text) async throws(SpeechSpeaker.Failure)
    where Text.Element == String {
      await speaker.stop()
      try await speaker.speak(text)
    }

    /// Says `text`, in place of whatever it was saying.
    public func say(_ text: String) async throws(SpeechSpeaker.Failure) {
      await speaker.stop()
      try await speaker.speak(text)
    }

    /// Ends the call: it stops listening and speaking, and lets its audio go.
    public func end() async {
      await listener.stop()
      await speaker.stop()
      await audio.end()
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension VoiceCall {
      /// A call on the device's microphone and speaker, which doesn't hear itself.
      public init(
        hearing: any LiveSpeechTranscriptionModel & LocalSpeechModel,
        options: TranscriptionOptions = TranscriptionOptions(),
        voice: any SpeechSynthesisModel & LocalSpeechModel, voiceID: Voice.ID? = nil, language: Language? = nil,
        rate: SpeakingRate? = nil
      ) {
        self.init(
          hearing: hearing, options: options, voice: voice, voiceID: voiceID, language: language, rate: rate,
          audio: .device())
      }
    }
  #endif
#endif
