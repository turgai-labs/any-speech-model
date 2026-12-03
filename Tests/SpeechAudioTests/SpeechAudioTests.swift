import Foundation
import SpeechAudio
import Testing

@Suite struct PCMTests {
  @Test func int16SamplesSplitAcrossChunksDecodeOnceWhole() {
    let bytes = PCMEncoder.int16([0, 0.5, -0.5, 1, -1])
    var decoder = PCMDecoder(layout: .int16Mono)
    var samples: [Float] = []
    for byte in bytes { samples += decoder.decode([byte]) }
    #expect(decoder.remainder == 0)
    #expect(samples.count == 5)
    #expect(zip(samples, [0, 0.5, -0.5, 1, -1] as [Float]).allSatisfy { abs($0 - $1) < 0.001 })
  }

  @Test func samplesOutsideTheRangeAreClamped() {
    let samples = PCMDecoder.decode(PCMEncoder.int16([2, -2, .nan]), layout: .int16Mono)
    #expect(abs(samples[0] - 1) < 0.001)
    #expect(abs(samples[1] + 1) < 0.001)
    #expect(samples[2] == 0)
  }

  @Test func channelsAreMixedDown() throws {
    let layout = try PCMLayout(encoding: .float32, channels: 2)
    var data = Data()
    for value: Float in [0.2, 0.4, -1, 1] {
      withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
    }
    let samples = PCMDecoder.decode(data, layout: layout)
    #expect(samples.count == 2)
    #expect(abs(samples[0] - 0.3) < 0.0001)
    #expect(samples[1] == 0)
  }

  @Test func aRateMustBePositive() throws {
    #expect(throws: AudioFormatError.sampleRateNotPositive(0)) { try SampleRate(hertz: 0) }
    #expect(throws: AudioFormatError.sampleRateNotPositive(-1)) { try SampleRate(hertz: -1) }
    #expect(try SampleRate(hertz: 8_000).hertz == 8_000)
    #expect(throws: AudioFormatError.noChannels(0)) { try PCMLayout(encoding: .int16, channels: 0) }
  }
}

@Suite struct WAVTests {
  let audio = PCMAudio(samples: (0..<480).map { Float(sin(Double($0) / 10)) * 0.8 }, sampleRate: .hz24k)

  @Test func encodedAudioDecodesBack() throws {
    let decoded = try WAV.decode(WAV.encode(audio))
    #expect(decoded.sampleRate == .hz24k)
    #expect(decoded.samples.count == audio.samples.count)
    #expect(zip(decoded.samples, audio.samples).allSatisfy { abs($0 - $1) < 0.001 })
  }

  @Test func aStreamReadByteByByteGivesTheSameAudio() throws {
    var decoder = WAV.StreamDecoder()
    var samples: [Float] = []
    for byte in WAV.encode(audio) {
      samples += try decoder.decode([byte])?.samples ?? []
    }
    #expect(decoder.sampleRate == .hz24k)
    #expect(samples.count == audio.samples.count)
  }

  @Test func aStreamedHeaderWithAnUnknownSizeReadsToTheEnd() throws {
    var file = WAV.encode(audio)
    // Streaming servers can't know the size up front, and send 0xFFFFFFFF.
    file.replaceSubrange(40..<44, with: [0xFF, 0xFF, 0xFF, 0xFF])
    #expect(try WAV.decode(file).samples.count == audio.samples.count)
  }

  @Test func otherBytesAreNotWAV() {
    #expect(throws: WAV.DecodingError.notWAV) { try WAV.decode(Data("not a wave file at all".utf8)) }
  }

  @Test func aFormatWithoutChannelsIsInvalid() {
    var file = WAV.encode(audio)
    file.replaceSubrange(22..<24, with: [0, 0])
    #expect(throws: WAV.DecodingError.invalidFormat(.noChannels(0))) { try WAV.decode(file) }
  }

  @Test func aHeaderWithoutSamplesIsTruncated() {
    #expect(throws: WAV.DecodingError.truncated) { try WAV.decode(WAV.encode(audio).prefix(30)) }
  }
}

@Suite struct ResamplerTests {
  let tone = (0..<4_800).map { Float(sin(Double($0) * 2 * .pi * 440 / 48_000)) }

  @Test func halvingTheRateHalvesTheSamples() {
    let resampled = Resampler.resample(PCMAudio(samples: tone, sampleRate: .hz48k), to: .hz24k)
    #expect(resampled.sampleRate == .hz24k)
    #expect(abs(resampled.samples.count - 2_400) <= 1)
  }

  @Test func chunksResampleAsTheWholeDoes() {
    var whole = Resampler(from: .hz48k, to: .hz16k)
    let once = whole.resample(tone)
    var chunked = Resampler(from: .hz48k, to: .hz16k)
    var pieces: [Float] = []
    for start in stride(from: 0, to: tone.count, by: 333) {
      pieces += chunked.resample(Array(tone[start..<min(start + 333, tone.count)]))
    }
    #expect(pieces.count == once.count)
    #expect(zip(pieces, once).allSatisfy { abs($0 - $1) < 0.0001 })
  }

  @Test func theSameRateLeavesSamplesAlone() {
    var resampler = Resampler(from: .hz24k, to: .hz24k)
    #expect(resampler.resample([0.1, 0.2]) == [0.1, 0.2])
  }
}
