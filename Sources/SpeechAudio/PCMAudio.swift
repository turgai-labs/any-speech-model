/// How many samples a second of audio has.
///
/// Only a positive rate is one, so a value of this type is always usable as a divisor.
public struct SampleRate: Hashable, Comparable, Sendable, CustomStringConvertible {
  public let hertz: Int

  /// A rate of `hertz` samples a second, which must be positive.
  public init(hertz: Int) throws(AudioFormatError) {
    guard hertz > 0 else { throw .sampleRateNotPositive(hertz) }
    self.hertz = hertz
  }

  public static let hz16k = SampleRate(uncheckedHertz: 16_000)
  public static let hz24k = SampleRate(uncheckedHertz: 24_000)
  public static let hz44_1k = SampleRate(uncheckedHertz: 44_100)
  public static let hz48k = SampleRate(uncheckedHertz: 48_000)

  private init(uncheckedHertz: Int) { hertz = uncheckedHertz }

  public static func < (lhs: SampleRate, rhs: SampleRate) -> Bool { lhs.hertz < rhs.hertz }

  public var description: String { "\(hertz) Hz" }
}

/// Why a description of audio isn't one.
public enum AudioFormatError: Error, Equatable, Sendable, CustomStringConvertible {
  case sampleRateNotPositive(Int)
  case noChannels(Int)

  public var description: String {
    switch self {
    case .sampleRateNotPositive(let hertz): "A sample rate must be positive, not \(hertz)."
    case .noChannels(let channels): "Audio must have at least one channel, not \(channels)."
    }
  }
}

/// Mono audio as 32-bit float samples, each in -1...1, at one rate.
public struct PCMAudio: Equatable, Sendable {
  public var samples: [Float]
  public var sampleRate: SampleRate

  public init(samples: [Float], sampleRate: SampleRate) {
    self.samples = samples
    self.sampleRate = sampleRate
  }

  /// How long it plays.
  public var duration: Duration {
    .nanoseconds(Int64(samples.count) * 1_000_000_000 / Int64(sampleRate.hertz))
  }

  public var isEmpty: Bool { samples.isEmpty }
}
