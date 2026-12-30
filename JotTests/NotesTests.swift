import Foundation
import Testing
@testable import Jot

private let transcript = Transcript(engine: "test", lines: [
    .init(speaker: .them, start: 5, end: 8, text: "Can you send the draft by Friday?"),
    .init(speaker: .me, start: 9, end: 11, text: "Yes, I'll send it."),
])
private let notes = MeetingNotes(
    title: "Draft: review/plan", summary: "We agreed on the draft.", keyPoints: ["The draft is due."],
    decisions: [.init(decision: "Ship it", unclear: "Only tentative")],
    actionItems: [.init(task: "Send the draft.", owner: "Me", due: "Friday", time: "00:09"), .init(task: "Book a room.")])

struct NotesTests {
    @Test func savesReadableMarkdownWithoutReplacingFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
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
