#if canImport(AVFAudio) && !os(watchOS)
  import AVFAudio

  /// The device's microphone.
  public enum Microphone {
    /// Asks for permission to record, once; afterwards it answers what the person chose.
    public static func requestAccess() async -> Bool {
      await AVAudioApplication.requestRecordPermission()
    }

    /// What the microphone hears, from now until the stream is dropped, in chunks of about
    /// `bufferSize` frames, at the rate it gives with them.
    public static func capture(bufferSize: Int = 4_096) throws -> (audio: AsyncStream<[Float]>, sampleRate: Double) {
      #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
      #endif
      let engine = Engine()
      let input = engine.engine.inputNode
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { throw AppleSpeechError.microphoneUnavailable }
      let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(64))
      input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(bufferSize), format: format) { buffer, _ in
        continuation.yield(AppleAudio(buffer).samples)
      }
      continuation.onTermination = { _ in
        engine.engine.inputNode.removeTap(onBus: 0)
        engine.engine.stop()
      }
      try engine.engine.start()
      return (stream, format.sampleRate)
    }

    /// An audio engine, which AVFAudio lets any thread stop.
    private final class Engine: @unchecked Sendable {
      let engine = AVAudioEngine()
    }
  }

  /// Plays audio as it arrives, on the device's speaker.
  public actor SpeakerPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?

    public init() {
      engine.attach(node)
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

    /// Stops playing, dropping what's scheduled.
    public func stop() {
      node.stop()
    }

    private func prepare(for format: AVAudioFormat) throws {
      if self.format != format {
        node.stop()
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.format = format
      }
      if !engine.isRunning { try engine.start() }
    }
  }
#endif
