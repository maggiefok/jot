import Foundation

/// Talks to the Claude API over HTTPS. Anthropic has no official Swift SDK, so this is a plain JSON request.
struct ClaudeClient: Sendable {
    static let defaultModel = "claude-sonnet-5-6"
    /// Editable in settings (step 4).
    static var model: String {
        let name = (UserDefaults.standard.string(forKey: SettingKey.claudeModel) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultModel : name
    }

    let apiKey: String
    var model = ClaudeClient.model
    var session = ClaudeClient.privateSession
    var retryDelay = 2.0

    private static let base = URL(string: "https://api.anthropic.com/v1/")!

    /// "Ephemeral" means nothing sent or received is cached on disk.
    private static let privateSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 600      // a long meeting can take a few minutes
        return URLSession(configuration: config)
    }()

    /// Sends one prompt and returns JSON that follows `schema`.
    func json(system: String, prompt: String, schema: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "max_tokens": 16_000,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
            "output_config": ["effort": "medium", "format": ["type": "json_schema", "schema": schema]],
        ])
        for attempt in 0... {
            let reply = try JSONDecoder().decode(Reply.self, from: try await send("messages", body: body))
            switch reply.stop_reason {
            case "end_turn":
                // Thinking blocks can come first; the answer is the last text block.
                guard let text = reply.content.last(where: { $0.type == "text" })?.text else { throw NotesError("Claude sent an empty reply.") }
                return Data(text.utf8)
            case "schema_enforcement_failed" where attempt == 0:
                continue
            case "max_tokens":
                throw NotesError("Claude's reply was cut off because it got too long.")
            case "refusal":
                throw NotesError("Claude declined to summarize this meeting.")
            default:
                throw NotesError("Claude couldn't produce notes in the right format.")
            }
        }
        fatalError("unreachable")
    }

    /// Checks the key and model name. This request is free.
    func check() async throws {
        _ = try await send("models/\(model)", body: nil)
    }

    private struct Reply: Decodable {
        struct Block: Decodable { let type: String; let text: String? }
        let content: [Block]
        let stop_reason: String?
    }

    private struct Failure: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    /// Sends a request, trying again up to twice when the problem is likely to pass.
    private func send(_ path: String, body: Data?) async throws -> Data {
        var request = URLRequest(url: Self.base.appending(path: path))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var attempt = 0
        while true {
            attempt += 1
            let data: Data, response: HTTPURLResponse
            do {
                let (received, raw) = try await session.data(for: request)
                guard let http = raw as? HTTPURLResponse else { throw NotesError("Unexpected reply from Claude.") }
                (data, response) = (received, http)
            } catch let error as URLError {
                if attempt < 3, [.networkConnectionLost, .cannotConnectToHost].contains(error.code) {
                    try await Task.sleep(for: .seconds(retryDelay * Double(attempt)))
                    continue
                }
                throw NotesError("Couldn't reach Claude: \(error.localizedDescription)")
            }
            if response.statusCode == 200 { return data }
            if attempt < 3, response.statusCode == 429 || response.statusCode >= 500 {
                let wait = response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? retryDelay * Double(attempt)
                if wait <= 30 { try await Task.sleep(for: .seconds(wait)); continue }
            }
            let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message
            throw NotesError(Self.explain(response.statusCode, detail))
        }
    }

    private static func explain(_ status: Int, _ detail: String?) -> String {
        switch status {
        case 401: "Claude didn't accept your API key. Check it and paste it again."
        case 402: "Your Claude Console account has a billing problem. Check its credits."
        case 404: "Claude doesn't recognize the model name."
        case 413: "This transcript is too long to send."
        case 429: "You've hit a Claude usage limit. Try again later."
        case 500...: "Claude is having trouble right now. Try again in a few minutes."
        default: "Claude returned an error (\(status)): \(detail ?? "no details")"
        }
    }
}
