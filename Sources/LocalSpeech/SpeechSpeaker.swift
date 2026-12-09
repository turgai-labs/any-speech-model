#if LocalSpeech
  public import AnySpeechModel

  /// Speaks text aloud on the device with a model that runs there: the text never leaves the device.
  ///
  /// Text is spoken sentence by sentence as it arrives, so the first sentence is heard while the
  /// rest is still being written. It speaks one thing at a time, and can be stopped mid-sentence.
  public actor SpeechSpeaker {
    public enum State: Equatable, Sendable {
      case idle
      /// Getting its model ready.
      case preparing
      case speaking
      /// It stopped, or never started, for this: speaking again tries anew.
      case failed(Failure)
    }

    /// Why it isn't speaking.
    public enum Failure: Error, Equatable, Sendable {
      /// It's speaking, or getting ready to: one thing at a time.
      case alreadySpeaking
      /// Its model can't be used, or failed while it spoke.
      case model(SpeechModelError)
      /// Something else went wrong, in its own words.
      case other(String)
    }

    private let session: SpeechSynthesisSession
    private let output: AudioOutput
    public private(set) var state: State = .idle
    /// Which speaking this is: one that was stopped doesn't change what the next one is.
    private var run = 0
    private var playing: Task<Void, any Error>?

    /// A speaker that plays what `model` speaks on `output`, in the voice, language and at the
    /// rate given.
    public init(
      model: any SpeechSynthesisModel & LocalSpeechModel, voice: Voice.ID? = nil, language: Language? = nil,
      rate: SpeakingRate? = nil, output: AudioOutput
    ) {
      self.session = SpeechSynthesisSession(model: model, voice: voice, language: language, rate: rate)
      self.output = output
    }

    /// Speaks `text`, and returns once the last of it has been heard, or it was stopped.
    public func speak(_ text: String) async throws(Failure) {
      try await speak(
        AsyncStream<String> { continuation in
          continuation.yield(text)
          continuation.finish()
        })
    }

    /// Speaks text as it arrives, each sentence once it ends, and returns once the last of it has
    /// been heard, or it was stopped.
    public func speak<Text: AsyncSequence & Sendable>(_ text: Text) async throws(Failure)
    where Text.Element == String {
      switch state {
      case .preparing, .speaking: throw .alreadySpeaking
      case .idle, .failed: break
      }
      run += 1
      let run = run
      state = .preparing
      do {
        try await ready(session.model)
        // Stopped while it got ready: nothing is spoken.
        guard self.run == run else { return }
        state = .speaking
        let (output, audio) = (output, session.speak(text))
        let playing = Task { try await output.play(audio) }
        self.playing = playing
        try await playing.value
      } catch {
        // Stopped, it ended as asked; otherwise it failed.
        guard self.run == run else { return }
        playing = nil
        let failure = Failure(error)
        state = .failed(failure)
        throw failure
      }
      guard self.run == run else { return }
      playing = nil
      state = .idle
    }

    /// Stops speaking, mid-sentence: what hasn't been heard yet isn't.
    public func stop() async {
      run += 1
      playing?.cancel()
      playing = nil
      state = .idle
      await output.stop()
    }
  }

  extension SpeechSpeaker.Failure {
    /// Why speaking failed, from what was thrown.
    init(_ error: any Error) {
      switch error {
      case let failure as SpeechSpeaker.Failure: self = failure
      case let error as SpeechModelError: self = .model(error)
      default: self = .other(String(describing: error))
      }
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension SpeechSpeaker {
      /// A speaker that plays what `model` speaks on the device's speaker.
      public init(
        model: any SpeechSynthesisModel & LocalSpeechModel, voice: Voice.ID? = nil, language: Language? = nil,
        rate: SpeakingRate? = nil
      ) {
        self.init(model: model, voice: voice, language: language, rate: rate, output: .speaker)
      }
    }
  #endif
#endif
