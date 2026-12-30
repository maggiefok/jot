import AppKit
import Foundation
import Testing
@testable import Jot

@MainActor @Suite(.serialized)
struct AudioCleanupTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "jot-test-\(UUID().uuidString)")
    let files = FileManager.default
    init() throws { try files.createDirectory(at: folder, withIntermediateDirectories: true) }

    @Test func pasteWorksWithoutAMenuBar() {
        // Needed for the API key field. Cmd-V is handled by the Edit menu, which exists even though a menu bar app never shows it.
        let actions = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.map(\.action) ?? []
        #expect(actions.contains(#selector(NSText.paste(_:))))
    }

    private func recording(lines: [Transcript.Line], notesText: String?) throws {
        for name in ["me.caf", "them.caf"] { try Data("audio".utf8).write(to: folder.appending(path: name)) }
        let transcript = Transcript(engine: "test", lines: lines)
        try JSONEncoder().encode(transcript).write(to: folder.appending(path: "transcript.json"))
        let file = folder.appending(path: "notes.md")
        if let notesText { try Data(notesText.utf8).write(to: file) }
        let record = MeetingJobs.NotesRecord(model: "test", notes: MeetingNotes(title: "T", summary: "S", keyPoints: [], decisions: [], actionItems: []), savedTo: file.path)
        try JSONEncoder().encode(record).write(to: folder.appending(path: "notes.json"))
    }
    private var audioLeft: Int { ["me.caf", "them.caf"].filter { files.fileExists(atPath: folder.appending(path: $0).path) }.count }
    private let line = Transcript.Line(speaker: .me, start: 0, end: 1, text: "Hello there.")

    @Test func deletesAudioOnceEverythingIsSaved() throws {
        try recording(lines: [line], notesText: "# T\n\n" + Transcript(engine: "test", lines: [line]).markdown)
        #expect(MeetingJobs.deleteAudio(in: folder) && audioLeft == 0)
        #expect(files.fileExists(atPath: folder.appending(path: "transcript.json").path))
    }
    @Test func keepsAudioIfTheNotesFileIsMissing() throws {
        try recording(lines: [line], notesText: nil)
        #expect(!MeetingJobs.deleteAudio(in: folder) && audioLeft == 2)
    }
    @Test func keepsAudioIfTheTranscriptIsNotInTheNotes() throws {
        try recording(lines: [line], notesText: "# T")
        #expect(!MeetingJobs.deleteAudio(in: folder) && audioLeft == 2)
    }
    @Test func keepsAudioIfNoSpeechWasFound() throws {
        try recording(lines: [], notesText: "# T")
        #expect(!MeetingJobs.deleteAudio(in: folder) && audioLeft == 2)
    }
    @Test func keepsAudioIfTheirWholeSideIsMissing() throws {
        try recording(lines: [line], notesText: "# T\n\n" + Transcript(engine: "test", lines: [line]).markdown)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let info = SessionInfo(startedAt: .now, systemAudio: .init(file: "them.caf", soundSeconds: 900, restarts: 0))
        try encoder.encode(info).write(to: folder.appending(path: "session.json"))
        #expect(!MeetingJobs.deleteAudio(in: folder) && audioLeft == 2)
    }
}
