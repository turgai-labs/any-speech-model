/// A realtime transcription session's state, and what each event it gets makes it do.
///
/// It decides, and the code that holds the WebSocket does: each input gives the effects to carry
/// out, in order. It sees the server's events and the end of the audio; when the audio ends, it
/// commits what's left, waits for every turn to be transcribed, then finishes.
public struct RealtimeTranscription: Sendable {
  public enum Input: Equatable, Sendable {
    case server(RealtimeServerEvent)
    /// There's no more audio to send.
    case audioEnded
    /// The audio ended a while ago and the server still hasn't answered every turn.
    case timedOut
  }

  public enum Effect: Equatable, Sendable {
    case send(RealtimeClientEvent)
    /// A turn's text so far, in place of what it had before.
    case partial(itemID: String, text: String)
    /// A turn's whole text.
    case final(itemID: String, text: String)
    /// A turn that couldn't be transcribed.
    case failed(itemID: String, message: String)
    /// The session is done.
    case finish
    /// The session went wrong and ends.
    case fail(code: String?, message: String)
  }

  private enum Phase: Equatable, Sendable {
    /// Audio is still being sent.
    case listening
    /// The audio ended; the last commit is waiting for the server's answer.
    case committing
    /// Every turn is committed; waiting for their text.
    case draining
    case finished
  }

  /// Where a turn is: being heard, with its text so far, or done, transcribed or failed.
  /// Its events can come in any order, so a done turn stays done: a late event mustn't reopen it.
  private enum Turn: Equatable, Sendable {
    case open(text: String)
    case done
  }

  private var phase = Phase.listening
  private var turns: [String: Turn] = [:]

  public init() {}

  public mutating func handle(_ input: Input) -> [Effect] {
    guard phase != .finished else { return [] }
    switch input {
    case .audioEnded:
      guard phase == .listening else { return [] }
      phase = .committing
      return [.send(.commit)]

    case .timedOut:
      guard phase != .listening else { return [] }
      phase = .finished
      return [.finish]

    case .server(.speechStarted(let item)):
      // Someone's speaking: the turn is heard from now, its text empty until words come.
      guard turns[item] == nil else { return [] }
      turns[item] = .open(text: "")
      return [.partial(itemID: item, text: "")]

    case .server(.committed(let item)):
      if turns[item] == nil { turns[item] = .open(text: "") }
      if phase == .committing { phase = .draining }
      return finishIfDone()

    case .server(.delta(let item, let delta)):
      switch turns[item] {
      case .done:
        return []
      case .open(let text):
        turns[item] = .open(text: text + delta)
        return [.partial(itemID: item, text: text + delta)]
      case nil:
        turns[item] = .open(text: delta)
        return [.partial(itemID: item, text: delta)]
      }

    case .server(.completed(let item, let transcript)):
      turns[item] = .done
      return [.final(itemID: item, text: transcript)] + finishIfDone()

    case .server(.failed(let item, let message)):
      turns[item] = .done
      return [.failed(itemID: item, message: message)] + finishIfDone()

    case .server(.error(let code, _)) where phase == .committing && code == "input_audio_buffer_commit_empty":
      // Nothing was left to commit: the turns already heard are all there is.
      phase = .draining
      return finishIfDone()

    case .server(.error(let code, let message)):
      phase = .finished
      return [.fail(code: code, message: message)]

    case .server(.other):
      return []
    }
  }

  private mutating func finishIfDone() -> [Effect] {
    guard phase == .draining, !turns.values.contains(where: { if case .open = $0 { true } else { false } }) else { return [] }
    phase = .finished
    return [.finish]
  }
}
