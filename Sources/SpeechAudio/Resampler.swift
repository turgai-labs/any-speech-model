/// Changes audio's rate as it arrives, by linear interpolation.
///
/// Chunks resampled one after another join without a seam: it keeps the last sample and where
/// it is between samples. That is enough for speech going to a recognizer; it doesn't filter
/// what a lower rate can't hold, so it isn't meant for music.
public struct Resampler: Sendable {
  public let source: SampleRate
  public let target: SampleRate
  private let step: Double
  /// The last sample of the previous chunk, which the next interpolates from.
  private var previous: Float?
  /// Where the next output sample falls, in input samples from `previous`
  /// (or from the chunk's first sample when there's none).
  private var position: Double = 0

  public init(from source: SampleRate, to target: SampleRate) {
    self.source = source
    self.target = target
    step = Double(source.hertz) / Double(target.hertz)
  }

  /// `samples` at the target rate, continuing from the chunks before.
  public mutating func resample(_ samples: [Float]) -> [Float] {
    guard source != target else { return samples }
    let input = (previous.map { [$0] } ?? []) + samples
    guard input.count >= 2 else {
      previous = input.last
      return []
    }
    var output: [Float] = []
    output.reserveCapacity(Int(Double(samples.count) / step) + 1)
    while position <= Double(input.count - 1) {
      let index = Int(position)
      let fraction = Float(position - Double(index))
      let next = index + 1 < input.count ? input[index + 1] : input[index]
      output.append(input[index] + (next - input[index]) * fraction)
      position += step
    }
    previous = input.last
    position -= Double(input.count - 1)
    return output
  }

  /// All of `audio` at `rate`.
  public static func resample(_ audio: PCMAudio, to rate: SampleRate) -> PCMAudio {
    var resampler = Resampler(from: audio.sampleRate, to: rate)
    return PCMAudio(samples: resampler.resample(audio.samples), sampleRate: rate)
  }
}
