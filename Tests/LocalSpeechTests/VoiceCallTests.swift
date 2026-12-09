#if LocalSpeech
  import AnySpeechModel
  import LocalSpeech
  import Synchronization
  import Testing

  /// A call listens and speaks at once: the person speaking cuts off what it's saying, and what it
  /// says next takes the place of what it was saying.
  struct VoiceCallTests {
    typealias Hearing = SpeechListenerTests.FakeModel
    typealias Fed = SpeechListenerTests.Fed
    typealias Voice = SpeechSpeakerTests.FakeVoice
    typealias Played = SpeechSpeakerTests.Played

    private func call(
      _ fed: Fed, _ played: Played, whenHeard: VoiceCall.WhenHeard = .stopsSpeaking,
      ended: @escaping @Sendable () async -> Void = {}
    ) -> VoiceCall {
      VoiceCall(
        hearing: Hearing(), voice: Voice(), whenHeard: whenHeard,
        audio: CallAudio(source: fed.source, output: played.output, end: ended))
    }

    /// Told to go on, it does: the person is heard while it speaks, and whoever it speaks for
    /// stops it when they decide to.
    @Test func toldToGoOnItSpeaksWhileThePersonDoes() async throws {
      let (fed, played) = (Fed(), Played(holding: true))
      let call = call(fed, played, whenHeard: .keepsSpeaking)
      var heard = try await call.start().makeAsyncIterator()
      let saying = Task { try await call.say("There's a flight on Friday at nine.") }
      #expect(await eventually { await call.speaker.state == .speaking })

      try fed.say(4)
      #expect(try await heard.next() == .final(TurnID("1"), "4 samples"))
      try fed.say(2)
      #expect(try await heard.next() == .final(TurnID("2"), "2 samples"))
      #expect(await call.speaker.state == .speaking)
      #expect(played.stops.withLock { $0 } == 1, "only what it said before was stopped, as it began")

      await call.hush()
      try await saying.value
      #expect(await call.speaker.state == .idle)
      #expect(await call.listener.state == .listening)
    }

    @Test func thePersonSpeakingCutsOffWhatItsSaying() async throws {
      let (fed, played) = (Fed(), Played(holding: true))
      let call = call(fed, played)
      var heard = try await call.start().makeAsyncIterator()

      let saying = Task { try await call.say("There's a flight on Friday at nine.") }
      #expect(await eventually { await call.speaker.state == .speaking })

      try fed.say(4)
      #expect(try await heard.next() == .final(TurnID("1"), "4 samples"))
      // Cut off, which isn't a failure, and it goes on listening.
      try await saying.value
      #expect(played.stops.withLock { $0 } >= 1)
      #expect(await call.speaker.state == .idle)
      #expect(await call.listener.state == .listening)
    }

    @Test func whatItSaysNextTakesThePlaceOfWhatItWasSaying() async throws {
      let (fed, played) = (Fed(), Played(holding: true))
      let call = call(fed, played)
      let first = Task { try await call.say("There's a flight on Friday.") }
      #expect(await eventually { await call.speaker.state == .speaking })

      let second = Task { try await call.say("Or one on Saturday.") }
      // The first was cut off, which isn't a failure; the second is what's heard now.
      try await first.value
      #expect(await eventually { played.chunks.withLock { $0 } == [27, 19] })
      await call.end()
      try await second.value
    }

    @Test func endedItNeitherListensNorSpeaksAndLetsItsAudioGo() async throws {
      let (fed, played) = (Fed(), Played(holding: true))
      let ended = Mutex(0)
      let call = call(fed, played, ended: { ended.withLock { $0 += 1 } })
      let heard = try await call.start()
      let saying = Task { try await call.say("There's a flight on Friday.") }
      #expect(await eventually { await call.speaker.state == .speaking })

      await call.end()
      try await saying.value
      #expect(await call.listener.state == .idle)
      #expect(await call.speaker.state == .idle)
      #expect(ended.withLock { $0 } == 1)
      var events: [TranscriptionEvent] = []
      for try await event in heard { events.append(event) }
      #expect(events.isEmpty)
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
