#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// How raw PCM bytes hold their samples: interleaved frames, little-endian.
public struct PCMLayout: Hashable, Sendable {
  public enum Encoding: Hashable, Sendable {
    /// Signed 16-bit integers.
    case int16
    /// 32-bit floats.
    case float32

    var bytesPerSample: Int {
      switch self {
      case .int16: 2
      case .float32: 4
      }
    }
  }

  public let encoding: Encoding
  public let channels: Int

  /// A layout of `channels` interleaved channels, which must be at least one.
  public init(encoding: Encoding, channels: Int) throws(AudioFormatError) {
    guard channels > 0 else { throw .noChannels(channels) }
    self.init(encoding: encoding, uncheckedChannels: channels)
  }

  private init(encoding: Encoding, uncheckedChannels channels: Int) {
    self.encoding = encoding
    self.channels = channels
  }

  /// Signed 16-bit little-endian mono: what most speech APIs send and take.
  public static let int16Mono = PCMLayout(encoding: .int16, uncheckedChannels: 1)

  public var bytesPerFrame: Int { encoding.bytesPerSample * channels }
}

/// Turns raw PCM bytes into mono samples, as they arrive.
///
/// The bytes can arrive cut anywhere: a frame split between two chunks is decoded once its rest
/// arrives. Channels are mixed down to one by averaging.
public struct PCMDecoder: Sendable {
  public let layout: PCMLayout
  private var carry: [UInt8] = []

  public init(layout: PCMLayout) {
    self.layout = layout
  }

  /// The samples of every whole frame so far, keeping a partial frame for the next bytes.
  public mutating func decode(_ bytes: some Collection<UInt8>) -> [Float] {
    carry.append(contentsOf: bytes)
    let frames = carry.count / layout.bytesPerFrame
    guard frames > 0 else { return [] }
    let used = frames * layout.bytesPerFrame
    let samples = Self.samples(of: carry[0..<used], layout: layout, frames: frames)
    carry.removeFirst(used)
    return samples
  }

  /// Bytes left over that don't make a frame: a stream that ends with some was cut short.
  public var remainder: Int { carry.count }

  /// Decodes bytes that hold whole frames.
  public static func decode(_ data: Data, layout: PCMLayout) -> [Float] {
    var decoder = PCMDecoder(layout: layout)
    return decoder.decode(data)
  }

  private static func samples(of bytes: ArraySlice<UInt8>, layout: PCMLayout, frames: Int) -> [Float] {
    let channels = layout.channels
    var samples = [Float](repeating: 0, count: frames)
    bytes.withUnsafeBytes { raw in
      for frame in 0..<frames {
        var sum: Float = 0
        for channel in 0..<channels {
          let offset = (frame * channels + channel) * layout.encoding.bytesPerSample
          switch layout.encoding {
          case .int16:
            let value = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))
            sum += Float(value) / 32_768
          case .float32:
            let bits = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            sum += Float(bitPattern: bits)
          }
        }
        samples[frame] = sum / Float(channels)
      }
    }
    return samples
  }
}

/// Turns samples into signed 16-bit little-endian mono bytes.
public enum PCMEncoder {
  /// Each sample clamped to -1...1, then scaled to 16 bits.
  public static func int16(_ samples: [Float]) -> Data {
    var data = Data(capacity: samples.count * 2)
    for sample in samples {
      let clamped = max(-1, min(1, sample.isNaN ? 0 : sample))
      let value = Int16((clamped * 32_767).rounded())
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
  }
}
