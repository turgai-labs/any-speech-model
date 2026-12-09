#if LocalSpeech
  import AnySpeechModel

  /// A call's audio: where what's said is heard, and where what's spoken is played, as a pair that
  /// belong together. On a device, what's played is taken out of what's heard, so the call doesn't
  /// hear itself.
  public struct CallAudio: Sendable {
    public let source: AudioSource
    public let output: AudioOutput
    /// Lets the audio go, once the call is over.
    public let end: @Sendable () async -> Void

    public init(source: AudioSource, output: AudioOutput, end: @escaping @Sendable () async -> Void = {}) {
      self.source = source
      self.output = output
      self.end = end
    }
  }

  #if canImport(AVFAudio) && !os(watchOS)
    extension CallAudio {
      /// The device's microphone and speaker, with what the speaker plays taken out of what the
      /// microphone hears.
      public static func device() -> CallAudio {
        let device = CallDevice()
        return CallAudio(
          source: AudioSource(requestAccess: { await Microphone.requestAccess() }, capture: { try await device.capture() }),
          output: AudioOutput(play: { try await device.play($0) }, stop: { await device.stop() }),
          end: { await device.end() })
      }
    }
  #endif
#endif
