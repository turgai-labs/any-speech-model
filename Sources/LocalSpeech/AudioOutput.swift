#if LocalSpeech
  public import AnySpeechModel

  /// Where a speaker's audio goes: played as it arrives, and stopped at once.
  public struct AudioOutput: Sendable {
    /// Plays every chunk, and returns once the last has been heard.
    public var play: @Sendable (AsyncThrowingStream<AudioChunk, any Error>) async throws -> Void
    /// Stops playing, dropping what hasn't been heard yet.
    public var stop: @Sendable () async -> Void

    public init(
      play: @escaping @Sendable (AsyncThrowingStream<AudioChunk, any Error>) async throws -> Void,
      stop: @escaping @Sendable () async -> Void
    ) {
      self.play = play
      self.stop = stop
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension AudioOutput {
      /// The device's speaker.
      public static var speaker: AudioOutput {
        let player = AudioPlayer()
        return AudioOutput(play: { try await player.play($0) }, stop: { await player.stop() })
      }
    }
  #endif
#endif
