@testable import ConversationUnderstanding
import Foundation
import Testing

/// The server summarization engine's request and answer handling. No network: requests are only
/// built and inspected, answers are synthetic JSON.
struct RemoteSummarizationEngineTests {
    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func openAICompatibleRequest() throws {
        let configuration = RemoteSummarizationEngine.Configuration(
            format: .openAICompatible, baseURL: URL(string: "http://mac-mini.local:11434/v1")!, model: "qwen3:8b")
        let request = try RemoteSummarizationEngine.makeRequest(configuration: configuration, apiKey: nil,
                                                                instructions: "Be brief.", prompt: "Synthetic line.")
        #expect(request.url?.absoluteString == "http://mac-mini.local:11434/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "authorization") == nil)
        let json = try body(request)
        #expect(json["model"] as? String == "qwen3:8b")
        #expect(json["stream"] as? Bool == false)
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["system", "user"])
        #expect(messages.last?["content"] == "Synthetic line.")
    }

    @Test func openAICompatibleKeyIsBearer() throws {
        let configuration = RemoteSummarizationEngine.Configuration(
            format: .openAICompatible, baseURL: URL(string: "https://api.example.com/v1")!, model: "m")
        let request = try RemoteSummarizationEngine.makeRequest(configuration: configuration, apiKey: "test-key",
                                                                instructions: "", prompt: "")
        #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer test-key")
    }

    @Test func anthropicRequest() throws {
        let configuration = RemoteSummarizationEngine.Configuration(
            format: .anthropicMessages, baseURL: URL(string: "https://api.anthropic.com/v1")!, model: "claude-opus-5-5")
        let request = try RemoteSummarizationEngine.makeRequest(configuration: configuration, apiKey: "test-key",
                                                                instructions: "Be brief.", prompt: "Synthetic line.")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        let json = try body(request)
        #expect(json["system"] as? String == "Be brief.")
        #expect(json["fallbacks"] as? String == "default")
        #expect(json["temperature"] == nil)
        #expect((json["output_config"] as? [String: String])?["effort"] == "medium")
    }

    @Test func anthropicWithoutFallbackSupportSendsNoFallbacks() throws {
        let configuration = RemoteSummarizationEngine.Configuration(
            format: .anthropicMessages, baseURL: URL(string: "https://api.anthropic.com/v1")!, model: "claude-haiku-5-5")
        let request = try RemoteSummarizationEngine.makeRequest(configuration: configuration, apiKey: "k", instructions: "", prompt: "")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == nil)
        #expect(try body(request)["fallbacks"] == nil)
    }

    @Test func parsesOpenAIAnswer() throws {
        let data = Data(#"{"choices":[{"message":{"role":"assistant","content":"{\"sentence\":\"OK\"}"},"finish_reason":"stop"}]}"#.utf8)
        #expect(try RemoteSummarizationEngine.parseText(from: data, format: .openAICompatible) == #"{"sentence":"OK"}"#)
    }

    @Test func parsesAnthropicTextBlocksOnly() throws {
        let data = Data(#"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"A"},{"type":"text","text":"B"}],"stop_reason":"end_turn"}"#.utf8)
        #expect(try RemoteSummarizationEngine.parseText(from: data, format: .anthropicMessages) == "AB")
    }

    @Test func failuresAreCodesOnly() {
        let cut = Data(#"{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}"#.utf8)
        #expect(throws: RecapError.modelFailure("remote_max_tokens")) {
            try RemoteSummarizationEngine.parseText(from: cut, format: .openAICompatible)
        }
        let refusal = Data(#"{"content":[],"stop_reason":"refusal"}"#.utf8)
        #expect(throws: RecapError.modelFailure("remote_refusal")) {
            try RemoteSummarizationEngine.parseText(from: refusal, format: .anthropicMessages)
        }
        #expect(throws: RecapError.modelFailure("remote_unreadable_response")) {
            try RemoteSummarizationEngine.parseText(from: Data("not json".utf8), format: .openAICompatible)
        }
    }

    @Test func unavailableWhenSwitchedOffOrAnthropicKeyMissing() async {
        let local = RemoteSummarizationEngine(
            configuration: .init(format: .openAICompatible, baseURL: URL(string: "http://127.0.0.1:1/v1")!, model: "m"),
            isEnabled: { false }, apiKey: { nil })
        #expect(await local.unavailabilityReason() == "remote_disabled")
        let claude = RemoteSummarizationEngine(
            configuration: .init(format: .anthropicMessages, baseURL: URL(string: "https://api.anthropic.com/v1")!, model: "claude-opus-5-5"),
            apiKey: { nil })
        #expect(await claude.unavailabilityReason() == "remote_api_key_missing")
        #expect(claude.identity.kind == .remoteAPI)
    }
}
