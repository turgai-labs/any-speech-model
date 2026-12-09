#if LocalSpeech
  public import AnySpeechModel

  /// Where a listener's audio comes from: whether it may be heard at all, and the audio itself.
  public struct AudioSource: Sendable {
    /// Asks whether the audio may be heard: once, for a microphone, and afterwards what was chosen.
    public var requestAccess: @Sendable () async -> Bool
    /// The audio from now until the stream is dropped.
    public var capture: @Sendable () async throws -> AsyncStream<AudioChunk>

    public init(
      requestAccess: @escaping @Sendable () async -> Bool,
      capture: @escaping @Sendable () async throws -> AsyncStream<AudioChunk>
    ) {
      self.requestAccess = requestAccess
      self.capture = capture
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension AudioSource {
      /// The device's microphone.
      public static let microphone = AudioSource(
        requestAccess: { await Microphone.requestAccess() },
        capture: { try Microphone.capture() }
      )
    }
  #endif
#endif
