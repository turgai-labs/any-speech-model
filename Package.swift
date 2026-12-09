// swift-tools-version: 6.4
import PackageDescription

/// The language as Swift 7 will have it, for every target.
let swiftSettings: [SwiftSetting] = [
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "any-speech-model",
  platforms: [
    .macOS(.v26),
    .iOS(.v26),
  ],
  products: [
    .library(name: "AnySpeechModel", targets: ["AnySpeechModel"]),
    .library(name: "LocalSpeech", targets: ["LocalSpeech"]),
  ],
  traits: [
    .trait(name: "AsyncHTTPClient", description: "Sends HTTP requests with AsyncHTTPClient's shared client by default, instead of URLSession."),
    .trait(name: "FluidAudio", description: "On-device neural voices with FluidAudio: Kokoro and Supertonic, on Apple platforms."),
    .trait(name: "AnySpeechRecognizer", description: "On-device neural recognizers with AnySpeechRecognizer: Parakeet and Qwen3-ASR, on Apple platforms."),
    .trait(name: "LocalSpeech", description: "Speech run on the device it's used on, as an app does: actors that listen on its microphone with a model and say what they hear."),
    .default(enabledTraits: []),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-http-types.git", from: "1.5.0"),
    .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.24.0"),
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.0.0"),
    .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.5"),
    .package(url: "https://github.com/mattt/AnySpeechRecognizer.git", from: "0.1.0"),
  ],
  targets: [
    // Audio as samples: PCM, WAV and resampling. Pure, with no dependencies.
    .target(
      name: "SpeechAudio",
      swiftSettings: swiftSettings
    ),
    // OpenAI's audio API as it is on the wire: requests, responses and realtime events. Pure.
    .target(
      name: "OpenAIAudio",
      swiftSettings: swiftSettings
    ),
    // How requests reach a server: HTTP and WebSocket transports, as values of closures.
    .target(
      name: "SpeechNetworking",
      dependencies: [
        .product(name: "HTTPTypes", package: "swift-http-types"),
        .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
        .product(name: "AsyncHTTPClient", package: "async-http-client", condition: .when(traits: ["AsyncHTTPClient"])),
        .product(name: "NIOCore", package: "swift-nio", condition: .when(traits: ["AsyncHTTPClient"])),
        .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(traits: ["AsyncHTTPClient"])),
      ],
      swiftSettings: swiftSettings
    ),
    // Apple's on-device speech: AVSpeechSynthesizer, SpeechAnalyzer, the microphone and the speaker.
    // Empty where those frameworks aren't.
    .target(
      name: "AppleSpeech",
      swiftSettings: swiftSettings
    ),
    // On-device neural voices: FluidAudio's Kokoro and Supertonic, holding what each has loaded.
    // Empty without the FluidAudio trait.
    .target(
      name: "FluidSpeech",
      dependencies: [
        .product(name: "FluidAudio", package: "FluidAudio", condition: .when(platforms: [.macOS, .iOS], traits: ["FluidAudio"]))
      ],
      swiftSettings: swiftSettings
    ),
    // On-device neural recognizers: AnySpeechRecognizer's Parakeet and Qwen3-ASR. Empty without the
    // AnySpeechRecognizer trait.
    .target(
      name: "OnDeviceRecognition",
      dependencies: [
        .product(
          name: "AnySpeechRecognizer", package: "AnySpeechRecognizer",
          condition: .when(platforms: [.macOS, .iOS], traits: ["AnySpeechRecognizer"]))
      ],
      swiftSettings: swiftSettings
    ),
    // Speech models you can switch, as AnyLanguageModel does for language models.
    .target(
      name: "AnySpeechModel",
      dependencies: [
        "SpeechAudio",
        "OpenAIAudio",
        "SpeechNetworking",
        "AppleSpeech",
        "FluidSpeech",
        "OnDeviceRecognition",
        .product(name: "HTTPTypes", package: "swift-http-types"),
        .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
      ],
      swiftSettings: swiftSettings
    ),
    // Speech run where it's used, as an app runs it: local actors that hold the microphone for as
    // long as they listen. Empty without the LocalSpeech trait.
    .target(
      name: "LocalSpeech",
      dependencies: ["AnySpeechModel"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "LocalSpeechTests",
      dependencies: ["LocalSpeech", "AnySpeechModel"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "SpeechAudioTests",
      dependencies: ["SpeechAudio"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "OpenAIAudioTests",
      dependencies: ["OpenAIAudio"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "AppleSpeechTests",
      dependencies: ["AppleSpeech"],
      swiftSettings: swiftSettings
    ),
    // Speaks with each on-device voice and checks what Apple's recognizer hears.
    .testTarget(
      name: "OnDeviceSpeechTests",
      dependencies: ["AnySpeechModel"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "AnySpeechModelTests",
      dependencies: [
        "AnySpeechModel",
        .product(name: "HTTPTypes", package: "swift-http-types"),
      ],
      swiftSettings: swiftSettings
    ),
  ]
)
