#if canImport(AVFAudio)
  public import AVFAudio

  /// Mono float samples at a rate, as Apple's audio APIs count it.
  public struct AppleAudio: Equatable, Sendable {
    public var samples: [Float]
    public var sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
      self.samples = samples
      self.sampleRate = sampleRate
    }

    /// The first channel of `buffer`, as floats in -1...1.
    public init(_ buffer: AVAudioPCMBuffer) {
      sampleRate = buffer.format.sampleRate
      let frames = Int(buffer.frameLength)
      if let floats = buffer.floatChannelData {
        samples = Array(UnsafeBufferPointer(start: floats[0], count: frames))
      } else if let integers = buffer.int16ChannelData {
        samples = UnsafeBufferPointer(start: integers[0], count: frames).map { Float($0) / 32_768 }
      } else if let integers = buffer.int32ChannelData {
        samples = UnsafeBufferPointer(start: integers[0], count: frames).map { Float($0) / 2_147_483_648 }
      } else {
        samples = []
      }
    }

    /// The samples as a float mono buffer.
    func buffer() throws(AppleSpeechError) -> AVAudioPCMBuffer {
      guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channels = buffer.floatChannelData
      else { throw .audioConversionFailed }
      buffer.frameLength = AVAudioFrameCount(samples.count)
      samples.withUnsafeBufferPointer { source in
        if let start = source.baseAddress { channels[0].update(from: start, count: source.count) }
      }
      return buffer
    }
  }

  /// Why Apple's speech couldn't do what was asked.
  public enum AppleSpeechError: Error, Equatable, Sendable {
    /// This device can't run Apple's speech recognition.
    case unsupportedDevice
    /// Apple's speech recognition doesn't know this language.
    case unsupportedLocale(String)
    /// The language's model isn't on the device yet: install it first.
    case assetsNotInstalled(String)
    /// Audio couldn't be turned into the format the recognizer takes.
    case audioConversionFailed
    /// The microphone gives no usable audio: no input device, or no permission.
    case microphoneUnavailable
  }

  /// Turns float mono chunks into one format, keeping the converter's state between them, so
  /// chunks of a stream join without a seam.
  final class AudioConverter {
    let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceRate: Double?

    init(target: AVAudioFormat) {
      self.target = target
    }

    func convert(_ audio: AppleAudio) throws(AppleSpeechError) -> AVAudioPCMBuffer? {
      guard !audio.samples.isEmpty else { return nil }
      let input = try audio.buffer()
      if input.format == target { return input }
      if converter == nil || sourceRate != audio.sampleRate {
        converter = AVAudioConverter(from: input.format, to: target)
        sourceRate = audio.sampleRate
      }
      let capacity = AVAudioFrameCount((Double(audio.samples.count) * target.sampleRate / audio.sampleRate).rounded(.up)) + 1_024
      guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
        throw .audioConversionFailed
      }
      let supply = Supply(input)
      var error: NSError?
      let status = converter.convert(to: output, error: &error) { _, status in
        supply.next(status)
      }
      guard status != .error, error == nil else { throw .audioConversionFailed }
      return output.frameLength > 0 ? output : nil
    }

    /// Gives the converter one buffer, then says there's no more for now, which keeps its state
    /// for the next chunk instead of ending the stream.
    private final class Supply: @unchecked Sendable {
      private var buffer: AVAudioPCMBuffer?
      init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
      func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
          status.pointee = .noDataNow
          return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
      }
    }
  }
#endif
