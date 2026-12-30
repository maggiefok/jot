import Foundation
import os

/// Runs language models on this Mac through Ollama, a free background program.
///
/// If Ollama isn't running, this starts it for the job and stops it afterwards, so it isn't using
/// memory between meetings. It only ever talks to 127.0.0.1, which is this Mac.
actor Ollama {
    /// Where Homebrew puts it, then where Ollama's own installer does.
    static let program = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].map { URL(filePath: $0) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    private static let base = URL(string: "http://127.0.0.1:11434/api/")!

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 900
        return URLSession(configuration: config)
    }()
    private var process: Process?
    /// The one this app started, kept where quitting can reach it.
    private static let started = OSAllocatedUnfairLock<Process?>(uncheckedState: nil)

    /// For quitting the app: otherwise Ollama would keep running on its own.
    nonisolated static func stopNow() {
        started.withLockUnchecked { $0?.terminate(); $0 = nil }
    }

    func start() async throws {
        if await isRunning() { return }
        guard let program = Self.program else {
            throw NotesError("Ollama isn't installed, so notes can't be written on this Mac.")
        }
        let process = Process()
        process.executableURL = program
        process.arguments = ["serve"]
        process.environment = ProcessInfo.processInfo.environment.merging(["OLLAMA_HOST": "127.0.0.1:11434"]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        Self.started.withLockUnchecked { $0 = process }
        for _ in 0..<60 {
            try await Task.sleep(for: .seconds(0.25))
            if await isRunning() { return }
        }
        stop()
        throw NotesError("Ollama didn't start.")
    }

    /// Stops Ollama only if this app started it.
    func stop() {
        guard process != nil else { return }
        Self.stopNow()
        process = nil
    }

    /// `format` is a JSON schema the answer must follow. It is passed as data because Swift won't let
    /// a loose dictionary cross between threads.
    func chat(model: String, system: String, prompt: String, contextTokens: Int, maxTokens: Int, format: Data?, seed: Int = 1) async throws -> String {
        var body: [String: Any] = [
            "model": model, "stream": false, "keep_alive": "1m",
            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
            // The model's makers recommend temperature 0.3. A fixed seed makes a retry repeatable.
            "options": ["temperature": 0.3, "seed": seed, "num_ctx": contextTokens, "num_predict": maxTokens],
        ]
        if let format { body["format"] = try JSONSerialization.jsonObject(with: format) }
        var request = URLRequest(url: Self.base.appending(path: "chat"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch is URLError {
            throw NotesError("The notes model stopped unexpectedly.", canRetry: true)
        }
        struct Reply: Decodable { struct Message: Decodable { let content: String }; let message: Message; let done_reason: String? }
        struct Failure: Decodable { let error: String }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            if reply.done_reason == "length" { throw NotesError("The model's answer was cut off.", canRetry: true) }
            return reply.message.content
        case 404:
            throw NotesError("The LFM2 model isn't installed in Ollama. The setup steps are in README.md.")
        default:
            throw NotesError("Ollama reported a problem: \((try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "no details")", canRetry: true)
        }
    }

    private func isRunning() async -> Bool {
        var request = URLRequest(url: Self.base.appending(path: "version"))
        request.timeoutInterval = 1
        return ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode == 200
    }
}
