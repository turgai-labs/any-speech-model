#if LocalSpeech
  import AnySpeechModel
  import LocalSpeech
  import Synchronization
  import Testing

  /// A speaker speaks its text with its model on its output: sentence by sentence, one thing at a
  /// time, and stopped mid-way when asked.
  struct SpeechSpeakerTests {
    /// A model that speaks each sentence as one chunk, as long as the sentence, after a moment.
    final class FakeVoice: SpeechSynthesisModel, PreparableSpeechModel, LocalSpeechModel, Sendable {
      enum Speaking: Sendable {
        case speaks
        case fails(SpeechModelError)
      }

      let speaking: Speaking
      private let availableAs: Mutex<SpeechModelAvailability>
      let prepared = Mutex(0)
      let spoken = Mutex<[String]>([])

      init(_ speaking: Speaking = .speaks, availability: SpeechModelAvailability = .ready) {
        self.speaking = speaking
        self.availableAs = Mutex(availability)
      }

      var modelID: String { "fake-voice" }
      func availability() async -> SpeechModelAvailability { availableAs.withLock { $0 } }
      func languages() async -> LanguageSupport { .unlisted }
      func voices() async throws -> [Voice] { [] }

      func prepare() async throws {
        prepared.withLock { $0 += 1 }
        availableAs.withLock { $0 = .ready }
      }

      func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error> {
        AsyncThrowingStream { continuation in
          let work = Task {
            if case .fails(let error) = self.speaking { return continuation.finish(throwing: error) }
            self.spoken.withLock { $0.append(utterance.text) }
            do {
              continuation.yield(
                AudioChunk(
                  samples: Array(repeating: 0, count: utterance.text.count), sampleRate: try SampleRate(hertz: 24_000)))
              continuation.finish()
            } catch {
              continuation.finish(throwing: error)
            }
          }
          continuation.onTermination = { _ in work.cancel() }
        }
      }
    }

    /// An output that remembers what it played, and can go on playing it, as a speaker does while a
    /// sentence is heard, until whoever plays it stops. Stopped with nothing playing, nothing
    /// happens, as with a real one.
    final class Played: Sendable {
      let chunks = Mutex<[Int]>([])
      let stops = Mutex(0)
      private let holding: Bool

      init(holding: Bool = false) {
        self.holding = holding
      }

      var output: AudioOutput {
        AudioOutput(
          play: { audio in
            for try await chunk in audio { self.chunks.withLock { $0.append(chunk.samples.count) } }
            // Still being heard, until its playing is cancelled.
            if self.holding { try await Task.sleep(for: .seconds(30)) }
          },
          stop: { self.stops.withLock { $0 += 1 } })
      }
    }

    @Test func itSpeaksSentenceBySentenceAndIsIdleOnceAllIsHeard() async throws {
      let (voice, played) = (FakeVoice(), Played())
      let speaker = SpeechSpeaker(model: voice, output: played.output)
      try await speaker.speak("Pasta tonight. And a red with it.")
      #expect(voice.spoken.withLock { $0 } == ["Pasta tonight.", "And a red with it."])
      #expect(played.chunks.withLock { $0 } == [14, 18])
      #expect(await speaker.state == .idle)
    }

    @Test func itSpeaksTextAsItArrives() async throws {
      let (voice, played) = (FakeVoice(), Played())
      let speaker = SpeechSpeaker(model: voice, output: played.output)
      let (text, writing) = AsyncStream.makeStream(of: String.self)
      for piece in ["Pasta ton", "ight. And a ", "red."] { writing.yield(piece) }
      writing.finish()
      try await speaker.speak(text)
      #expect(voice.spoken.withLock { $0 } == ["Pasta tonight.", "And a red."])
    }

    @Test func itSpeaksOneThingAtATime() async throws {
      let played = Played(holding: true)
      let speaker = SpeechSpeaker(model: FakeVoice(), output: played.output)
      let first = Task { try await speaker.speak("Pasta tonight.") }
      #expect(await eventually { await speaker.state == .speaking })
      await #expect(throws: SpeechSpeaker.Failure.alreadySpeaking) { try await speaker.speak("And wine.") }
      await speaker.stop()
      try await first.value
    }

    @Test func stoppedMidWayItIsIdleAndSpeaksAgain() async throws {
      let played = Played(holding: true)
      let speaker = SpeechSpeaker(model: FakeVoice(), output: played.output)
      let speaking = Task { try await speaker.speak("Pasta tonight.") }
      #expect(await eventually { await speaker.state == .speaking })

      await speaker.stop()
      #expect(await speaker.state == .idle)
      #expect(played.stops.withLock { $0 } == 1)
      // Stopped as asked: that's not a failure.
      try await speaking.value

      let again = Played()
      let next = SpeechSpeaker(model: FakeVoice(), output: again.output)
      try await next.speak("Hello.")
      #expect(again.chunks.withLock { $0 } == [6])
    }

    @Test func itGetsItsModelReadyFirst() async throws {
      let voice = FakeVoice(availability: .notPrepared)
      let speaker = SpeechSpeaker(model: voice, output: Played().output)
      try await speaker.speak("Hello.")
      #expect(voice.prepared.withLock { $0 } == 1)

      let unsupported = SpeechSpeaker(model: FakeVoice(availability: .unsupportedDevice), output: Played().output)
      await #expect(throws: SpeechSpeaker.Failure.model(.unavailable(.unsupportedDevice))) {
        try await unsupported.speak("Hello.")
      }
      #expect(await unsupported.state == .failed(.model(.unavailable(.unsupportedDevice))))
    }

    @Test func aModelThatFailsAsItSpeaksEndsTheSpeakingWithWhy() async throws {
      let failure = SpeechModelError.engineFailed("out of memory")
      let speaker = SpeechSpeaker(model: FakeVoice(.fails(failure)), output: Played().output)
      await #expect(throws: SpeechSpeaker.Failure.model(failure)) { try await speaker.speak("Hello.") }
      #expect(await speaker.state == .failed(.model(failure)))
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
