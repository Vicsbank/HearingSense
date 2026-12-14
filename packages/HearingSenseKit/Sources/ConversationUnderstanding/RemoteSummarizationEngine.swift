import Foundation

/// A language model behind an HTTP API as a summarization engine: a commercial cloud model, or a
/// model the user runs on their own computer (for example a Mac mini on the home network). Two
/// request formats cover nearly every server:
///
/// - `.openAICompatible`: `POST {baseURL}/chat/completions`, used by Ollama, LM Studio,
///   llama.cpp, vLLM, `mlx_lm.server` and most cloud providers.
/// - `.anthropicMessages`: `POST {baseURL}/messages`, the Anthropic API for Claude.
///
/// **Off-device**: every request sends a transcript excerpt to the server, so the app creates this
/// engine only after the user switched server summaries on (`ServerSummarySettings` in the app).
/// It speaks the same text protocol as Qwen (`OpenModelRecapProtocol`), so every answer goes
/// through the same parsing and the same grounding checks.
///
/// Privacy: nothing of a request or an answer is logged or kept. Errors carry codes only (the HTTP
/// status or the error kind), never a response body, because a body can quote the prompt.
public actor RemoteSummarizationEngine: SummarizationEngine {
    public enum APIFormat: String, Hashable, Sendable, Codable, CaseIterable {
        case openAICompatible
        case anthropicMessages
    }

    public struct Configuration: Hashable, Sendable {
        public var format: APIFormat
        /// Up to and including the version path, e.g. `http://mac-mini.local:11434/v1` or
        /// `https://api.anthropic.com/v1`.
        public var baseURL: URL
        public var model: String
        /// Anthropic only: `output_config.effort`.
        public var effort = "medium"
        /// Anthropic only.
        public var anthropicVersion = "2026-10-21"
        /// Output limit. Leaves room for a model's thinking, which counts against it on most servers.
        public var maxTokens = 8000
        public var requestTimeout: TimeInterval = 60

        public init(format: APIFormat, baseURL: URL, model: String) {
            self.format = format
            self.baseURL = baseURL
            self.model = model
            if format == .anthropicMessages { maxTokens = 16000 }
        }

        var endpoint: URL {
            baseURL.appendingPathComponent(format == .anthropicMessages ? "messages" : "chat/completions")
        }

        /// Models for which the Anthropic API offers server-side refusal fallbacks.
        var usesAnthropicFallbacks: Bool {
            format == .anthropicMessages
                && ["claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5", "claude-fable-5-1", "claude-fable-5-2"].contains(model)
        }
    }

    public nonisolated let identity: SummarizationEngineIdentity
    private let configuration: Configuration
    private let apiKey: @Sendable () -> String?
    private let isEnabled: @Sendable () -> Bool
    private let session: URLSession

    /// - Parameter apiKey: read on every request (from the Keychain in the app). May be nil for a
    ///   local server that needs no key, except for the Anthropic format.
    /// - Parameter isEnabled: read on every request, so switching server summaries off stops
    ///   uploads at once.
    public init(configuration: Configuration, session: URLSession = .shared,
                isEnabled: @escaping @Sendable () -> Bool = { true },
                apiKey: @escaping @Sendable () -> String?)
    {
        self.configuration = configuration
        self.session = session
        self.isEnabled = isEnabled
        self.apiKey = apiKey
        self.identity = SummarizationEngineIdentity(
            kind: .remoteAPI, modelID: configuration.model,
            revision: configuration.baseURL.host() ?? "server",
            quantization: "server",
            runtime: configuration.format == .anthropicMessages ? "Anthropic Messages API" : "OpenAI-compatible API")
    }

    // MARK: SummarizationEngine

    public func isAvailable() async -> Bool { await unavailabilityReason() == nil }

    public func unavailabilityReason() async -> String? {
        guard isEnabled() else { return "remote_disabled" }
        if configuration.format == .anthropicMessages, key == nil { return "remote_api_key_missing" }
        return nil
    }

    public func prewarm() async {}

    private var key: String? {
        guard let key = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        return key
    }

    // MARK: ConversationSummarizing

    public func recap(transcript: String, notes: [String]) async throws -> RecapDraft {
        let answer = try await generate(instructions: OpenModelRecapProtocol.recapInstructions,
                                        prompt: OpenModelRecapProtocol.recapMessage(transcript: transcript, notes: notes))
        guard let parsed = OpenModelRecapProtocol.parseRecap(answer) else { throw RecapError.modelFailure("remote_unreadable_answer") }
        return parsed.draft
    }

    public func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        let answer = try await generate(instructions: OpenModelRecapProtocol.updateInstructions,
                                        prompt: OpenModelRecapProtocol.updateMessage(previous: previous, newTranscript: newTranscript))
        guard var parsed = OpenModelRecapProtocol.parseRecap(answer, fallbackTitle: previous.title) else {
            throw RecapError.modelFailure("remote_unreadable_answer")
        }
        parsed.draft.title = previous.title
        parsed.draft.outdated = parsed.outdated
        return parsed.draft
    }

    public func rewrite(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        let answer = try await generate(instructions: OpenModelRecapProtocol.rewriteInstructions,
                                        prompt: OpenModelRecapProtocol.rewriteMessage(previous: previous, newTranscript: newTranscript))
        guard var parsed = OpenModelRecapProtocol.parseRecap(answer, fallbackTitle: previous.title) else {
            throw RecapError.modelFailure("remote_unreadable_answer")
        }
        parsed.draft.title = previous.title
        return parsed.draft
    }

    public func restate(_ statement: String) async throws -> String {
        let answer = try await generate(instructions: OpenModelRecapProtocol.restateInstructions, prompt: "Sentence:\n" + statement)
        guard let sentence = OpenModelRecapProtocol.parseSentence(answer) else { throw RecapError.modelFailure("remote_unreadable_answer") }
        return sentence
    }

    public func complete(lines: [String], targets: [Int]) async throws -> [Int: String] {
        guard !targets.isEmpty else { return [:] }
        let answer = try await generate(instructions: OpenModelRecapProtocol.completeInstructions,
                                        prompt: OpenModelRecapProtocol.completeMessage(lines: lines, targets: targets))
        guard let sentences = OpenModelRecapProtocol.parseCompletions(answer, targets: targets) else {
            throw RecapError.modelFailure("remote_unreadable_answer")
        }
        return sentences
    }

    public func evidence(for statements: [String], in lines: [String]) async throws -> [StatementEvidence]? {
        guard !statements.isEmpty else { return [] }
        let answer = try await generate(instructions: OpenModelRecapProtocol.verifyInstructions,
                                        prompt: OpenModelRecapProtocol.verifyMessage(statements: statements, lines: lines))
        return OpenModelRecapProtocol.parseVerdicts(answer, count: statements.count)
    }

    /// One short synthetic request, for the settings screen's "Test Connection". Sends no speech.
    public func testConnection() async -> String? {
        do {
            _ = try await generate(instructions: "Reply with the single word OK.", prompt: "Connection test.")
            return nil
        } catch RecapError.modelFailure(let code) {
            return code
        } catch {
            return "remote_" + String(describing: type(of: error))
        }
    }

    // MARK: HTTP

    private func generate(instructions: String, prompt: String) async throws -> String {
        if let reason = await unavailabilityReason() { throw RecapError.modelFailure(reason) }
        try Task.checkCancellation()
        try SummaryRequest.current?.check()
        let request = try Self.makeRequest(configuration: configuration, apiKey: key, instructions: instructions, prompt: prompt)
        let started = Date()
        SummaryRequest.current?.record(.generation)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw RecapError.modelFailure("remote_network_\(error.code.rawValue)")
        } catch {
            throw RecapError.modelFailure("remote_network_" + String(describing: type(of: error)))
        }
        try Task.checkCancellation()
        try SummaryRequest.current?.check()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw RecapError.modelFailure("remote_http_\(status)") }
        let text = try Self.parseText(from: data, format: configuration.format)
        SummaryRequest.current?.record(.generation, .completed, duration: Date().timeIntervalSince(started))
        return text
    }

    static func makeRequest(configuration: Configuration, apiKey: String?, instructions: String, prompt: String) throws -> URLRequest {
        var request = URLRequest(url: configuration.endpoint, timeoutInterval: configuration.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any]
        switch configuration.format {
        case .anthropicMessages:
            if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
            request.setValue(configuration.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            // Thinking stays at the model's default (adaptive); max_tokens leaves room for it.
            var anthropic: [String: Any] = [
                "model": configuration.model,
                "max_tokens": configuration.maxTokens,
                "system": instructions,
                "messages": [["role": "user", "content": prompt]],
                "output_config": ["effort": configuration.effort],
            ]
            if configuration.usesAnthropicFallbacks {
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                anthropic["fallbacks"] = "default"
            }
            body = anthropic
        case .openAICompatible:
            if let apiKey { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "authorization") }
            body = [
                "model": configuration.model,
                "max_tokens": configuration.maxTokens,
                "temperature": 0,
                "stream": false,
                "messages": [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
            ]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// The answer text. A refusal or a cut-off answer is a failure (by code), so the coordinator
    /// can use the on-device fallback.
    static func parseText(from data: Data, format: APIFormat) throws -> String {
        let text: String
        switch format {
        case .anthropicMessages:
            struct Block: Decodable { var type: String; var text: String? }
            struct Response: Decodable { var content: [Block]; var stop_reason: String? }
            guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
                throw RecapError.modelFailure("remote_unreadable_response")
            }
            switch response.stop_reason {
            case "refusal": throw RecapError.modelFailure("remote_refusal")
            case "max_tokens": throw RecapError.modelFailure("remote_max_tokens")
            default: break
            }
            text = response.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        case .openAICompatible:
            struct Message: Decodable { var content: String? }
            struct Choice: Decodable { var message: Message; var finish_reason: String? }
            struct Response: Decodable { var choices: [Choice] }
            guard let response = try? JSONDecoder().decode(Response.self, from: data), let choice = response.choices.first else {
                throw RecapError.modelFailure("remote_unreadable_response")
            }
            switch choice.finish_reason {
            case "length": throw RecapError.modelFailure("remote_max_tokens")
            case "content_filter": throw RecapError.modelFailure("remote_refusal")
            default: break
            }
            text = choice.message.content ?? ""
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RecapError.modelFailure("remote_empty_answer") }
        return text
    }
}
