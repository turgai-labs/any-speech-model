/// What was said in some audio.
public struct Transcript: Equatable, Sendable {
  /// A stretch of the text, with where it is in the audio when the model says.
  public struct Segment: Equatable, Sendable {
    public var text: String
    public var start: Duration
    public var end: Duration

    public init(text: String, start: Duration, end: Duration) {
      self.text = text
      self.start = start
      self.end = end
    }
  }

  public var text: String
  /// The language it was in, when the model says.
  public var language: Language?
  /// Its segments, or none when the model gives only the text.
  public var segments: [Segment]

  public init(text: String, language: Language? = nil, segments: [Segment] = []) {
    self.text = text
    self.language = language
    self.segments = segments
  }
}

/// How to transcribe.
public struct TranscriptionOptions: Equatable, Sendable {
  /// The language spoken, or `nil` for the model to tell or to use its own.
  public var language: Language?
  /// Text that comes before, or words that will come up, for a model that takes a hint.
  public var prompt: String?

  public init(language: Language? = nil, prompt: String? = nil) {
    self.language = language
    self.prompt = prompt
  }
}

/// A turn of speech in live audio: what a model hears between pauses.
public struct TurnID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: String
  public init(_ rawValue: String) { self.rawValue = rawValue }
  public var description: String { rawValue }
}

/// What a live transcription says as it hears.
public enum TranscriptionEvent: Equatable, Sendable {
  /// A turn's text so far. It replaces the turn's text before, and may change. Empty while someone
  /// is heard speaking and none of their words are transcribed yet, as from a model that says when
  /// speech starts: whoever's speaking can be stopped for at once.
  case partial(TurnID, String)
  /// A turn's text, which won't change.
  case final(TurnID, String)
  /// A turn that couldn't be transcribed.
  case failed(TurnID, reason: String)
}

/// The text of a live transcription so far, built from its events.
public struct LiveTranscript: Equatable, Sendable {
  /// A turn heard: its text so far, or its text for good.
  public enum Turn: Equatable, Sendable {
    case partial(TurnID, String)
    case final(TurnID, String)

    public var id: TurnID {
      switch self {
      case .partial(let id, _), .final(let id, _): id
      }
    }

    public var text: String {
      switch self {
      case .partial(_, let text), .final(_, let text): text
      }
    }
  }

  /// The turns in the order they were first heard.
  public private(set) var turns: [Turn] = []

  public init() {}

  /// The transcript with `event` applied.
  public mutating func apply(_ event: TranscriptionEvent) {
    switch event {
    case .partial(let id, let text): update(.partial(id, text))
    case .final(let id, let text): update(.final(id, text))
    case .failed(let id, _): turns.removeAll { $0.id == id }
    }
  }

  /// Every turn's text, final or not, one after another.
  public var text: String {
    turns.map(\.text).map { $0.trimmingWhitespace() }.filter { !$0.isEmpty }.joined(separator: " ")
  }

  /// The turn as it is now, unless it's already final.
  private mutating func update(_ turn: Turn) {
    switch turns.firstIndex(where: { $0.id == turn.id }).map({ ($0, turns[$0]) }) {
    case .none: turns.append(turn)
    case .some((let index, .partial)): turns[index] = turn
    case .some((_, .final)): break
    }
  }
}

extension String {
  func trimmingWhitespace() -> String {
    String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
  }
}
