import Foundation

/// The finished transcript. Saved as transcript.json, and as transcript.md for reading.
struct Transcript: Codable, Sendable {
    enum Speaker: String, Codable, Sendable {
        case me = "Me", them = "Them"
    }

    struct Line: Codable, Equatable, Sendable {
        var speaker: Speaker
        var start: Double
        var end: Double
        var text: String
    }

    var engine: String
    var lines: [Line]

    /// Splits each speaker's words into phrases, orders them by time, then joins neighbours from the same speaker.
    static func merge(me: [Word], them: [Word]) -> [Line] {
        let phrases = (phrases(me, .me) + phrases(them, .them)).sorted { $0.start < $1.start }
        var lines: [Line] = []
        for phrase in phrases {
            if let last = lines.last, last.speaker == phrase.speaker, phrase.start - last.end < 3, phrase.end - last.start < 45 {
                lines[lines.count - 1].text += " " + phrase.text
                lines[lines.count - 1].end = max(last.end, phrase.end)
            } else {
                lines.append(phrase)
            }
        }
        return lines
    }

    private static func phrases(_ words: [Word], _ speaker: Speaker) -> [Line] {
        var result: [Line] = []
        var sentenceEnded = true
        for word in words {
            if let last = result.last, !sentenceEnded, word.start - last.end < 1 {
                result[result.count - 1].text += " " + word.text
                result[result.count - 1].end = word.end
            } else {
                result.append(Line(speaker: speaker, start: word.start, end: word.end, text: word.text))
            }
            sentenceEnded = word.text.last.map { ".?!".contains($0) } ?? false
        }
        return result
    }

    var markdown: String {
        lines.map { "**\($0.speaker.rawValue)** [\(Self.clock($0.start))] \($0.text)" }.joined(separator: "\n\n") + "\n"
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }
}
