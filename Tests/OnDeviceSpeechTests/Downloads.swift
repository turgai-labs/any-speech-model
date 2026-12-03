import Foundation

/// Whether the on-device tests may download models (Kokoro, Supertonic, Parakeet, Qwen, Apple's
/// recognizers):
/// only when `ANY_SPEECH_INSTALL_ASSETS=1` asks.
enum Downloads {
  case allowed
  case refused

  static var fromEnvironment: Downloads {
    switch ProcessInfo.processInfo.environment["ANY_SPEECH_INSTALL_ASSETS"] {
    case "1": .allowed
    default: .refused
    }
  }

  static var areAllowed: Bool {
    switch fromEnvironment {
    case .allowed: true
    case .refused: false
    }
  }
}

