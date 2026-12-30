import Foundation

/// Turns a recording folder into a transcript: transcribe both tracks, remove leakage, merge.
struct MeetingTranscriber: Sendable {
    var engine: any TranscriptionEngine = AppleSpeechEngine()

    func transcribe(_ folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let meFile = folder.appending(path: "me.caf"), themFile = folder.appending(path: "them.caf")
        for file in [meFile, themFile] where !FileManager.default.fileExists(atPath: file.path) {
            throw TranscriptionError("The audio file \(file.lastPathComponent) is missing.")
        }
        // `async let` starts both at once, like Promise.all.
        async let meWords = engine.transcribe(meFile) { progress($0 / 2) }
        async let themWords = engine.transcribe(themFile) { _ in }
        async let meLoudness = Loudness(file: meFile)
        async let themLoudness = Loudness(file: themFile)
        let (me, them) = try await (meWords, themWords)
        let cleaned = EchoRemover.clean(me: me, them: them, meLoudness: try await meLoudness, themLoudness: try await themLoudness)
        let transcript = Transcript(engine: engine.name, lines: Transcript.merge(me: cleaned, them: them))
        progress(1)
        return transcript
    }

    static func save(_ transcript: Transcript, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(transcript).write(to: folder.appending(path: "transcript.json"), options: .atomic)
        try Data(transcript.markdown.utf8).write(to: folder.appending(path: "transcript.md"), options: .atomic)
    }
}
