#if canImport(AVFAudio) && !os(watchOS)
  import AppleSpeech

  /// The device's microphone, as audio chunks.
  public enum Microphone {
    /// Asks for permission to record, once; afterwards it answers what the person chose.
    public static func requestAccess() async -> Bool {
      await AppleSpeech.Microphone.requestAccess()
    }

    /// What the microphone hears from now until the stream is dropped, at its own rate.
    public static func capture() throws -> AsyncStream<AudioChunk> {
      let capture: (audio: AsyncStream<[Float]>, sampleRate: Double)
      let rate: SampleRate
      do {
        capture = try AppleSpeech.Microphone.capture()
        rate = try SampleRate(hertz: capture.sampleRate)
      } catch {
        throw SpeechModelError.mapping(error)
      }
      return AsyncStream { continuation in
        let work = Task {
          for await samples in capture.audio { continuation.yield(AudioChunk(samples: samples, sampleRate: rate)) }
          continuation.finish()
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }
  }

  /// Plays audio chunks on the device's speaker as they arrive.
  public struct AudioPlayer: Sendable {
    private let player = SpeakerPlayer()

    public init() {}

    /// Plays every chunk, and returns once the last has been heard.
    public func play(_ chunks: AsyncThrowingStream<AudioChunk, any Error>) async throws {
      let audio = AsyncThrowingStream<AppleAudio, any Error> { continuation in
        let work = Task {
          do {
            for try await chunk in chunks { continuation.yield(AppleAudio(chunk)) }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
      do {
        try await player.play(audio)
      } catch {
        throw SpeechModelError.mapping(error)
      }
    }

    /// Stops playing, dropping what's scheduled.
    public func stop() async {
      await player.stop()
    }
  }

  /// The device's microphone and speaker together, as a call uses them: what it plays is taken out
  /// of what it hears, so whoever listens through it doesn't hear what's spoken through it.
  public struct CallDevice: Sendable {
    private let engine = CallEngine()

    public init() {}

    /// What the microphone hears, without what's played, from now until the stream is dropped or
    /// the call's audio ends, at its own rate.
    public func capture() async throws -> AsyncStream<AudioChunk> {
      let capture: (audio: AsyncStream<[Float]>, sampleRate: Double)
      let rate: SampleRate
      do {
        capture = try await engine.capture()
        rate = try SampleRate(hertz: capture.sampleRate)
      } catch {
        throw SpeechModelError.mapping(error)
      }
      return AsyncStream { continuation in
        let work = Task {
          for await samples in capture.audio { continuation.yield(AudioChunk(samples: samples, sampleRate: rate)) }
          continuation.finish()
        }
        continuation.onTermination = { _ in work.cancel() }
      }
    }

    /// Plays every chunk, and returns once the last has been heard.
    public func play(_ chunks: AsyncThrowingStream<AudioChunk, any Error>) async throws {
      let audio = AsyncThrowingStream<AppleAudio, any Error> { continuation in
        let work = Task {
          do {
            for try await chunk in chunks { continuation.yield(AppleAudio(chunk)) }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
        continuation.onTermination = { _ in work.cancel() }
      }
      do {
        try await engine.play(audio)
      } catch {
        throw SpeechModelError.mapping(error)
      }
    }

    /// Stops playing, dropping what's scheduled. It goes on hearing.
    public func stop() async {
      await engine.stop()
    }

    /// Ends the call's audio: nothing more is heard or played.
    public func end() async {
      await engine.end()
    }
  }
#endif
