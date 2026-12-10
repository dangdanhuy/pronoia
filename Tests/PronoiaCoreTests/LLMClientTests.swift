import Foundation
import Testing
@testable import PronoiaCore

@Suite struct LLMClientTests {
    @Test func sseParsing() {
        let p = SSEParser()
        #expect(p.parse(line: ": keep-alive") == nil)
        #expect(p.parse(line: "data: [DONE]") == .done)
        #expect(p.parse(line: "data: {\"a\":1}") == .data("{\"a\":1}"))
        #expect(p.parse(line: "event: ping") == nil)
    }

    @Test func decodesDelta() {
        let chunk = #"{"choices":[{"delta":{"content":"Hello"}}]}"#
        #expect(OpenAICompat.delta(from: chunk) == "Hello")
        #expect(OpenAICompat.delta(from: #"{"choices":[{"delta":{}}]}"#) == nil)
        #expect(OpenAICompat.delta(from: "not json") == nil)
    }

    @Test func buildsRequestWithKeyAndImages() throws {
        let req = try OpenAICompat.request(
            config: .groq,
            apiKey: "k",
            messages: [ChatMessage(.system, "s"), ChatMessage(.user, "u", images: [Data([1, 2, 3])])]
        )
        #expect(req.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let body = try #require(req.httpBody)
        let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(obj["stream"] as? Bool == true)
        #expect(String(decoding: body, as: UTF8.self).contains("base64,AQID"))
        let local = try OpenAICompat.request(config: .ollama, apiKey: nil, messages: [ChatMessage(.user, "hi")])
        #expect(local.value(forHTTPHeaderField: "Authorization") == nil)
    }
}

@Suite struct AnthropicGeminiTests {
    private func json(_ req: URLRequest) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
    }

    @Test func anthropicRequest() throws {
        let msgs = [ChatMessage(.system, "be brief"), ChatMessage(.user, "hi", images: [Data([1, 2, 3])])]
        let req = try AnthropicWire.request(config: .anthropic, apiKey: "k", messages: msgs)
        #expect(req.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(req.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let body = try json(req)
        #expect(body["system"] as? String == "be brief")
        let turns = body["messages"] as! [[String: Any]]
        #expect(turns.count == 1)
        let parts = turns[0]["content"] as! [[String: Any]]
        #expect(parts[0]["type"] as? String == "image")
        #expect(parts[1]["text"] as? String == "hi")
    }

    @Test func anthropicDelta() {
        #expect(AnthropicWire.delta(from: #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hel"}}"#) == "Hel")
        #expect(AnthropicWire.delta(from: #"{"type":"message_start"}"#) == nil)
        #expect(AnthropicWire.delta(from: #"{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"x"}}"#) == nil)
    }

    @Test func geminiRequest() throws {
        let msgs = [ChatMessage(.system, "be brief"), ChatMessage(.user, "hi"), ChatMessage(.assistant, "yo")]
        let req = try GeminiWire.request(config: .gemini, apiKey: "k", messages: msgs)
        #expect(req.url?.absoluteString.contains("models/gemini-2.5-flash:streamGenerateContent?alt=sse") == true)
        #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "k")
        let body = try json(req)
        #expect(body["systemInstruction"] != nil)
        let contents = body["contents"] as! [[String: Any]]
        #expect(contents.map { $0["role"] as? String } == ["user", "model"])
    }

    @Test func geminiDelta() {
        #expect(GeminiWire.delta(from: #"{"candidates":[{"content":{"parts":[{"text":"Hi "},{"text":"there"}]}}]}"#) == "Hi there")
        #expect(GeminiWire.delta(from: #"{"usageMetadata":{}}"#) == nil)
    }
}

@Suite struct ScreenshotPromptTests {
}

@Suite struct ModelCatalogTests {


}

@Suite struct CLIModelCatalogTests {


}

@Suite struct CodexDirectTests {
    private func jwt(exp: TimeInterval, extra: String = "") -> String {
        let payload = #"{"exp":\#(Int(exp))\#(extra)}"#
        let b64 = Data(payload.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "h.\(b64).s"
    }





}
