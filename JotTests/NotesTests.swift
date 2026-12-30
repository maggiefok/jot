import Foundation
import Testing
@testable import Jot

/// Stands in for the Claude API, so tests need no key, network or money.
final class FakeClaude: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [(Int, String)] = []
    nonisolated(unsafe) static var requests: [(url: String, headers: [String: String], body: [String: Any])] = []

    static func client(_ replies: [(Int, String)]) -> ClaudeClient {
        Self.replies = replies
        requests = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeClaude.self]
        return ClaudeClient(apiKey: "test-key", model: ClaudeClient.defaultModel, session: URLSession(configuration: config), retryDelay: 0)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&chunk, maxLength: chunk.count), count > 0 { body.append(contentsOf: chunk[0..<count]) }
        }
        Self.requests.append((request.url!.absoluteString, request.allHTTPHeaderFields ?? [:], (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
        let (status, text) = Self.replies.isEmpty ? (500, "{}") : Self.replies.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func reply(_ text: String, stop: String = "end_turn") -> String {
    let json: [String: Any] = ["content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]], "stop_reason": stop]
    return String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)!
}

private let transcript = Transcript(engine: "test", lines: [
    .init(speaker: .them, start: 5, end: 8, text: "Can you send the draft by Friday?"),
    .init(speaker: .me, start: 9, end: 11, text: "Yes, I'll send it."),
])
private let answer = """
    {"title":"Draft: review/plan","summary":"We agreed on the draft.","keyPoints":["The draft is due."],
     "decisions":[{"decision":"Ship it","unclear":"Only tentative","time":"99:99"}],
     "actionItems":[{"task":"Send the draft.","owner":"Me","due":"Friday","unclear":null,"time":"00:09"},
                    {"task":"Book a room.","owner":"Them","due":"","unclear":null,"time":null}]}
    """

@Suite(.serialized) struct NotesTests {
    @Test func sendsTheRightRequestAndReadsTheNotes() async throws {
        let notes = try await ClaudeNotesWriter(client: FakeClaude.client([(200, reply(answer))])).write(transcript: transcript, date: .now)
        let request = try #require(FakeClaude.requests.first)
        #expect(request.url == "https://api.anthropic.com/v1/messages")
        #expect(request.headers["x-api-key"] == "test-key")
        #expect(request.body["model"] as? String == "claude-sonnet-5-6")
        let prompt = ((request.body["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? ""
        #expect(prompt.contains("[00:09] Me: Yes, I'll send it."))
        #expect(notes.actionItems[0] == .init(task: "Send the draft.", owner: "Me", due: "Friday", unclear: nil, time: "00:09"))
    }

    @Test func dropsOwnersDatesAndTimesThatWereNotStated() async throws {
        let notes = try await ClaudeNotesWriter(client: FakeClaude.client([(200, reply(answer))])).write(transcript: transcript, date: .now)
        #expect(notes.decisions[0].time == nil && notes.decisions[0].unclear == "Only tentative")
        #expect(notes.actionItems[1].owner == nil && notes.actionItems[1].due == nil)
    }

    @Test func retriesWhenClaudeIsBusy() async throws {
        let client = FakeClaude.client([(529, "{}"), (429, "{}"), (200, reply("{}"))])
        _ = try await client.json(system: "", prompt: "", schema: [:])
        #expect(FakeClaude.requests.count == 3)
    }

    @Test func badKeyIsExplainedAndNotRetried() async {
        let client = FakeClaude.client([(401, #"{"error":{"message":"invalid x-api-key"}}"#)])
        await #expect(throws: NotesError("Claude didn't accept your API key. Check it and paste it again.")) { try await client.check() }
        #expect(FakeClaude.requests.count == 1)
    }

    @Test func schemaFailureIsTriedOnceMore() async throws {
        let client = FakeClaude.client([(200, reply("", stop: "schema_enforcement_failed")), (200, reply("{}"))])
        #expect(try await client.json(system: "", prompt: "", schema: [:]) == Data("{}".utf8))
    }

    @Test func cutOffReplyIsAnError() async {
        let client = FakeClaude.client([(200, reply("{\"title\":", stop: "max_tokens"))])
        await #expect(throws: NotesError.self) { try await client.json(system: "", prompt: "", schema: [:]) }
    }

    @Test func savesReadableMarkdownWithoutReplacingFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = ClaudeNotesWriter.verified(try JSONDecoder().decode(MeetingNotes.self, from: Data(answer.utf8)), against: transcript)
        let start = Date(timeIntervalSince1970: 1_798_570_000)
        let text = NotesFile.markdown(notes: notes, transcript: transcript, start: start, end: start.addingTimeInterval(1800))
        #expect(text.contains("- [ ] Send the draft. **Owner:** Me. **Due:** Friday. [00:09]"))
        #expect(text.contains("- [ ] Book a room. **Owner:** not stated. **Due:** not stated."))
        #expect(text.contains("- Ship it **Unclear:** Only tentative"))
        #expect(text.contains("30 min") && text.contains("**Me** [00:09] Yes, I'll send it."))
        let first = try NotesFile.save(text, title: notes.title, date: start, in: folder)
        let second = try NotesFile.save(text, title: notes.title, date: start, in: folder)
        #expect(first.lastPathComponent.hasSuffix(" Draft review plan.md"))
        #expect(second.lastPathComponent.hasSuffix(" Draft review plan 2.md"))
    }
}
