#if LocalSpeech
  import AnySpeechModel

  /// `model` on the device and loaded: got there when it can be and isn't, refused when it can't.
  func ready(_ model: any SpeechModel) async throws {
    let availability = await model.availability()
    switch availability {
    case .ready:
      return
    case .preparing, .missingAssets, .notPrepared:
      guard let preparable = model as? any PreparableSpeechModel else {
        throw SpeechModelError.unavailable(availability)
      }
      try await preparable.prepare()
    case .unsupportedLanguage, .unsupportedDevice:
      throw SpeechModelError.unavailable(availability)
    }
  }
#endif
