import Foundation

public struct ChatMessage: Sendable, Equatable {
    public enum Role: String, Sendable { case system, user, assistant }
    public var role: Role
    public var text: String
    /// PNG bytes of screenshots attached to a user message (vision).
    public var images: [Data]
    /// A start of `text` that repeats across requests (the call so far), for providers
    /// that cache prompt prefixes only where told to (Anthropic).
    public var stablePrefix: String

    public init(_ role: Role, _ text: String, images: [Data] = [], stablePrefix: String = "") {
        self.role = role
        self.text = text
        self.images = images
        self.stablePrefix = text.hasPrefix(stablePrefix) ? stablePrefix : ""
    }

    /// The non-system messages as one prompt, for sources that take a single text
    /// (CLIs). A single message stays as it is; a chat with earlier turns writes them
    /// out with who said what, so the model can tell its own earlier answers apart.
    public static func folded(_ messages: [ChatMessage]) -> String {
        let turns = messages.filter { $0.role != .system }
        guard turns.contains(where: { $0.role == .assistant }), let last = turns.last else {
            return turns.map(\.text).joined(separator: "\n\n")
        }
        let earlier = turns.dropLast().map { "<\($0.role == .assistant ? "assistant" : "user")>\n\($0.text)\n</\($0.role == .assistant ? "assistant" : "user")>" }
        return "<earlier_turns>\n" + earlier.joined(separator: "\n") + "\n</earlier_turns>\n\n" + last.text
    }
}

public struct ProviderConfig: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case openAICompatible, anthropic, gemini }
    public var name: String
    public var kind: Kind
    public var baseURL: URL
    public var model: String
    /// Keychain account holding the key; nil for local servers such as Ollama.
    public var keyAccount: String?

    public init(name: String, kind: Kind, baseURL: URL, model: String, keyAccount: String?) {
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
        self.keyAccount = keyAccount
    }

    public static let groq = ProviderConfig(name: "Groq", kind: .openAICompatible, baseURL: URL(string: "https://api.groq.com/openai/v1")!, model: "llama-3.3-70b-versatile", keyAccount: "groq")
    public static let openAI = ProviderConfig(name: "OpenAI", kind: .openAICompatible, baseURL: URL(string: "https://api.openai.com/v1")!, model: "gpt-4.1-mini", keyAccount: "openai")
    public static let openRouter = ProviderConfig(name: "OpenRouter", kind: .openAICompatible, baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "openai/gpt-4.1-mini", keyAccount: "openrouter")
    public static let anthropic = ProviderConfig(name: "Anthropic", kind: .anthropic, baseURL: URL(string: "https://api.anthropic.com/v1")!, model: "claude-haiku-5-5", keyAccount: "anthropic")
    public static let gemini = ProviderConfig(name: "Gemini", kind: .gemini, baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta")!, model: "gemini-2.5-flash", keyAccount: "gemini")
    public static let ollama = ProviderConfig(name: "Ollama", kind: .openAICompatible, baseURL: URL(string: "http://127.0.0.1:11434/v1")!, model: "llama3.2", keyAccount: nil)
}

public struct ProviderError: Error, Sendable {
    public var kind: ProviderErrorKind
    public var message: String
}

/// Incremental parser for server-sent events: feed bytes or lines, get the
/// `data:` payloads. Handles `[DONE]` and ignores comments and other fields.
public struct SSEParser {
    public init() {}

    public enum Event: Equatable { case data(String), done }

    public func parse(line: String) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        return payload.isEmpty ? nil : .data(payload)
    }
}

/// Request building and chunk decoding for the OpenAI chat-completions wire
/// format (Groq, OpenAI, OpenRouter, DeepSeek, Ollama's /v1 all speak it).
public enum OpenAICompat {
    public static func request(config: ProviderConfig, apiKey: String?, messages: [ChatMessage]) throws -> URLRequest {
        var req = URLRequest(url: config.baseURL.appendingPathComponent("chat/completions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

        let encoded: [[String: Any]] = messages.map { m in
            if m.images.isEmpty { return ["role": m.role.rawValue, "content": m.text] }
            var parts: [[String: Any]] = [["type": "text", "text": m.text]]
            for img in m.images {
                parts.append(["type": "image_url", "image_url": ["url": "data:image/png;base64," + img.base64EncodedString()]])
            }
            return ["role": m.role.rawValue, "content": parts]
        }
        let body: [String: Any] = ["model": config.model, "messages": encoded, "stream": true]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// The text delta carried by one SSE `data:` payload, if any.
    public static func delta(from payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String, !content.isEmpty
        else { return nil }
        return content
    }
}

public protocol LLMProvider: Sendable {
    var config: ProviderConfig { get }
    /// Streams answer text. Throws `ProviderError` on failure; honours task cancellation.
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

/// Shared streaming loop: sends the request, classifies HTTP errors, and turns
/// each SSE `data:` payload into text through `extract`.
enum SSEStreamer {
    static func stream(request: URLRequest, session: URLSession, extract: @escaping @Sendable (String) -> String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = ""
                        for try await line in bytes.lines { body += line; if body.count > 400 { break } }
                        let kind = ErrorClassifier.classify(status: http.statusCode, message: body)
                        throw ProviderError(kind: kind, message: "HTTP \(http.statusCode): \(body)")
                    }
                    let parser = SSEParser()
                    for try await line in bytes.lines {
                        switch parser.parse(line: line) {
                        case .done: continuation.finish(); return
                        case .data(let payload):
                            if let text = extract(payload) { continuation.yield(text) }
                        case nil: break
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as ProviderError {
                    continuation.finish(throwing: error)
                } catch {
                    let kind = ErrorClassifier.classify(status: nil, message: error.localizedDescription, timedOut: (error as? URLError)?.code == .timedOut)
                    continuation.finish(throwing: ProviderError(kind: kind, message: error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Anthropic Messages API (streaming).
public enum AnthropicWire {
    /// Below this the prompt cache does not apply (Haiku needs 2048, others 1024).
    public static let cacheMinTokens = 2048

    public static func request(config: ProviderConfig, apiKey: String?, messages: [ChatMessage], webSearch: Bool = false) throws -> URLRequest {
        var req = URLRequest(url: config.baseURL.appendingPathComponent("messages"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if let apiKey, !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        let system = messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        let turns: [[String: Any]] = messages.filter { $0.role != .system }.map { m in
            let cached = ContextBuilder.tokens(m.stablePrefix) >= cacheMinTokens
            if m.images.isEmpty && !cached { return ["role": m.role.rawValue, "content": m.text] }
            var parts: [[String: Any]] = []
            if cached {
                // The call so far is read from Anthropic's prompt cache on the next request.
                parts.append(["type": "text", "text": m.stablePrefix, "cache_control": ["type": "ephemeral"]])
                let rest = String(m.text.dropFirst(m.stablePrefix.count))
                if !rest.isEmpty { parts.append(["type": "text", "text": rest]) }
            }
            parts += m.images.map {
                ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": $0.base64EncodedString()]]
            }
            if !cached { parts.append(["type": "text", "text": m.text]) }
            return ["role": m.role.rawValue, "content": parts]
        }
        var body: [String: Any] = ["model": config.model, "max_tokens": 4096, "messages": turns, "stream": true]
        if !system.isEmpty { body["system"] = system }
        // Anthropic runs the searches itself and streams the answer as usual.
        if webSearch { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]] }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Text from a `content_block_delta` event.
    public static func delta(from payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "content_block_delta",
              let delta = obj["delta"] as? [String: Any],
              delta["type"] as? String == "text_delta",
              let text = delta["text"] as? String, !text.isEmpty
        else { return nil }
        return text
    }
}

/// Google Gemini API (streamGenerateContent over SSE).
public enum GeminiWire {
    public static func request(config: ProviderConfig, apiKey: String?, messages: [ChatMessage], webSearch: Bool = false) throws -> URLRequest {
        var comps = URLComponents(url: config.baseURL.appendingPathComponent("models/\(config.model):streamGenerateContent"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key") }
        let system = messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        let contents: [[String: Any]] = messages.filter { $0.role != .system }.map { m in
            var parts: [[String: Any]] = m.images.map { ["inlineData": ["mimeType": "image/png", "data": $0.base64EncodedString()]] }
            parts.append(["text": m.text])
            return ["role": m.role == .assistant ? "model" : "user", "parts": parts]
        }
        var body: [String: Any] = ["contents": contents]
        if !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
        if webSearch { body["tools"] = [["google_search": [String: Any]()]] }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    public static func delta(from payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = obj["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else { return nil }
        let text = parts.compactMap { $0["text"] as? String }.joined()
        return text.isEmpty ? nil : text
    }
}

public struct OpenAICompatProvider: LLMProvider {
    public let config: ProviderConfig
    private let apiKey: String?
    private let session: URLSession

    public init(config: ProviderConfig, apiKey: String?, session: URLSession = .shared) {
        self.config = config
        self.apiKey = apiKey
        self.session = session
    }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        do {
            let request = try OpenAICompat.request(config: config, apiKey: apiKey, messages: messages)
            return SSEStreamer.stream(request: request, session: session, extract: { OpenAICompat.delta(from: $0) })
        } catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
    }
}

public struct AnthropicProvider: LLMProvider {
    public let config: ProviderConfig
    private let apiKey: String?
    private let session: URLSession
    private let webSearch: Bool

    public init(config: ProviderConfig, apiKey: String?, session: URLSession = .shared, webSearch: Bool = false) {
        self.config = config
        self.apiKey = apiKey
        self.session = session
        self.webSearch = webSearch
    }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        do {
            let request = try AnthropicWire.request(config: config, apiKey: apiKey, messages: messages, webSearch: webSearch)
            return SSEStreamer.stream(request: request, session: session, extract: { AnthropicWire.delta(from: $0) })
        } catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
    }
}

public struct GeminiProvider: LLMProvider {
    public let config: ProviderConfig
    private let apiKey: String?
    private let session: URLSession
    private let webSearch: Bool

    public init(config: ProviderConfig, apiKey: String?, session: URLSession = .shared, webSearch: Bool = false) {
        self.config = config
        self.apiKey = apiKey
        self.session = session
        self.webSearch = webSearch
    }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        do {
            let request = try GeminiWire.request(config: config, apiKey: apiKey, messages: messages, webSearch: webSearch)
            return SSEStreamer.stream(request: request, session: session, extract: { GeminiWire.delta(from: $0) })
        } catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
    }
}

public enum LLMProviders {
    /// The right client for a configured API source.
    /// `webSearch`: let the model search the web where the API offers it (Anthropic, Gemini).
    public static func make(config: ProviderConfig, apiKey: String?, webSearch: Bool = false) -> any LLMProvider {
        switch config.kind {
        case .openAICompatible: return OpenAICompatProvider(config: config, apiKey: apiKey)
        case .anthropic: return AnthropicProvider(config: config, apiKey: apiKey, webSearch: webSearch)
        case .gemini: return GeminiProvider(config: config, apiKey: apiKey, webSearch: webSearch)
        }
    }
}
