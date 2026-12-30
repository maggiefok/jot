import Foundation

/// Tests what the local model claims against the transcript. The rule is: when the words aren't there, don't state it.
struct EvidenceChecker {
    struct ClaimedDecision: Decodable, Equatable { var quote: String; var decision: String }
    struct ClaimedAction: Decodable, Equatable { var quote: String; var task: String; var owner: String; var due: String }

    let transcript: Transcript

    func check(_ claims: [ClaimedAction]) -> [MeetingNotes.ActionItem] {
        var result: [MeetingNotes.ActionItem] = []
        for claim in claims {
            guard !claim.task.isEmpty, !Self.contains(claim.task, ["no action", "not a clear action"]) else { continue }
            var item = MeetingNotes.ActionItem(task: claim.task)
            switch find(claim.quote) {
            case nil:
                item.unclear = "No matching words found in the transcript, so check this one."
            case let index?:
                let sentence = said(claim.quote, at: index)
                if Self.contains(sentence, ["waiting on", "nothing to do", "leave that open", "leave it open"]) { continue }
                item.time = Transcript.clock(transcript.lines[index].start)
                item.due = Self.stated(claim.due, in: nearby(index)) ?? Self.deadline(in: sentence)
                (item.owner, item.unclear) = owner(claim.owner, sentence: sentence, at: index)
                // The model may have quoted the sentence next to the one that names the person.
                if item.owner == nil, let closer = sentenceAbout(claim.task, at: index), let name = Self.volunteered(in: closer) {
                    (item.owner, item.unclear) = (name, nil)
                    item.due = item.due ?? Self.deadline(in: closer)
                }
            }
            result.append(item)
        }
        return Self.withoutRepeats(result, by: \.task)
    }

    func check(_ claims: [ClaimedDecision]) -> [MeetingNotes.Decision] {
        var result: [MeetingNotes.Decision] = []
        for claim in claims where !claim.decision.isEmpty {
            // Putting something off isn't a decision, though the model likes to list it as one.
            if Self.contains(claim.decision, ["pending", "undecided", "defer", "postpone the decision", "to be determined", "no action"]) { continue }
            var item = MeetingNotes.Decision(decision: claim.decision)
            switch find(claim.quote) {
            case nil:
                item.unclear = "No matching words found in the transcript, so check this one."
            case let index?:
                let sentence = said(claim.quote, at: index)
                // "I'll send it" and "someone should" are tasks, not decisions.
                if Self.isPromise(sentence) || Self.contains(sentence, ["someone should", "somebody should", "waiting on", "leave that open", "leave it open"]) { continue }
                item.time = Transcript.clock(transcript.lines[index].start)
                let hedged = Self.contains(sentence, ["maybe", "not sure", "might", "could", "?"])
                    || Self.contains(claim.decision, ["explore", "consider"])
                let reply = index + 1 < transcript.lines.count ? Self.words(transcript.lines[index + 1].text).prefix(5).joined(separator: " ") : ""
                let agreed = Self.contains(sentence, ["agree", "let's", "decided", "we'll", "we will", "going with", "approved", "settled"])
                    || Self.contains(reply, ["agree", "sounds good", "deal", "perfect", "yes", "yep", "absolutely", "works for me", "let's do"])
                if hedged || !agreed { item.unclear = "Discussed, but it may not have been firmly agreed." }
            }
            result.append(item)
        }
        return Self.withoutRepeats(result, by: \.decision)
    }

    // MARK: - Owners

    private func owner(_ claimed: String, sentence: String, at index: Int) -> (owner: String?, unclear: String?) {
        let speaker = transcript.lines[index].speaker
        if Self.isPromise(sentence, firstPersonOnly: true) {
            return speaker == .me ? ("Me", nil) : (nil, "Someone else on the call said they would do this.")
        }
        // "Can you send it?" followed by a yes from the other side.
        if Self.contains(sentence, ["can you", "could you", "would you", "will you", "please"]), index + 1 < transcript.lines.count,
           transcript.lines[index + 1].speaker != speaker {
            let opening = Self.words(transcript.lines[index + 1].text).prefix(6)
            if opening.contains(where: ["yes", "yeah", "yep", "sure", "ok", "okay", "absolutely", "definitely", "will"].contains) {
                return speaker == .them ? ("Me", nil) : (nil, "Someone else on the call agreed to do this.")
            }
        }
        if let name = Self.named(claimed, in: sentence) ?? Self.volunteered(in: sentence) { return (name, nil) }
        let commits = Self.contains(sentence, ["will", "should", "need", "have to", "has to", "going to", "let's", "can you", "could you", "please", "must", "'ll", "make sure"])
        return (nil, commits ? nil : "Mentioned, but nobody clearly took it on.")
    }

    /// "Dana will update the calendar" names Dana, even if the model missed it.
    private static func volunteered(in text: String) -> String? {
        let names = text.matches(of: /\b([A-Z][a-z]+) (?:will|is going to)\b/).map { String($0.1) }
            .filter { !["We", "It", "That", "This", "They", "You", "There", "He", "She", "Someone", "Somebody", "Everyone", "Nobody", "Who", "What", "Which", "And", "Then"].contains($0) }
        return Set(names).count == 1 ? names[0] : nil
    }

    /// "by Thursday", said in the same sentence as the task.
    private static func deadline(in text: String) -> String? {
        let days = /\bby ((?:next |this )?(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)|tomorrow|tonight|next week|(?:the )?end of (?:the |this |next )?(?:day|week|month|quarter|year))\b/.ignoresCase()
        let found = Set(text.matches(of: days).map { String($0.1) })
        return found.count == 1 ? found.first : nil
    }

    /// The model sometimes adds a year to a date when only the day and month were said.
    func withoutInventedYears(_ text: String) -> String {
        let said = Set(transcript.lines.map(\.text).flatMap(Self.words))
        let date = /((?:January|February|March|April|May|June|July|August|September|October|November|December)(?: \d{1,2}(?:st|nd|rd|th)?)?),? (20\d\d)\b/
        return text.replacing(date) { said.contains(String($0.2)) ? String($0.0) : String($0.1) }
    }

    /// Keeps a person's name only if the name is in the text.
    private static func named(_ name: String, in text: String) -> String? {
        let parts = words(name).filter { !["me", "them", "not", "stated", "someone", "somebody", "team", "the", "we", "us", "and", "none", "unknown"].contains($0) }
        let present = Set(words(text))
        guard let first = parts.first, present.contains(first) else { return nil }
        let kept = name.split { $0 == " " || $0 == "," }.map(String.init).filter { present.contains(words($0).first ?? "") && $0.lowercased() != "and" }
        // "Cheryl, can you and Ricky discuss it" names two people. Only names said side by side are one full name.
        let spoken = " " + words(text).joined(separator: " ") + " "
        return kept.dropFirst().reduce(into: (text: kept.first ?? "", last: kept.first ?? "")) { result, next in
            let together = spoken.contains(" " + (words(result.last) + words(next)).joined(separator: " ") + " ")
            result = (result.text + (together ? " " : " and ") + next, next)
        }.text
    }

    /// Keeps a deadline only if every word of it was said and it says when. The model sometimes puts the task itself here.
    private static func stated(_ due: String, in text: String) -> String? {
        var due = due.trimmingCharacters(in: .whitespacesAndNewlines)
        guard saysWhen(due) else { return nil }
        for lead in ["by ", "on ", "before "] where due.lowercased().hasPrefix(lead) { due.removeFirst(lead.count) }
        let needed = words(due), present = Set(words(text))
        return !needed.isEmpty && needed.allSatisfy(present.contains) ? due : nil
    }

    private static func saysWhen(_ due: String) -> Bool {
        guard (1...8).contains(words(due).count) else { return false }
        let time = /\b(?:(?:mon|tues|wednes|thurs|fri|satur|sun)day|today|tonight|tomorrow|day|week|weekend|month|quarter|year|morning|afternoon|evening|noon|midnight|eod|asap|immediately|january|february|april|june|july|august|september|october|november|december|(?:march|may) \d+|\d+(?:st|nd|rd|th)|\d+(?::\d\d)? ?[ap]m|q[1-4])(?:['’]s)?\b/.ignoresCase()
        let relative = /^(?:by|before|until|after|within|in)\s/.ignoresCase()
        return due.contains(time) || due.contains(relative)
    }

    // MARK: - Finding quotes

    /// The transcript line that contains at least 70% of the quote's words.
    private func find(_ quote: String) -> Int? {
        let wanted = Set(Self.words(Self.withoutSpeaker(quote)))
        guard wanted.count >= 2 else { return nil }
        func score(_ text: String) -> Double { Double(wanted.intersection(Self.words(text)).count) / Double(wanted.count) }
        let lines = transcript.lines.indices.map { ($0, score(transcript.lines[$0].text)) }
        guard let best = lines.max(by: { $0.1 < $1.1 }), best.1 >= 0.7 else { return nil }
        return best.0
    }

    /// The real sentence behind the quote. A transcript line can hold several, and the model may have reworded it.
    private func said(_ quote: String, at index: Int) -> String {
        let wanted = Set(Self.words(Self.withoutSpeaker(quote)))
        let matching = sentences(at: index).filter { !wanted.isDisjoint(with: Self.words($0)) && Double(wanted.intersection(Self.words($0)).count) >= 0.5 * Double(min(wanted.count, Set(Self.words($0)).count)) }
        return matching.isEmpty ? transcript.lines[index].text : matching.joined(separator: " ")
    }

    private func sentences(at index: Int) -> [String] {
        let line = transcript.lines[index].text
        var result: [String] = []
        line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { text, _, _, _ in
            if let text { result.append(text) }
        }
        return result
    }

    /// The one sentence in the line that shares at least two main words with the task.
    private func sentenceAbout(_ task: String, at index: Int) -> String? {
        let wanted = Set(Self.words(task).filter { $0.count > 3 })
        let matching = sentences(at: index).filter { wanted.intersection(Self.words($0)).count >= 2 }
        return matching.count == 1 ? matching[0] : nil
    }

    /// The line plus its neighbours: a deadline is often in the reply.
    private func nearby(_ index: Int) -> String {
        transcript.lines[max(0, index - 1)...min(transcript.lines.count - 1, index + 1)].map(\.text).joined(separator: " ")
    }

    private static func isPromise(_ text: String, firstPersonOnly: Bool = false) -> Bool {
        let text = " " + words(text).joined(separator: " ") + " "
        if [" i'll ", " i will ", " i can ", " i'm going to ", " let me "].contains(where: text.contains) { return true }
        return !firstPersonOnly && text.range(of: #" (?!we |it |that |this |they |you |there |he |she )[a-z]+ will (?!be )"#, options: .regularExpression) != nil
    }

    private static func contains(_ text: String, _ phrases: [String]) -> Bool {
        let text = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return phrases.contains(where: text.contains)
    }

    private static func similar(_ a: String, _ b: String) -> Bool {
        let a = Set(words(a).filter { $0.count > 3 }), b = Set(words(b).filter { $0.count > 3 })
        let smaller = min(a.count, b.count)
        return smaller > 0 && Double(a.intersection(b).count) / Double(smaller) >= 0.75
    }

    static func withoutRepeats<T>(_ items: [T], by text: (T) -> String) -> [T] {
        var result: [T] = []
        for item in items where !result.contains(where: { similar(text($0), text(item)) }) { result.append(item) }
        return result
    }

    private static func withoutSpeaker(_ quote: String) -> String {
        quote.replacingOccurrences(of: #"^\**(Me|Them)\**:\**\s*"#, with: "", options: .regularExpression)
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }
}
