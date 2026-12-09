# AnySpeechModel

Speech models you can switch, as [AnyLanguageModel](https://github.com/mattt/AnyLanguageModel) does for language models: speak and transcribe with Apple's on-device speech, an on-device neural voice, or any server with OpenAI's audio API — local or in the cloud — by changing one value.

```swift
import AnySpeechModel

let session = SpeechSynthesisSession(model: SystemSpeechSynthesisModel())
// or OpenAISpeechSynthesisModel(endpoint: .openAI(apiKey: key), model: "gpt-4o-mini-tts")
// or OpenAISpeechSynthesisModel(endpoint: .compatible(baseURL: ollama), model: "phonon")
// or KokoroSpeechSynthesisModel(language: .english)            — with the FluidAudio trait

for try await chunk in session.speak(agentReply) {   // text as it streams, spoken sentence by sentence
  player.schedule(chunk)
}
```

## Models

| Model | Speaks | Transcribes | Live | Where |
|---|---|---|---|---|
| `SystemSpeechSynthesisModel` | ✓ | | | Apple, on device |
| `SystemSpeechTranscriptionModel` | | ✓ | ✓ | Apple, on device: SpeechTranscriber, or DictationTranscriber for languages only it has |
| `OpenAISpeechSynthesisModel` | ✓ | | | `POST /audio/speech`: OpenAI, OpenRouter, Ollama, Speaches, Kokoro-FastAPI |
| `OpenAISpeechTranscriptionModel` | | ✓ | | `POST /audio/transcriptions`: OpenAI, OpenRouter, Groq, Together, Ollama, Speaches, vLLM |
| `OpenAIRealtimeTranscriptionModel` | | | ✓ | OpenAI's realtime transcription, over a WebSocket |
| `KokoroSpeechSynthesisModel` | ✓ | | | Kokoro-82M on device (en, zh, ja, es, fr), `FluidAudio` trait |
| `SupertonicSpeechSynthesisModel` | ✓ | | | Supertonic 3 on device (31 languages, incl. de, ru, uk), `FluidAudio` trait |
| `ParakeetSpeechTranscriptionModel` | | ✓ | ✓ | NVIDIA's Parakeet on device (v3: 25 European languages), `AnySpeechRecognizer` trait |
| `QwenSpeechTranscriptionModel` | | ✓ | | Qwen3-ASR on device (30 languages, incl. de, ru), `AnySpeechRecognizer` trait |

What a model can do is the typeclasses it conforms to: `SpeechSynthesisModel`, `SpeechTranscriptionModel`, `LiveSpeechTranscriptionModel`. Making a model, or asking its `availability()`, never downloads anything: an on-device model is a `PreparableSpeechModel`, and downloads only in its `prepare()`.

## Transcribing

```swift
let transcript = try await SpeechTranscriptionSession(model: OpenAISpeechTranscriptionModel(endpoint: .openAI(apiKey: key)))
  .transcribe(.file(recording))

let live = LiveTranscriptionSession(model: SystemSpeechTranscriptionModel(locale: Locale(identifier: "de_DE")))
for try await event in live.transcribe(try Microphone.capture()) {
  // .partial(turn, text) as words come, .final(turn, text) once a turn is done
}
```

## Traits

| Trait | Adds |
|---|---|
| `AsyncHTTPClient` | Sends requests with AsyncHTTPClient instead of URLSession by default |
| `FluidAudio` | Kokoro and Supertonic on device, with [FluidAudio](https://github.com/FluidInference/FluidAudio). Apple platforms only. |
| `AnySpeechRecognizer` | Parakeet and Qwen3-ASR on device, with [AnySpeechRecognizer](https://github.com/mattt/AnySpeechRecognizer). Apple platforms only. |
| `LocalSpeech` | The `LocalSpeech` module: speech run on the device it's used on, as an app does. `SpeechListener` listens on the microphone with a model that runs on the device and says what it hears; `SpeechSpeaker` speaks text aloud with one; `VoiceCall` runs both for a spoken conversation that doesn't hear itself. |

Without traits the package needs nothing but `swift-http-types`, and builds on Linux, where the Apple, FluidAudio and AnySpeechRecognizer models are left out.

## Speech on the device

With the `LocalSpeech` trait, the `LocalSpeech` module runs speech where it's used. A `SpeechListener` holds the microphone for as long as it listens, asks whether it may, gets its model ready, and gives what's said turn by turn:

```swift
import AnySpeechModel
import LocalSpeech

let listener = SpeechListener(model: SystemSpeechTranscriptionModel())
for try await event in try await listener.listen() {
  if case .final(_, let text) = event { print(text) }
}
```

It takes only a `LocalSpeechModel`, one that runs on the device, so what's heard never leaves it. Letting go of the stream, or `stop()`, stops listening.

A `SpeechSpeaker` speaks text aloud the same way: with a model that runs on the device, sentence by sentence as the text arrives, one thing at a time, and `stop()` cuts it off mid-sentence:

```swift
let speaker = SpeechSpeaker(model: SystemSpeechSynthesisModel())
try await speaker.speak(replyAsItIsWritten)   // any AsyncSequence of String
```

A `VoiceCall` runs both for a spoken conversation. Its audio is one engine for the microphone and the speaker, with the system's voice processing on, so it doesn't hear what it says. When the person starts speaking, whatever it's saying stops (`whenHeard: .stopsSpeaking`, the default); or it goes on (`.keepsSpeaking`), for whoever hears the person too and decides for itself, with `hush()` to stop it:

```swift
let call = VoiceCall(hearing: SystemSpeechTranscriptionModel(), voice: SystemSpeechSynthesisModel())
for try await event in try await call.start() {
  if case .final(_, let said) = event {
    Task { try await call.say(answer(to: said)) }   // cut off if they speak again
  }
}
```

## Transports

How requests are sent is a value, not a protocol: give a model an `HTTPTransport` or `WebSocketTransport` to route its requests through your own client, a pool, or a test.

```swift
let transport = HTTPTransport { request, body in
  try await myClient.send(request, body)   // → HTTPStreamingResponse
}
```

## Layout

Each folder in `Sources` is a module with its own domain, mapped to the others at its edges:

- `SpeechAudio` — PCM, WAV and resampling. Pure.
- `OpenAIAudio` — OpenAI's audio API on the wire: requests, responses, and the realtime session as a state machine that returns effects. Pure.
- `SpeechNetworking` — HTTP and WebSocket transports.
- `AppleSpeech` — AVSpeechSynthesizer, SpeechAnalyzer, the microphone and the speaker.
- `FluidSpeech` — FluidAudio's Kokoro and Supertonic, and what each has loaded.
- `OnDeviceRecognition` — AnySpeechRecognizer's Parakeet and Qwen3-ASR.
- `AnySpeechModel` — the models, sessions and the public domain.

## Tests

`swift test` runs everything that needs no download. The tests that speak with a real voice and hear it back with Apple's recognizer download models, so they run only when asked:

```sh
ANY_SPEECH_INSTALL_ASSETS=1 swift test --traits FluidAudio,AnySpeechRecognizer
```
