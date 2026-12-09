#if LocalSpeech
  import AnySpeechModel
  import LocalSpeech
  import Synchronization
  import Testing

  /// A listener hears its audio with its model: one listening at a time, its model made ready
  /// first, and its state told as it goes.
  struct SpeechListenerTests {
    /// A model that hears each chunk of audio as a turn of its own, naming how long it was. It can
    /// be one that isn't on the device yet, and one that fails as it hears.
    final class FakeModel: LiveSpeechTranscriptionModel, PreparableSpeechModel, LocalSpeechModel, Sendable {
      enum Hearing: Sendable {
        case hears
        case fails(SpeechModelError)
      }

      let hearing: Hearing
      private let availableAs: Mutex<SpeechModelAvailability>
      let prepared = Mutex(0)

      init(_ hearing: Hearing = .hears, availability: SpeechModelAvailability = .ready) {
        self.hearing = hearing
        self.availableAs = Mutex(availability)
      }

      var modelID: String { "fake" }
      func availability() async -> SpeechModelAvailability { availableAs.withLock { $0 } }
      func languages() async -> LanguageSupport { .unlisted }

      func prepare() async throws {
        prepared.withLock { $0 += 1 }
        availableAs.withLock { $0 = .ready }
      }

      func transcribe(live audio: AsyncStream<AudioChunk>, options: TranscriptionOptions)
        -> AsyncThrowingStream<TranscriptionEvent, any Error>
      {
        let hearing = hearing
        return AsyncThrowingStream { continuation in
          let work = Task {
            var turn = 0
            for await chunk in audio {
              if case .fails(let error) = hearing { return continuation.finish(throwing: error) }
              turn += 1
              continuation.yield(.final(TurnID("\(turn)"), "\(chunk.samples.count) samples"))
            }
            continuation.finish()
          }
          continuation.onTermination = { _ in work.cancel() }
        }
      }
    }

    /// Audio that's given as the test says: each chunk as it's fed, until it's ended.
    struct Fed: Sendable {
      let source: AudioSource
      let feed: AsyncStream<AudioChunk>.Continuation

      init(allowed: Bool = true) {
        let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self)
        self.feed = feed
        self.source = AudioSource(requestAccess: { allowed }, capture: { audio })
      }

      func say(_ samples: Int) throws {
        feed.yield(AudioChunk(samples: Array(repeating: 0, count: samples), sampleRate: try SampleRate(hertz: 16_000)))
      }
    }

    @Test func itSaysWhatItHearsAndIsIdleOnceItsAudioEnds() async throws {
      let fed = Fed()
      let listener = SpeechListener(model: FakeModel(), source: fed.source)
      #expect(await listener.state == .idle)

      let heard = try await listener.listen()
      #expect(await listener.state == .listening)
      try fed.say(3)
      try fed.say(5)
      fed.feed.finish()

      var events: [TranscriptionEvent] = []
      for try await event in heard { events.append(event) }
      #expect(events == [.final(TurnID("1"), "3 samples"), .final(TurnID("2"), "5 samples")])
      #expect(await eventually { await listener.state == .idle })
    }

    @Test func itListensOnceAtATime() async throws {
      let fed = Fed()
      let listener = SpeechListener(model: FakeModel(), source: fed.source)
      let heard = try await listener.listen()
      await #expect(throws: SpeechListener.Failure.alreadyListening) { _ = try await listener.listen() }
      // The first goes on.
      try fed.say(2)
      var events = heard.makeAsyncIterator()
      #expect(try await events.next() == .final(TurnID("1"), "2 samples"))
    }

    @Test func itDoesntListenWhenItMayNot() async throws {
      let listener = SpeechListener(model: FakeModel(), source: Fed(allowed: false).source)
      await #expect(throws: SpeechListener.Failure.accessDenied) { _ = try await listener.listen() }
      #expect(await listener.state == .failed(.accessDenied))
    }

    @Test func itGetsItsModelReadyFirst() async throws {
      let model = FakeModel(availability: .notPrepared)
      let listener = SpeechListener(model: model, source: Fed().source)
      // Held: letting go of what it hears stops the listening.
      let heard = try await listener.listen()
      #expect(model.prepared.withLock { $0 } == 1)
      #expect(await listener.state == .listening)
      _ = heard

      // A model the device can't run isn't got ready: it can't listen.
      let unsupported = SpeechListener(model: FakeModel(availability: .unsupportedDevice), source: Fed().source)
      await #expect(throws: SpeechListener.Failure.model(.unavailable(.unsupportedDevice))) {
        _ = try await unsupported.listen()
      }
    }

    @Test func stoppedItHearsNothingMoreAndListensAgain() async throws {
      let fed = Fed()
      let listener = SpeechListener(model: FakeModel(), source: fed.source)
      let heard = try await listener.listen()
      await listener.stop()
      #expect(await listener.state == .idle)
      var events: [TranscriptionEvent] = []
      for try await event in heard { events.append(event) }
      #expect(events.isEmpty)

      let again = Fed()
      let second = SpeechListener(model: FakeModel(), source: again.source)
      let first = try await second.listen()
      await second.stop()
      let next = try await second.listen()
      #expect(await second.state == .listening)
      _ = (first, next)
    }

    @Test func aModelThatFailsAsItHearsEndsTheListeningWithWhy() async throws {
      let fed = Fed()
      let failure = SpeechModelError.engineFailed("out of memory")
      let listener = SpeechListener(model: FakeModel(.fails(failure)), source: fed.source)
      let heard = try await listener.listen()
      try fed.say(1)
      await #expect(throws: failure) { for try await _ in heard {} }
      #expect(await eventually { await listener.state == .failed(.model(failure)) })
      fed.feed.finish()
    }

    /// Letting go of what it hears stops the listening, as stopping it does.
    @Test func lettingGoOfWhatItHearsStopsIt() async throws {
      let listener = SpeechListener(model: FakeModel(), source: Fed().source)
      _ = try await listener.listen()
      #expect(await eventually { await listener.state == .idle })
    }

    /// Whether `condition` comes to hold, within a moment.
    private func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
      for _ in 0..<100 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
      }
      return await condition()
    }
  }
#endif
