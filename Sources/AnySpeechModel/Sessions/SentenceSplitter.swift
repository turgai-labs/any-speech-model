/// Splits text that arrives in pieces into sentences, as soon as each one ends.
///
/// A sentence ends at `.`, `!`, `?`, `…` (and their full-width forms) followed by a space or a
/// line break, or at a line break. A sentence longer than `maximumLength` is cut at its last
/// space before it, so speech starts without waiting for a sentence that doesn't end.
struct SentenceSplitter: Sendable {
  let maximumLength: Int
  private var pending = ""

  init(maximumLength: Int = 400) {
    self.maximumLength = maximumLength
  }

  /// The sentences that `text` ends, keeping the start of the next.
  mutating func append(_ text: String) -> [String] {
    pending += text
    var sentences: [String] = []
    while let end = Self.firstEnd(in: pending, maximumLength: maximumLength) {
      let sentence = String(pending[..<end]).trimmingWhitespace()
      pending = String(pending[end...])
      if !sentence.isEmpty { sentences.append(sentence) }
    }
    return sentences
  }

  /// What's left, once there's no more text.
  mutating func finish() -> String? {
    defer { pending = "" }
    let rest = pending.trimmingWhitespace()
    return rest.isEmpty ? nil : rest
  }

  private static let terminators: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
  private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»"]

  /// Where the first sentence in `text` ends, if it does yet.
  private static func firstEnd(in text: String, maximumLength: Int) -> String.Index? {
    var index = text.startIndex
    var count = 0
    var lastSpace: String.Index?
    while index < text.endIndex {
      let character = text[index]
      if character.isNewline { return text.index(after: index) }
      if terminators.contains(character) {
        var after = text.index(after: index)
        while after < text.endIndex, closers.contains(text[after]) || terminators.contains(text[after]) {
          after = text.index(after: after)
        }
        // Full-width punctuation ends a sentence without a space after it.
        if after < text.endIndex, text[after].isWhitespace || "。！？".contains(character) { return after }
      }
      if character.isWhitespace { lastSpace = index }
      count += 1
      if count >= maximumLength, let lastSpace { return lastSpace }
      index = text.index(after: index)
    }
    return nil
  }
}
