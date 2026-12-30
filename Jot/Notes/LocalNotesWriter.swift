import Foundation
import os

private let log = Logger(subsystem: "local.jot.app", category: "notes")

/// Writes notes on this Mac with Liquid AI's LFM2-2.6B-Transcript, a small model made for meeting summaries.
///
/// It works best with one narrow question at a time, in the exact layout it was trained on. It also makes
/// things up now and then, so it must quote the transcript for every decision and action item, and
/// EvidenceChecker tests each one against what was really said. Long meetings are read in sections.
struct LocalNotesWriter: Sendable {
    static let model = "jot-lfm2"
    let name = "LFM2-2.6B-Transcript"
    var ollama = Ollama()

    private static let system = "You are an expert meeting analyst. Analyze the transcript carefully and provide clear, accurate information based on the content."

    /// `progress` receives 0...1.
    func write(transcript: Transcript, date: Date, progress: @escaping @Sendable (Double) -> Void) async throws -> MeetingNotes {
        try await ollama.start()
        do {
            let notes = try await answer(transcript, date, progress)
            await ollama.stop()
            return notes
        } catch {
            await ollama.stop()
            throw error
        }
    }

    private func answer(_ transcript: Transcript, _ date: Date, _ progress: @Sendable (Double) -> Void) async throws -> MeetingNotes {
        let sections = Self.sections(transcript)
        let steps = Double(sections.count * 3 + 2)
        var done = 0.0
        func step() { done += 1; progress(done / steps) }

        let pointsEach = sections.count == 1 ? 8 : max(3, 12 / sections.count)
        var summary: [String] = [], points: [String] = [], decisions: [MeetingNotes.Decision] = [], actions: [MeetingNotes.ActionItem] = []

        for section in sections {
            let meeting = Self.layout(section, date: date)
            let sectionPoints: [String] = try await list("List the key points of this meeting, one short sentence each, no more than \(pointsEach).", about: meeting, item: Self.text, limit: pointsEach)
            points += sectionPoints.map(Self.plain).filter(Self.isUseful)
            if sections.count > 1 {
                // One sentence per part. Asked to sum up the whole hour, the model only describes the start.
                summary.append(Self.plain(try await ask("Summarize this part of a meeting in one short sentence of at most 25 words. Reply with the sentence only.",
                                                        about: "----------\n" + sectionPoints.joined(separator: "\n"), maxTokens: 200)))
            }
            step()
            let checker = EvidenceChecker(transcript: section)
            decisions += checker.check(try await list("""
                List the key decisions that were made during this meeting. Focus on concrete decisions that people agreed on. Leave out \
                suggestions, open questions, tasks and anything put off until later. For each one, copy the exact sentence from the \
                transcript that shows it into "quote".
                """, about: meeting, item: Self.object(["quote", "decision"]), limit: 6) as [EvidenceChecker.ClaimedDecision])
            step()
            actions += checker.check(try await list("""
                List the specific action items that were assigned during this meeting: things a person said they would do or was asked to do. \
                For each one, copy the exact sentence from the transcript that shows it into "quote". Put who is responsible in "owner" and \
                the deadline in "due". If nobody was named as responsible, write "not stated" for the owner. If no deadline was given, write \
                "not stated" for due. Leave out topics that are only waiting or undecided.
                """, about: meeting, item: Self.object(["quote", "task", "owner", "due"]), limit: 8) as [EvidenceChecker.ClaimedAction])
            step()
        }
        if sections.count == 1 {
            summary = try await list("Provide a brief executive summary (2-3 sentences) of the key outcomes and decisions from this meeting, one sentence per item.",
                                     about: Self.layout(transcript, date: date), item: Self.text, limit: 3).map(Self.plain)
        }
        step()
        let title = try await ask("Write a title for this meeting in 3 to 8 words. Name the main subject. Reply with the title only.", about: summary.joined(separator: " "), maxTokens: 60)
        step()
        let whole = EvidenceChecker(transcript: transcript)
        func tidy(_ text: String) -> String { whole.withoutInventedYears(Self.naturalSpeaker(text)) }
        return MeetingNotes(
            title: tidy(Self.cleanTitle(title)), summary: tidy(summary.joined(separator: " ")), keyPoints: points.map(tidy),
            decisions: EvidenceChecker.withoutRepeats(decisions, by: \.decision).map { var item = $0; item.decision = tidy(item.decision); return item },
            actionItems: EvidenceChecker.withoutRepeats(actions, by: \.task).map { var item = $0; item.task = tidy(item.task); return item })
    }

    // MARK: - Asking

    private struct Items<Item: Decodable>: Decodable { let items: [Item] }
    private static let text = #"{"type":"string"}"#

    /// A JSON schema for an object whose fields are all text.
    private static func object(_ keys: [String]) -> String {
        #"{"type":"object","properties":{"# + keys.map { "\"\($0)\":\(text)" }.joined(separator: ",") + #"},"required":["# + keys.map { "\"\($0)\"" }.joined(separator: ",") + "]}"
    }

    private func ask(_ question: String, about meeting: String, maxTokens: Int) async throws -> String {
        try await attempt(question + "\n\n" + meeting, maxTokens: maxTokens, format: nil) { reply in
            guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NotesError("The model gave an empty answer.", canRetry: true) }
            return reply
        }
    }

    private func list<T: Decodable>(_ question: String, about meeting: String, item: String, limit: Int) async throws -> [T] {
        let format = #"{"type":"object","properties":{"items":{"type":"array","maxItems":\#(limit),"items":\#(item)}},"required":["items"]}"#
        return try await attempt(question + " Answer in JSON.\n\n" + meeting, maxTokens: 2_000, format: Data(format.utf8)) { reply in
            guard let decoded = try? JSONDecoder().decode(Items<T>.self, from: Data(reply.utf8)) else {
                throw NotesError("The model's notes weren't in the expected format.", canRetry: true)
            }
            return decoded.items
        }
    }

    /// Tries up to three times. The seed changes each time, because the same seed gives the same bad answer.
    private func attempt<T>(_ prompt: String, maxTokens: Int, format: Data?, read: (String) throws -> T) async throws -> T {
        // About 3 characters per token is a safe overestimate for English.
        // Staying at one size where possible matters, because Ollama reloads the model when it changes.
        let context = max(8_192, ((prompt.count / 3 + maxTokens + 600) / 4_096 + 1) * 4_096)
        var seed = 1
        while true {
            do {
                return try read(try await ollama.chat(model: Self.model, system: Self.system, prompt: prompt, contextTokens: context, maxTokens: maxTokens, format: format, seed: seed))
            } catch let error as NotesError where error.canRetry && seed < 3 {
                log.error("Asking the notes model again: \(error.localizedDescription, privacy: .public)")
                seed += 1
                try await ollama.start()    // brings it back if it crashed
            }
        }
    }

    // MARK: - Preparing and tidying text

    /// Splits a long meeting into parts of about 10 minutes. Given an hour at once, the model skips most of it.
    /// Each part repeats the last two lines of the one before, so a question and its answer stay together.
    static func sections(_ transcript: Transcript, wordsEach: Int = 1_500) -> [Transcript] {
        let counts = transcript.lines.map { $0.text.split(separator: " ").count }
        let total = counts.reduce(0, +)
        let parts = max(1, Int((Double(total) / Double(wordsEach)).rounded(.up)))
        guard parts > 1 else { return [transcript] }
        var result: [Transcript] = [], start = 0, words = 0
        for i in transcript.lines.indices {
            words += counts[i]
            if words >= total * (result.count + 1) / parts || i == transcript.lines.count - 1 {
                result.append(Transcript(engine: transcript.engine, lines: Array(transcript.lines[max(0, start - 2)...i])))
                start = i + 1
            }
        }
        return result
    }

    /// The header, dashed line and bold speaker names are the layout the model was trained on.
    static func layout(_ transcript: Transcript, date: Date) -> String {
        let minutes = max(1, Int((((transcript.lines.last?.end ?? 0) - (transcript.lines.first?.start ?? 0)) / 60).rounded()))
        return """
            Date: \(date.formatted(date: .complete, time: .omitted))
            Time: \(date.formatted(date: .omitted, time: .shortened))
            Duration: \(minutes) minutes
            Participants: Me, Them
            ----------
            \(transcript.lines.map { "**\($0.speaker.rawValue)**: \($0.text)" }.joined(separator: "\n"))
            """
    }

    /// Removes headings and bold marks, which the model likes to add.
    static func plain(_ text: String) -> String {
        text.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " ").replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The model uses the label as a name: "Them struggled with..."
    static func naturalSpeaker(_ text: String) -> String {
        text.replacing(/(^|[.!?] )['"]?Them\b['"]?/) { $0.1 + "The other side" }.replacing(/['"]?\bThem\b['"]?/, with: "the other side")
    }

    /// Drops filler such as "The meeting lasted nine minutes."
    static func isUseful(_ point: String) -> Bool {
        let filler = ["participants are", "participants were", "participants include", "no further d", "Them and Them"]
        return !point.isEmpty && !filler.contains { point.localizedCaseInsensitiveContains($0) } && point.range(of: #"^the meeting (was|took place|duration|lasted|concluded|ended|began|started)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
    }

    static func cleanTitle(_ text: String) -> String {
        let line = text.split(separator: "\n").first.map(String.init) ?? ""
        let title = line.trimmingCharacters(in: CharacterSet(charactersIn: "#*\"'“”. ").union(.whitespaces))
            .replacingOccurrences(of: "**", with: "")
        let words = title.split(separator: " ")
        return words.isEmpty ? "Meeting" : words.prefix(10).joined(separator: " ")
    }
}
