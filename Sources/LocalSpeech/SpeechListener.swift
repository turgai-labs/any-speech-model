#if LocalSpeech
  public import AnySpeechModel

  /// Listens to audio on the device with a model that runs there, and says what it hears: the audio
  /// never leaves the device.
  ///
  /// It holds its audio for as long as it listens: one listening at a time. Before it listens it
  /// asks whether it may, and gets its model onto the device and loaded when it isn't yet.
  public actor SpeechListener {
    public enum State: Equatable, Sendable {
      case idle
      /// Asking whether it may listen, and getting its model ready.
      case preparing
      case listening
      /// It stopped, or never started, for this: listening again tries anew.
      case failed(Failure)
    }

    /// Why it isn't listening.
    public enum Failure: Error, Equatable, Sendable {
      /// It's listening, or getting ready to: one at a time.
      case alreadyListening
      /// It may not hear the audio: for a microphone, the person said no.
      case accessDenied
      /// Its model can't be used, or failed while it heard.
      case model(SpeechModelError)
      /// Something else went wrong, in its own words.
      case other(String)
    }

    private let model: any LiveSpeechTranscriptionModel & LocalSpeechModel
    private let options: TranscriptionOptions
    private let source: AudioSource
    public private(set) var state: State = .idle
    /// Which listening this is: one that was stopped doesn't change what the next one is.
    private var run = 0
    private var hearing: Task<Void, Never>?

    /// A listener that hears `source` with `model`.
    public init(
      model: any LiveSpeechTranscriptionModel & LocalSpeechModel, options: TranscriptionOptions = TranscriptionOptions(),
      source: AudioSource
    ) {
      self.model = model
      self.options = options
      self.source = source
    }

    /// Starts listening: what's said, turn by turn, each turn's text so far and then its text for
    /// good, until the stream is dropped, ``stop()`` is called, or its audio ends. Stopped before
    /// it started, it gives nothing.
    public func listen() async throws(Failure) -> AsyncThrowingStream<TranscriptionEvent, any Error> {
      switch state {
      case .preparing, .listening: throw .alreadyListening
      case .idle, .failed: break
      }
      run += 1
      let run = run
      state = .preparing
      let events: AsyncThrowingStream<TranscriptionEvent, any Error>
      do {
        guard await source.requestAccess() else { throw Failure.accessDenied }
        try await ready()
        guard self.run == run else { return AsyncThrowingStream { $0.finish() } }
        events = model.transcribe(live: try source.capture(), options: options)
      } catch {
        let failure = Failure(error)
        if self.run == run { state = .failed(failure) }
        throw failure
      }

      state = .listening
      let (heard, hearing) = AsyncThrowingStream<TranscriptionEvent, any Error>.makeStream()
      let work = Task { [weak self] in
        do {
          for try await event in events { hearing.yield(event) }
          hearing.finish()
          await self?.ended(run, with: nil)
        } catch {
          hearing.finish(throwing: error)
          await self?.ended(run, with: Failure(error))
        }
      }
      hearing.onTermination = { _ in work.cancel() }
      self.hearing = work
      return heard
    }

    /// Stops listening, or getting ready to: its audio is let go.
    public func stop() {
      run += 1
      hearing?.cancel()
      hearing = nil
      state = .idle
    }

    /// Its model on the device and loaded, got there when it can be and isn't.
    private func ready() async throws {
      let availability = await model.availability()
      switch availability {
      case .ready:
        return
      case .preparing, .missingAssets, .notPrepared:
        guard let preparable = model as? any PreparableSpeechModel else {
          throw Failure.model(.unavailable(availability))
        }
        try await preparable.prepare()
      case .unsupportedLanguage, .unsupportedDevice:
        throw Failure.model(.unavailable(availability))
      }
    }

    /// The listening `run` is over: unless it was stopped, or another started since.
    private func ended(_ run: Int, with failure: Failure?) {
      guard self.run == run else { return }
      hearing = nil
      state = failure.map(State.failed) ?? .idle
    }
  }

  extension SpeechListener.Failure {
    /// Why listening failed, from what was thrown.
    init(_ error: any Error) {
      switch error {
      case let failure as SpeechListener.Failure: self = failure
      case let error as SpeechModelError: self = .model(error)
      default: self = .other(String(describing: error))
      }
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension SpeechListener {
      /// A listener that hears the device's microphone with `model`.
      public init(model: any LiveSpeechTranscriptionModel & LocalSpeechModel, options: TranscriptionOptions = TranscriptionOptions()) {
        self.init(model: model, options: options, source: .microphone)
      }
    }
  #endif
#endif
