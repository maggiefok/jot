import Foundation
import Observation
import os

private let log = Logger(subsystem: "local.jot.app", category: "jobs")

/// Takes finished recordings through transcribe -> summarize -> save, one at a time.
///
/// Each stage leaves a file in the recording's folder (transcript.json, then notes.json), so a retry
/// carries on from where it failed and never pays for the same summary twice.
@MainActor @Observable
final class MeetingJobs {
    static let shared = MeetingJobs()

    enum Stage { case transcribing, summarizing }

    /// Saved as notes.json. `savedTo` is set once the Markdown file exists.
    struct NotesRecord: Codable, Sendable {
        var model: String
        var notes: MeetingNotes
        var savedTo: String?
    }

    struct Waiting: Identifiable, Equatable {
        let folder: URL
        let startedAt: Date
        let hasTranscript: Bool
        var id: String { folder.lastPathComponent }
    }

    private(set) var waiting: [Waiting] = []
    private(set) var current: URL?
    private(set) var stage = Stage.transcribing
    private(set) var progress = 0.0
    private(set) var latestNotes: URL?
    private(set) var latestTranscript: URL?
    private(set) var message: String?       // neutral news, such as an empty recording
    private(set) var problem: String?
    /// Dismisses the warning. The recording stays in the list.
    func clearProblem() { problem = nil }
    private(set) var hasKey = APIKeyStore.exists

    @ObservationIgnored private var queue: [URL] = []

    /// Lists recordings without a finished Markdown file, newest first, leaving out the one being recorded.
    func refresh() {
        hasKey = APIKeyStore.exists
        let folders = (try? FileManager.default.contentsOfDirectory(at: Recorder.recordingsFolder, includingPropertiesForKeys: nil)) ?? []
        waiting = folders.compactMap { folder in
            guard folder.lastPathComponent != Recorder.shared.activeFolder?.lastPathComponent,
                  let info = Self.info(for: folder) else { return nil }
            if let record: NotesRecord = Self.load("notes.json", in: folder), record.savedTo != nil { return nil }
            let transcript: Transcript? = Self.load("transcript.json", in: folder)
            if let transcript, transcript.lines.isEmpty { return nil }
            return Waiting(folder: folder, startedAt: info.startedAt, hasTranscript: transcript != nil)
        }.sorted { $0.startedAt > $1.startedAt }
    }

    func process(_ folder: URL) {
        if folder != current, !queue.contains(folder) { queue.append(folder) }
        guard current == nil else { return }
        Task { await run() }
    }

    /// Checks the key with Claude, then stores it in Keychain.
    func saveKey(_ text: String) async -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await ClaudeClient(apiKey: key).check()
            try APIKeyStore.save(key)
            hasKey = true
            problem = nil
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func run() async {
        guard current == nil else { return }
        problem = nil
        message = nil
        // Keeps the Mac from dozing off halfway through, as it would after a minute without use.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Writing meeting notes")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        while !queue.isEmpty {
            let folder = queue.removeFirst()
            current = folder
            do {
                try await process(contentsOf: folder)
            } catch {
                log.error("\(self.stage == .transcribing ? "Transcription" : "Notes", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                problem = error.localizedDescription + (stage == .transcribing ? " Your audio is safe." : " Your transcript is safe.")
            }
            current = nil
            refresh()
        }
    }

    private func process(contentsOf folder: URL) async throws {
        guard let info = Self.info(for: folder) else { throw NotesError("This recording's details can't be read.") }

        stage = .transcribing
        progress = 0
        let transcript: Transcript
        if let saved: Transcript = Self.load("transcript.json", in: folder) {
            transcript = saved
        } else {
            transcript = try await MeetingTranscriber().transcribe(folder) { value in
                Task { @MainActor in
                    if self.current == folder, self.stage == .transcribing { self.progress = max(self.progress, value) }
                }
            }
            try MeetingTranscriber.save(transcript, in: folder)
        }
        guard !transcript.lines.isEmpty else {
            message = "No speech found in that recording."
            return
        }
        latestTranscript = folder.appending(path: "transcript.md")
        latestNotes = nil

        stage = .summarizing
        var record: NotesRecord
        if let saved: NotesRecord = Self.load("notes.json", in: folder) {
            record = saved
        } else {
            let engine: any NotesEngine
            switch NotesEngineChoice.current {
            case .local:
                engine = LocalNotesWriter()
            case .claude:
                guard let key = APIKeyStore.read() else {
                    hasKey = false
                    throw NotesError("Add your Claude API key first.")
                }
                engine = ClaudeNotesWriter(client: ClaudeClient(apiKey: key))
            }
            progress = 0
            let notes = try await engine.write(transcript: transcript, date: info.startedAt) { value in
                Task { @MainActor in
                    if self.current == folder, self.stage == .summarizing { self.progress = max(self.progress, value) }
                }
            }
            record = NotesRecord(model: engine.name, notes: notes)
            try Self.save(record, "notes.json", in: folder)
        }
        let markdown = NotesFile.markdown(notes: record.notes, transcript: transcript, start: info.startedAt, end: info.endedAt)
        let file: URL
        do {
            // Off the main thread: the first save can wait on macOS asking for access to Documents.
            let title = record.notes.title
            file = try await Task.detached { try NotesFile.save(markdown, title: title, date: info.startedAt) }.value
        } catch {
            throw NotesError("Couldn't save the notes file: \(error.localizedDescription)")
        }
        record.savedTo = file.path
        try Self.save(record, "notes.json", in: folder)
        latestNotes = file
        if !UserDefaults.standard.bool(forKey: SettingKey.keepAudio) {
            if !Self.deleteAudio(in: folder) { message = "Notes saved. The audio was kept, because the transcript may be missing something." }
        }
    }

    /// session.json, or the folder's own date if that file is damaged, so the recording can't vanish from the list.
    static func info(for folder: URL) -> SessionInfo? {
        if let info: SessionInfo = load("session.json", in: folder) { return info }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "me.caf").path),
              let created = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate else { return nil }
        return SessionInfo(startedAt: created)
    }

    /// Deletes the two audio files, but only if the transcript and the notes file can both be read back from disk.
    /// A recording where no speech was found keeps its audio, since that may mean something went wrong.
    @discardableResult
    static func deleteAudio(in folder: URL) -> Bool {
        guard let transcript: Transcript = load("transcript.json", in: folder), !transcript.lines.isEmpty,
              let record: NotesRecord = load("notes.json", in: folder), let path = record.savedTo,
              let notes = try? String(contentsOf: URL(filePath: path), encoding: .utf8), notes.contains(transcript.markdown) else {
            log.error("Kept the audio: the saved transcript or notes couldn't be confirmed")
            return false
        }
        // A minute of call sound without one word of theirs suggests the transcription went wrong.
        if let info: SessionInfo = load("session.json", in: folder), info.systemAudio?.soundSeconds ?? 0 > 60, !transcript.lines.contains(where: { $0.speaker == .them }) {
            log.error("Kept the audio: Them had sound but no words")
            return false
        }
        for name in ["me.caf", "them.caf"] { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        return true
    }

    private static func load<T: Decodable>(_ name: String, in folder: URL) -> T? {
        guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ name: String, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: folder.appending(path: name), options: .atomic)
    }
}
