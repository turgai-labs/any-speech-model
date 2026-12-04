/// A piece of speech, with the sentence it speaks.
public struct SpokenSentence: Equatable, Sendable {
  public let sentence: String
  public let audio: AudioChunk
}

/// Speaks text with a model, as `LanguageModelSession` responds with one.
///
/// Its settings apply to everything it says. Text is spoken sentence by sentence: the first
/// sentence is heard while the rest is still arriving, as an agent writes it, and each next
/// sentence is made while the one before plays.
public struct SpeechSynthesisSession: Sendable {
  public let model: any SpeechSynthesisModel
  public var voice: Voice.ID?
  public var language: Language?
  public var rate: SpeakingRate?
  public var instructions: String?

  public init(
    model: any SpeechSynthesisModel,
    voice: Voice.ID? = nil,
    language: Language? = nil,
    rate: SpeakingRate? = nil,
    instructions: String? = nil
  ) {
    self.model = model
    self.voice = voice
    self.language = language
    self.rate = rate
    self.instructions = instructions
  }

  /// `text` spoken, as audio that arrives as it's made.
  public func speak(_ text: String) -> AsyncThrowingStream<AudioChunk, any Error> {
    speak(AsyncThrowingStream { continuation in
      continuation.yield(text)
      continuation.finish()
    })
  }

  /// Text spoken as it arrives, each sentence once it ends.
  public func speak<Text: AsyncSequence & Sendable>(_ text: Text) -> AsyncThrowingStream<AudioChunk, any Error> where Text.Element == String {
    let sentences = speakSentences(text)
    return AsyncThrowingStream { continuation in
      let work = Task {
        do {
          for try await spoken in sentences { continuation.yield(spoken.audio) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  /// `text` spoken, each piece of audio with the sentence it speaks: for showing what's being said
  /// while it's heard.
  public func speakSentences(_ text: String) -> AsyncThrowingStream<SpokenSentence, any Error> {
    speakSentences(AsyncThrowingStream { continuation in
      continuation.yield(text)
      continuation.finish()
    })
  }

  /// Text spoken as it arrives, each piece of audio with the sentence it speaks.
  public func speakSentences<Text: AsyncSequence & Sendable>(_ text: Text) -> AsyncThrowingStream<SpokenSentence, any Error> where Text.Element == String {
    let model = model
    let (voice, language, rate, instructions) = (voice, language, rate, instructions)
    let utterance: @Sendable (String) throws(ValidationError) -> Utterance = { sentence throws(ValidationError) in
      try Utterance(sentence, voice: voice, language: language, rate: rate, instructions: instructions)
    }
    return AsyncThrowingStream { continuation in
      let work = Task {
        do {
          try await Self.pipeline(text, model: model, utterance: utterance) { continuation.yield($0) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  /// `text` spoken, as one chunk once all of it is made.
  public func synthesize(_ text: String) async throws -> AudioChunk {
    var chunks: [AudioChunk] = []
    for try await chunk in speak(text) { chunks.append(chunk) }
    do {
      return try AudioChunk.joined(chunks)
    } catch {
      throw SpeechModelError.invalid(error)
    }
  }

  /// What the text gives next: a piece of it, or its end.
  private enum Step {
    case piece(String)
    case end
  }

  /// Splits the text into sentences and plays them in order, starting each sentence's synthesis
  /// while the one before is still being read: at most one ahead.
  private static func pipeline<Text: AsyncSequence & Sendable>(
    _ text: Text,
    model: any SpeechSynthesisModel,
    utterance: @escaping @Sendable (String) throws(ValidationError) -> Utterance,
    yield: @escaping @Sendable (SpokenSentence) -> Void
  ) async throws where Text.Element == String {
    let (started, startedFeed) = AsyncThrowingStream<(sentence: String, audio: AsyncThrowingStream<AudioChunk, any Error>), any Error>.makeStream()
    // One slot for the sentence playing and one for the sentence after it.
    let (slots, slotFeed) = AsyncStream<Void>.makeStream()
    slotFeed.yield()
    slotFeed.yield()
    try await withThrowingTaskGroup { group in
      group.addTask {
        var splitter = SentenceSplitter()
        var free = slots.makeAsyncIterator()
        var pieces = text.makeAsyncIterator()
        do {
          reading: while true {
            let step: Step = try await pieces.next().map(Step.piece) ?? .end
            let sentences: [String] =
              switch step {
              case .piece(let piece): splitter.append(piece)
              case .end: splitter.finish().map { [$0] } ?? []
              }
            for sentence in sentences {
              _ = await free.next()
              try Task.checkCancellation()
              startedFeed.yield((sentence, model.synthesize(try utterance(sentence))))
            }
            switch step {
            case .piece: continue reading
            case .end: break reading
            }
          }
          startedFeed.finish()
        } catch let error as ValidationError {
          startedFeed.finish(throwing: SpeechModelError.invalid(error))
        } catch {
          startedFeed.finish(throwing: error)
        }
      }
      for try await started in started {
        for try await chunk in started.audio { yield(SpokenSentence(sentence: started.sentence, audio: chunk)) }
        slotFeed.yield()
      }
      try await group.waitForAll()
    }
  }
}
