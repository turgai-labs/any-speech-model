#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// How many samples a second of audio has. Only a positive rate is one.
public struct SampleRate: Hashable, Comparable, Sendable, CustomStringConvertible {
  public let hertz: Int

  /// A rate of `hertz` samples a second, which must be positive.
  public init(hertz: Int) throws(ValidationError) {
    guard hertz > 0 else { throw .sampleRate(Double(hertz)) }
    self.hertz = hertz
  }

  /// A rate of `hertz` rounded, which must be positive.
  public init(hertz: Double) throws(ValidationError) {
    guard hertz.isFinite, hertz.rounded() >= 1 else { throw .sampleRate(hertz) }
    self.hertz = Int(hertz.rounded())
  }

  /// A rate another domain has already checked.
  init(checked hertz: Int) {
    self.hertz = hertz
  }

  public static func < (lhs: SampleRate, rhs: SampleRate) -> Bool { lhs.hertz < rhs.hertz }

  public var description: String { "\(hertz) Hz" }
}

/// A stretch of mono audio: float samples in -1...1, at one rate.
///
/// Every model speaks in these and hears them, whatever it sends or receives on the wire.
public struct AudioChunk: Equatable, Sendable {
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

  /// Chunks one after another, as one chunk: there must be at least one, all at one rate.
  public static func joined(_ chunks: [AudioChunk]) throws(ValidationError) -> AudioChunk {
    guard let rate = chunks.first?.sampleRate else { throw .noAudio }
    let rates = Set(chunks.map(\.sampleRate))
    guard rates.count == 1 else { throw .mixedSampleRates(rates.map(\.hertz).sorted()) }
    return AudioChunk(samples: chunks.flatMap(\.samples), sampleRate: rate)
  }
}

/// Audio to transcribe.
public enum AudioInput: Equatable, Sendable {
  /// Samples in memory.
  case audio(AudioChunk)
  /// An audio file on disk, its format told by its extension.
  case file(URL)
  /// An audio file's bytes, in memory.
  case encoded(Data, AudioFileType)
}

/// An audio file's format.
public enum AudioFileType: String, CaseIterable, Sendable {
  case wav, mp3, m4a, flac, ogg, webm, mp4, caf, aiff

  /// The type a file's extension names, such as `mp3` for `talk.MP3`.
  public init(fileExtension: String) throws(ValidationError) {
    guard let type = AudioFileType(rawValue: fileExtension.lowercased()) else { throw .audioFileType(fileExtension) }
    self = type
  }

  public var mimeType: String {
    switch self {
    case .wav: "audio/wav"
    case .mp3: "audio/mpeg"
    case .m4a: "audio/mp4"
    case .flac: "audio/flac"
    case .ogg: "audio/ogg"
    case .webm: "audio/webm"
    case .mp4: "audio/mp4"
    case .caf: "audio/x-caf"
    case .aiff: "audio/aiff"
    }
  }
}
