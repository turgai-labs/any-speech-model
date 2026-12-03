#if canImport(AVFAudio)
  import AVFAudio
  import Synchronization

  /// A voice installed on the device.
  public struct AppleVoice: Hashable, Sendable {
    public enum Quality: Int, Comparable, Sendable {
      /// The small voice that comes with the system: the robotic one.
      case `default` = 1
      /// A larger neural voice, downloaded in Settings.
      case enhanced = 2
      /// The largest neural voice, downloaded in Settings.
      case premium = 3

      public static func < (lhs: Quality, rhs: Quality) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let identifier: String
    public let name: String
    /// A BCP 47 tag, such as `en-US`.
    public let language: String
    public let quality: Quality
  }

  /// Apple's on-device speech synthesis, with AVSpeechSynthesizer.
  public enum AppleSpeechSynthesis {
    /// The voices installed on the device.
    public static func voices() -> [AppleVoice] {
      AVSpeechSynthesisVoice.speechVoices().map(AppleVoice.init)
    }

    /// The best installed voice for `language` (`en` or `en-US`), the highest quality first.
    public static func bestVoice(for language: String) -> AppleVoice? {
      let tag = language.lowercased()
      return voices()
        .filter { $0.language.lowercased() == tag || $0.language.lowercased().hasPrefix(tag + "-") }
        .max { ($0.quality, $0.language.lowercased() == tag ? 1 : 0) < ($1.quality, $1.language.lowercased() == tag ? 1 : 0) }
    }

    /// `text` spoken by the voice `voice`, or by the best voice for `language`, or the system's;
    /// `rate` times as fast as the voice's usual speed. Its audio arrives as it's made.
    public static func synthesize(_ text: String, voice: String?, language: String?, rate: Double?) -> AsyncThrowingStream<AppleAudio, any Error> {
      AsyncThrowingStream { continuation in
        let utterance = AVSpeechUtterance(string: text)
        let identifier = voice ?? language.flatMap { bestVoice(for: $0)?.identifier }
        if let identifier, let chosen = AVSpeechSynthesisVoice(identifier: identifier) {
          utterance.voice = chosen
        } else if let language {
          utterance.voice = AVSpeechSynthesisVoice(language: language)
        }
        if let rate {
          utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(rate)))
        }
        let job = SynthesisJob(continuation)
        continuation.onTermination = { _ in job.stop() }
        job.start(utterance)
      }
    }
  }

  extension AppleVoice {
    init(_ voice: AVSpeechSynthesisVoice) {
      identifier = voice.identifier
      name = voice.name
      language = voice.language
      quality =
        switch voice.quality {
        case .premium: .premium
        case .enhanced: .enhanced
        default: .default
        }
    }
  }

  /// One utterance being written to buffers: it keeps the synthesizer alive until it's done.
  ///
  /// The synthesizer calls back on a queue of its own, so its state is behind a lock.
  private final class SynthesisJob: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private enum State {
      case writing
      case finished
    }

    private let continuation: AsyncThrowingStream<AppleAudio, any Error>.Continuation
    private let state = Mutex(State.writing)

    init(_ continuation: AsyncThrowingStream<AppleAudio, any Error>.Continuation) {
      self.continuation = continuation
    }

    func start(_ utterance: AVSpeechUtterance) {
      synthesizer.delegate = self
      synthesizer.write(utterance) { [self] buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        // An empty buffer marks the end.
        switch (pcm.frameLength, state.withLock { $0 }) {
        case (0, _): finish()
        case (_, .writing): continuation.yield(AppleAudio(pcm))
        case (_, .finished): break
        }
      }
    }

    func stop() {
      switch state.withLock({ $0 }) {
      case .writing:
        synthesizer.stopSpeaking(at: .immediate)
        finish()
      case .finished:
        break
      }
    }

    /// Ends the stream, once: whichever of the empty buffer, the delegate and `stop` comes first.
    private func finish() {
      let before = state.withLock { state in
        defer { state = .finished }
        return state
      }
      switch before {
      case .writing: continuation.finish()
      case .finished: break
      }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
      finish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
      finish()
    }
  }
#endif
