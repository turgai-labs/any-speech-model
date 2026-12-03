#if canImport(FoundationEssentials)
  public import FoundationEssentials
#else
  public import Foundation
#endif

/// Where an OpenAI-compatible model is: OpenAI's own API, which always takes a key, or a server
/// that copies it, which may not.
public enum OpenAIEndpoint: Hashable, Sendable {
  case openAI(apiKey: String)
  /// A server whose API's paths go under `baseURL`: `https://openrouter.ai/api/v1`,
  /// `http://localhost:11434/v1` for Ollama, `https://api.groq.com/openai/v1`.
  case compatible(baseURL: URL, apiKey: String? = nil)
}
