/// A language, as a BCP 47 tag: `en`, `en-US`, `pt-BR`.
public struct Language: Hashable, Sendable, CustomStringConvertible {
  public let tag: String

  /// The language `tag` names: letters and digits in subtags of up to eight, separated by `-` or
  /// `_`, the first of letters.
  public init(tag: String) throws(ValidationError) {
    let subtags = tag.split(separator: "-", omittingEmptySubsequences: false).flatMap { $0.split(separator: "_", omittingEmptySubsequences: false) }
    guard let first = subtags.first, !first.isEmpty, first.allSatisfy(\.isASCIILetter),
      subtags.allSatisfy({ (1...8).contains($0.count) && $0.allSatisfy { $0.isASCIILetter || $0.isASCIIDigit } })
    else { throw .language(tag) }
    self.tag = subtags.joined(separator: "-")
  }

  /// Its first subtag, lowercased: the ISO 639 code, such as `en` for `en-US`.
  public var code: String { String(tag.prefix { $0 != "-" }).lowercased() }

  public var description: String { tag }
}

/// How fast speech is, against a voice's usual speed: 1 is usual, 2 twice as fast.
public struct SpeakingRate: Hashable, Comparable, Sendable {
  public let multiplier: Double

  /// The rates most voices can speak at.
  public static let range: ClosedRange<Double> = 0.25...4

  /// A rate of `multiplier`, which must be in ``range``.
  public init(_ multiplier: Double) throws(ValidationError) {
    guard Self.range.contains(multiplier) else { throw .speakingRate(multiplier) }
    self.multiplier = multiplier
  }

  private init(checked multiplier: Double) {
    self.multiplier = multiplier
  }

  public static let usual = SpeakingRate(checked: 1)

  public static func < (lhs: SpeakingRate, rhs: SpeakingRate) -> Bool { lhs.multiplier < rhs.multiplier }
}

/// A voice a model can speak with.
public struct Voice: Hashable, Sendable, Identifiable {
  /// What a model knows a voice by, such as `marin` or `com.apple.voice.premium.en-US.Zoe`.
  public struct ID: RawRepresentable, Hashable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
  }

  /// How natural a device's voice sounds. A cloud model's voices have none.
  public enum Quality: Int, Comparable, Sendable {
    /// Small and robotic.
    case `default` = 1
    case enhanced = 2
    case premium = 3

    public static func < (lhs: Quality, rhs: Quality) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  public let id: ID
  public let name: String
  /// The language it speaks, when it speaks one.
  public let language: Language?
  public let quality: Quality?

  public init(id: ID, name: String, language: Language? = nil, quality: Quality? = nil) {
    self.id = id
    self.name = name
    self.language = language
    self.quality = quality
  }
}

/// What to say, and how.
///
/// A model uses what it can of it: a device's voices don't take instructions, and OpenAI's
/// voices pick their language from the text.
public struct Utterance: Equatable, Sendable {
  /// What to say: never blank.
  public let text: String
  public var voice: Voice.ID?
  public var language: Language?
  public var rate: SpeakingRate?
  /// How to say it, in words: "warm and unhurried", "a whisper".
  public var instructions: String?

  /// What to say, which must have more than whitespace.
  public init(_ text: String, voice: Voice.ID? = nil, language: Language? = nil, rate: SpeakingRate? = nil, instructions: String? = nil) throws(ValidationError) {
    guard text.contains(where: { !$0.isWhitespace }) else { throw .blankText }
    self.text = text
    self.voice = voice
    self.language = language
    self.rate = rate
    self.instructions = instructions
  }
}

extension Character {
  fileprivate var isASCIILetter: Bool { isASCII && isLetter }
  fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}

/// Why a value isn't one this package's types can hold.
public enum ValidationError: Error, Equatable, Sendable, CustomStringConvertible {
  case sampleRate(Double)
  case language(String)
  case speakingRate(Double)
  case audioFileType(String)
  case blankText
  case unknownVoice(String)
  case unsupportedLanguage(String)
  case noAudio
  case mixedSampleRates([Int])

  public var description: String {
    switch self {
    case .sampleRate(let hertz): "A sample rate must be positive, not \(hertz)."
    case .language(let tag): "\(tag) isn't a BCP 47 language tag."
    case .speakingRate(let rate): "A speaking rate must be in \(SpeakingRate.range), not \(rate)."
    case .audioFileType(let type): "\(type) isn't an audio file type: \(AudioFileType.allCases.map(\.rawValue).joined(separator: ", "))."
    case .blankText: "There's nothing to say."
    case .unknownVoice(let voice): "The model has no voice \(voice)."
    case .unsupportedLanguage(let tag): "The model doesn't speak \(tag)."
    case .noAudio: "There's no audio."
    case .mixedSampleRates(let rates): "The audio changes rate: \(rates.map(String.init).joined(separator: ", ")) Hz."
    }
  }
}
