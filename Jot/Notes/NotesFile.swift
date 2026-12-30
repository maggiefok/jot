import Foundation

/// Builds and saves the Markdown file for one meeting.
enum NotesFile {
    static let defaultFolder = URL.documentsDirectory.appending(path: "Jot")
    static var folder: URL {
        UserDefaults.standard.string(forKey: SettingKey.notesFolder).map { URL(filePath: $0) } ?? defaultFolder
    }

    static func markdown(notes: MeetingNotes, transcript: Transcript, start: Date, end: Date?) -> String {
        var when = start.formatted(date: .complete, time: .shortened)
        if let end { when += ", \(max(1, Int((end.timeIntervalSince(start) / 60).rounded()))) min" }
        func bullets(_ items: [String]) -> String { items.isEmpty ? "None recorded." : items.map { "- \($0)" }.joined(separator: "\n") }
        func suffix(_ unclear: String?, _ time: String?) -> String {
            (unclear.map { " **Unclear:** \($0)" } ?? "") + (time.map { " [\($0)]" } ?? "")
        }
        let decisions = notes.decisions.map { $0.decision + suffix($0.unclear, $0.time) }
        let actions = notes.actionItems.map {
            "[ ] \($0.task) **Owner:** \($0.owner ?? "not stated"). **Due:** \($0.due ?? "not stated")." + suffix($0.unclear, $0.time)
        }
        return """
            # \(notes.title)

            \(when)

            ## Summary

            \(notes.summary)

            ## Key points

            \(bullets(notes.keyPoints))

            ## Decisions

            \(bullets(decisions))

            ## Action items

            \(bullets(actions))

            ## Transcript

            \(transcript.markdown)
            """
    }

    /// Saves as "2026-12-29 Title.md". Never replaces an existing file, in case it has been edited.
    static func save(_ markdown: String, title: String, date: Date, in folder: URL = NotesFile.folder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = date.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let name = "\(day) \(safe(title))"
        var file = folder.appending(path: name + ".md")
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appending(path: "\(name) \(number).md")
            number += 1
        }
        try Data(markdown.utf8).write(to: file, options: .atomic)
        return file
    }

    static func safe(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines))
            .joined(separator: " ").split(separator: " ").joined(separator: " ")
        let short = String(cleaned.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return short.isEmpty ? "Meeting" : short
    }
}
