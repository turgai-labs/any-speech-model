@testable import AnySpeechModel
import Testing

@Suite struct DomainTests {
  @Test func languagesAreBCP47Tags() throws {
    #expect(try Language(tag: "en-US").code == "en")
    #expect(try Language(tag: "pt_BR").tag == "pt-BR")
    for invalid in ["", "1en", "en--US", "english language"] {
      #expect(throws: ValidationError.language(invalid)) { try Language(tag: invalid) }
    }
  }

  @Test func ratesStayInWhatVoicesCanSpeak() throws {
    #expect(throws: ValidationError.speakingRate(0.1)) { try SpeakingRate(0.1) }
    #expect(throws: ValidationError.speakingRate(5)) { try SpeakingRate(5) }
    #expect(try SpeakingRate(1.5).multiplier == 1.5)
  }

  @Test func ratesArePositive() throws {
    #expect(throws: ValidationError.sampleRate(0)) { try SampleRate(hertz: 0) }
    #expect(throws: ValidationError.sampleRate(0.2)) { try SampleRate(hertz: 0.2) }
    #expect(try SampleRate(hertz: 44_099.6).hertz == 44_100)
  }

  @Test func thereMustBeSomethingToSay() {
    #expect(throws: ValidationError.blankText) { try Utterance(" \n ") }
  }

  @Test func chunksJoinOnlyAtOneRate() throws {
    let a = AudioChunk(samples: [1, 2], sampleRate: hz16k)
    let b = AudioChunk(samples: [3], sampleRate: hz16k)
    let c = AudioChunk(samples: [4], sampleRate: hz24k)
    #expect(try AudioChunk.joined([a, b]).samples == [1, 2, 3])
    #expect(throws: ValidationError.mixedSampleRates([16_000, 24_000])) { try AudioChunk.joined([a, c]) }
    #expect(throws: ValidationError.noAudio) { try AudioChunk.joined([]) }
  }

  @Test func fileTypesComeFromTheirExtension() throws {
    #expect(try AudioFileType(fileExtension: "MP3") == .mp3)
    #expect(throws: ValidationError.audioFileType("txt")) { try AudioFileType(fileExtension: "txt") }
  }

  @Test func aLiveTranscriptKeepsFinalTurns() {
    var transcript = LiveTranscript()
    transcript.apply(.partial(TurnID("1"), "Hel"))
    transcript.apply(.partial(TurnID("1"), "Hello"))
    transcript.apply(.final(TurnID("1"), "Hello."))
    transcript.apply(.partial(TurnID("1"), "ignored"))
    transcript.apply(.partial(TurnID("2"), "How"))
    #expect(transcript.text == "Hello. How")
    #expect(transcript.turns == [.final(TurnID("1"), "Hello."), .partial(TurnID("2"), "How")])
    transcript.apply(.failed(TurnID("2"), reason: "noise"))
    #expect(transcript.text == "Hello.")
  }
}

@Suite struct SentenceSplitterTests {
  func split(_ pieces: [String]) -> [String] {
    var splitter = SentenceSplitter(maximumLength: 40)
    var sentences = pieces.flatMap { splitter.append($0) }
    if let rest = splitter.finish() { sentences.append(rest) }
    return sentences
  }

  @Test func sentencesEndAtPunctuationAndASpace() {
    #expect(split(["Hello wor", "ld. How are", " you? Fine"]) == ["Hello world.", "How are you?", "Fine"])
  }

  @Test func numbersAndEndingsWithoutASpaceDontSplit() {
    #expect(split(["It costs 3.50 now. Ok"]) == ["It costs 3.50 now.", "Ok"])
    #expect(split(["Wait..."]) == ["Wait..."])
  }

  @Test func quotesStayWithTheirSentence() {
    #expect(split([#"She said "go!" Then left."#]) == [#"She said "go!""#, "Then left."])
  }

  @Test func lineBreaksEndASentence() {
    #expect(split(["- one\n- two\n"]) == ["- one", "- two"])
  }

  @Test func aLongSentenceIsCutAtASpace() {
    let sentences = split(["this sentence goes on and on and on without any end in sight"])
    #expect(sentences.count == 2)
    #expect(sentences.allSatisfy { $0.count <= 40 })
  }

  @Test func fullWidthPunctuationEndsWithoutASpace() {
    #expect(split(["你好。再见！"]) == ["你好。", "再见！"])
  }
}

@Suite struct SpeechSynthesisSessionTests {
  @Test func textIsSpokenSentenceBySentenceInOrder() async throws {
    let model = FakeSynthesisModel()
    let session = SpeechSynthesisSession(model: model, voice: "marin", rate: try SpeakingRate(1.5))
    let text = stream(["Slow start here. Qu", "ick. End"])
    var lengths: [Float] = []
    for try await chunk in session.speak(text) { lengths += chunk.samples }
    // The slow first sentence still comes first.
    #expect(lengths == [16, 6, 3])
    #expect(model.spoken.all.map(\.text) == ["Slow start here.", "Quick.", "End"])
    #expect(model.spoken.all.allSatisfy { $0.voice == "marin" && $0.rate?.multiplier == 1.5 })
  }

  @Test func eachSentenceComesWithItsAudio() async throws {
    var spoken: [String] = []
    for try await piece in SpeechSynthesisSession(model: FakeSynthesisModel()).speakSentences("Slow first one. Then two.") {
      spoken.append("\(piece.sentence)=\(Int(piece.audio.samples[0]))")
    }
    #expect(spoken == ["Slow first one.=15", "Then two.=9"])
  }

  @Test func synthesizeJoinsTheChunks() async throws {
    let chunk = try await SpeechSynthesisSession(model: FakeSynthesisModel()).synthesize("One. Two.")
    #expect(chunk.samples == [4, 4])
  }
}
