#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// The WAV file format: a RIFF header, a format chunk, then the samples.
public enum WAV {
  /// Why bytes aren't WAV audio this package reads.
  public enum DecodingError: Error, Equatable, Sendable {
    /// They don't start with `RIFF`…`WAVE`.
    case notWAV
    /// Its samples aren't 16-bit integers or 32-bit floats.
    case unsupportedEncoding(formatTag: UInt16, bitsPerSample: UInt16)
    /// Its format chunk says zero channels or a zero sample rate.
    case invalidFormat(AudioFormatError)
    /// The samples start before a format says what they are.
    case missingFormat
    /// It ends before its samples start.
    case truncated
  }

  /// `audio` as a 16-bit mono WAV file.
  public static func encode(_ audio: PCMAudio) -> Data {
    let samples = PCMEncoder.int16(audio.samples)
    let rate = UInt32(audio.sampleRate.hertz)
    var data = Data(capacity: 44 + samples.count)
    data.append(contentsOf: Array("RIFF".utf8))
    data.appendLittleEndian(UInt32(36 + samples.count))
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    data.appendLittleEndian(UInt32(16))
    data.appendLittleEndian(UInt16(1))  // PCM
    data.appendLittleEndian(UInt16(1))  // mono
    data.appendLittleEndian(rate)
    data.appendLittleEndian(rate * 2)  // bytes a second
    data.appendLittleEndian(UInt16(2))  // bytes a frame
    data.appendLittleEndian(UInt16(16))  // bits a sample
    data.append(contentsOf: Array("data".utf8))
    data.appendLittleEndian(UInt32(samples.count))
    data.append(samples)
    return data
  }

  /// A whole WAV file's audio, mixed down to mono.
  public static func decode(_ data: Data) throws(DecodingError) -> PCMAudio {
    var decoder = StreamDecoder()
    var samples = try decoder.decode(data)?.samples ?? []
    guard let sampleRate = decoder.sampleRate else { throw .truncated }
    samples += try decoder.finish()?.samples ?? []
    return PCMAudio(samples: samples, sampleRate: sampleRate)
  }

  /// Reads a WAV stream as it arrives: its header first, then its samples as they come.
  ///
  /// It reads the samples to the stream's end, whatever size the header gives them:
  /// a streamed file can't know its size when its header is sent.
  public struct StreamDecoder: Sendable {
    private enum State: Sendable {
      case header(pending: [UInt8], format: (layout: PCMLayout, rate: SampleRate)?)
      case samples(PCMDecoder, rate: SampleRate)
    }

    private var state = State.header(pending: [], format: nil)

    public init() {}

    /// The stream's rate, once its format chunk has been read.
    public var sampleRate: SampleRate? {
      switch state {
      case .header(_, let format): format?.rate
      case .samples(_, let rate): rate
      }
    }

    /// The audio in `bytes` and in what came before, once the header is read;
    /// `nil` while it's still being read.
    public mutating func decode(_ bytes: some Collection<UInt8>) throws(DecodingError) -> PCMAudio? {
      switch state {
      case .samples(var decoder, let rate):
        let samples = decoder.decode(bytes)
        state = .samples(decoder, rate: rate)
        return PCMAudio(samples: samples, sampleRate: rate)

      case .header(var pending, var format):
        pending.append(contentsOf: bytes)
        guard pending.count >= 12 else {
          state = .header(pending: pending, format: format)
          return nil
        }
        guard pending[0..<4].elementsEqual("RIFF".utf8), pending[8..<12].elementsEqual("WAVE".utf8) else {
          throw .notWAV
        }
        var offset = 12
        while pending.count >= offset + 8 {
          let id = pending[offset..<(offset + 4)]
          let size = Int(pending.littleEndian(UInt32.self, at: offset + 4))
          let body = offset + 8
          if id.elementsEqual("data".utf8) {
            guard let (layout, rate) = format else { throw .missingFormat }
            var decoder = PCMDecoder(layout: layout)
            let samples = decoder.decode(pending[body...])
            state = .samples(decoder, rate: rate)
            return PCMAudio(samples: samples, sampleRate: rate)
          }
          guard pending.count >= body + size else { break }
          if id.elementsEqual("fmt ".utf8) {
            format = try Self.format(pending[body..<(body + size)])
          }
          // Chunks are padded to an even size.
          offset = body + size + (size % 2)
        }
        state = .header(pending: pending, format: format)
        return nil
      }
    }

    /// What's left at the stream's end: it throws when the samples never started,
    /// and drops a last partial frame.
    public mutating func finish() throws(DecodingError) -> PCMAudio? {
      guard case .samples = state else { throw .truncated }
      return nil
    }

    private static func format(_ chunk: ArraySlice<UInt8>) throws(DecodingError) -> (layout: PCMLayout, rate: SampleRate) {
      guard chunk.count >= 16 else { throw .truncated }
      let base = chunk.startIndex
      var tag = chunk.littleEndian(UInt16.self, at: base)
      let channels = chunk.littleEndian(UInt16.self, at: base + 2)
      let hertz = chunk.littleEndian(UInt32.self, at: base + 4)
      let bits = chunk.littleEndian(UInt16.self, at: base + 14)
      // WAVE_FORMAT_EXTENSIBLE keeps its real tag at the start of its subformat.
      if tag == 0xFFFE, chunk.count >= 26 {
        tag = chunk.littleEndian(UInt16.self, at: base + 24)
      }
      let encoding: PCMLayout.Encoding
      switch (tag, bits) {
      case (1, 16): encoding = .int16
      case (3, 32): encoding = .float32
      default: throw .unsupportedEncoding(formatTag: tag, bitsPerSample: bits)
      }
      do {
        return (try PCMLayout(encoding: encoding, channels: Int(channels)), try SampleRate(hertz: Int(hertz)))
      } catch {
        throw .invalidFormat(error)
      }
    }
  }
}

extension Data {
  fileprivate mutating func appendLittleEndian<Integer: FixedWidthInteger>(_ value: Integer) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}

extension Collection where Element == UInt8, Index == Int {
  fileprivate func littleEndian<Integer: FixedWidthInteger>(_: Integer.Type, at offset: Int) -> Integer {
    var value = Integer.zero
    for byte in (0..<(Integer.bitWidth / 8)).reversed() {
      value = value << 8 | Integer(self[offset + byte])
    }
    return value
  }
}
