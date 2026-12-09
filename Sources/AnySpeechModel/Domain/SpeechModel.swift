/// A speech model: an immutable description of one, such as OpenAI's `gpt-4o-mini-tts` at a URL,
/// or Apple's recognizer for a language.
///
/// Making one, or asking whether it's available, never loads it or downloads anything.
/// What it can do comes from the protocols it conforms to: ``SpeechSynthesisModel``,
/// ``SpeechTranscriptionModel``, ``LiveSpeechTranscriptionModel``.
public protocol SpeechModel: Sendable {
  /// Which model it is, such as `gpt-4o-mini-tts` or `apple/speech/en-US`.
  var modelID: String { get }

  /// Whether it can be used now, without downloading or calling a server to find out.
  func availability() async -> SpeechModelAvailability

  /// The languages it speaks or understands, when it can say.
  func languages() async -> LanguageSupport
}

/// Which languages a model has.
public enum LanguageSupport: Equatable, Sendable {
  /// These, and no others.
  case listed([Language])
  /// The model doesn't say: a server's model decides, so try the language.
  case unlisted
}

/// A model whose model files have to be on the device and loaded before it's used: getting them
/// there is ``prepare()``, and nothing else downloads them.
public protocol PreparableSpeechModel: SpeechModel {
  /// Downloads what isn't on the device yet, and loads it.
  func prepare() async throws
}

/// A model that runs on the device it's used on: the audio it hears and the text it speaks never
/// leave it. What keeps speech local takes only these.
public protocol LocalSpeechModel: SpeechModel {}

/// Whether a model can be used now, and if not, why.
public enum SpeechModelAvailability: Equatable, Sendable {
  case ready
  /// What it needs is downloading.
  case preparing
  /// What it needs can be downloaded, and isn't.
  case missingAssets
  /// Its model has to be loaded, and downloaded first if it isn't on the device: prepare it.
  case notPrepared
  case unsupportedLanguage
  case unsupportedDevice
}

/// A model that speaks: text in, audio out.
public protocol SpeechSynthesisModel: SpeechModel {
  /// The voices it can speak with.
  func voices() async throws -> [Voice]

  /// The utterance spoken, as audio that arrives as it's made.
  ///
  /// Stopping reading the stream stops the work.
  func synthesize(_ utterance: Utterance) -> AsyncThrowingStream<AudioChunk, any Error>
}

/// A model that transcribes recorded audio.
public protocol SpeechTranscriptionModel: SpeechModel {
  func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcript
}

/// A model that transcribes audio as it's heard.
public protocol LiveSpeechTranscriptionModel: SpeechModel {
  /// What's said in `audio`, turn by turn, as it's heard. It ends once `audio` does and its last
  /// turn is final.
  ///
  /// Stopping reading the stream stops listening.
  func transcribe(live audio: AsyncStream<AudioChunk>, options: TranscriptionOptions) -> AsyncThrowingStream<TranscriptionEvent, any Error>
}

/// Why a model couldn't do what was asked.
public enum SpeechModelError: Error, Equatable, Sendable, CustomStringConvertible {
  /// It can't be used now.
  case unavailable(SpeechModelAvailability)
  /// The request couldn't be made.
  case invalidRequest(String)
  /// The server answered with an error.
  case server(status: Int, message: String, code: String?)
  /// The server answered with something this package can't read.
  case invalidResponse(String)
  /// The audio given can't be used.
  case invalidAudio(String)
  /// A value given isn't valid.
  case invalid(ValidationError)
  /// A live session failed.
  case sessionFailed(code: String?, message: String)
  /// An on-device model failed while it ran.
  case engineFailed(String)

  public var description: String {
    switch self {
    case .unavailable(let availability): "The model isn't available: \(availability)."
    case .invalidRequest(let reason): "The request can't be made: \(reason)"
    case .server(let status, let message, let code): "The server answered \(status)\(code.map { " (\($0))" } ?? ""): \(message)"
    case .invalidResponse(let reason): "The server's response can't be read: \(reason)"
    case .invalidAudio(let reason): "The audio can't be used: \(reason)"
    case .invalid(let error): error.description
    case .sessionFailed(let code, let message): "The session failed\(code.map { " (\($0))" } ?? ""): \(message)"
    case .engineFailed(let reason): "The on-device model failed: \(reason)"
    }
  }
}
