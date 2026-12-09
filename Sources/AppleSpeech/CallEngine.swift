#if canImport(AVFAudio) && !os(watchOS)
  import AVFAudio

  /// The device's microphone and speaker on one audio engine, as a call uses them: with the
  /// system's voice processing on, what it plays is taken out of what it hears, so whoever listens
  /// through it doesn't hear what's spoken through it.
  public actor CallEngine {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var processing = false
    private var tapped = false

    public init() {
      engine.attach(node)
    }

    /// What the microphone hears, without what the engine plays, from now until the stream is
    /// dropped or the engine ends, in chunks of about `bufferSize` frames, at the rate it gives
    /// with them. One capture at a time: a new one takes the place of the last.
    public func capture(bufferSize: Int = 4_096) throws -> (audio: AsyncStream<[Float]>, sampleRate: Double) {
      try process()
      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { throw AppleSpeechError.microphoneUnavailable }
      if tapped { input.removeTap(onBus: 0) }
      let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(64))
      input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(bufferSize), format: format) { buffer, _ in
        continuation.yield(AppleAudio(buffer).samples)
      }
      tapped = true
      continuation.onTermination = { [weak self] _ in Task { await self?.untap() } }
      if !engine.isRunning { try engine.start() }
      return (stream, format.sampleRate)
    }

    /// Plays every chunk, scheduling each as it arrives, and returns once the last has been heard.
    public func play(_ chunks: some AsyncSequence<AppleAudio, any Error>) async throws {
      var last = Task<Void, Never> {}
      for try await chunk in chunks where !chunk.samples.isEmpty {
        let buffer = try chunk.buffer()
        try prepare(for: buffer.format)
        let played = AsyncStream<Void>.makeStream()
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
          played.continuation.finish()
        }
        if !node.isPlaying { node.play() }
        last = Task { for await _ in played.stream {} }
      }
      await last.value
    }

    /// Stops playing, dropping what's scheduled. It goes on hearing.
    public func stop() {
      node.stop()
    }

    /// Ends the call's audio: nothing more is heard or played.
    public func end() {
      untap()
      node.stop()
      engine.stop()
    }

    private func untap() {
      guard tapped else { return }
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }

    /// Turns the system's voice processing on, once, before the engine first starts: it takes what
    /// the engine plays out of what its microphone hears.
    private func process() throws {
      guard !processing else { return }
      #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
      #endif
      engine.stop()
      try engine.inputNode.setVoiceProcessingEnabled(true)
      // Other apps' sound isn't turned down more than it must be while the call runs.
      engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(
        enableAdvancedDucking: false, duckingLevel: .min)
      processing = true
    }

    private func prepare(for format: AVAudioFormat) throws {
      try process()
      if self.format != format {
        node.stop()
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.format = format
      }
      if !engine.isRunning { try engine.start() }
    }
  }
#endif
