import Foundation

/// Removes words from "Me" that are really the other people, heard by the mic through the speakers.
///
/// 1. Three or more words in a row that match "Them" at nearly the same moment are leakage.
/// 2. Those matches show how late and how loud the leak is at that point in the call.
/// 3. Any other "Me" phrase spoken while "Them" was talking is dropped only if the leak alone explains
///    how loud the mic was. This catches leaked words the mic misheard.
///
/// With headphones there are no matches, so nothing is removed. When unsure, it keeps the word:
/// a repeated phrase is better than losing something you said.
enum EchoRemover {
    private static let minimumRun = 3
    private static let offsetRange = -0.4...1.2         // seconds "Me" may lag "Them"
    private static let nearby = 60.0                    // how far away a match still describes the leak
    private static let louderThanLeak: Float = 1.8      // about 5 dB
    private static let louderThanLeakForOneWord: Float = 3

    private struct Match { let time, offset: Double; let gain: Float }

    static func clean(me: [Word], them: [Word], meLoudness: Loudness, themLoudness: Loudness) -> [Word] {
        guard !me.isEmpty, !them.isEmpty else { return me }
        let meKeys = me.map { key($0.text) }, themKeys = them.map { key($0.text) }

        // Step 1: runs of matching words.
        var pairs = [Int?](repeating: nil, count: me.count)
        var windowStart = 0
        var i = 0
        while i < me.count {
            while windowStart < them.count, them[windowStart].start < me[i].start - offsetRange.upperBound { windowStart += 1 }
            var best = (length: 0, at: 0)
            var j = windowStart
            while j < them.count, them[j].start <= me[i].start - offsetRange.lowerBound {
                var length = 0
                while i + length < me.count, j + length < them.count,
                      !meKeys[i + length].isEmpty, meKeys[i + length] == themKeys[j + length],
                      offsetRange.contains(me[i + length].start - them[j + length].start) { length += 1 }
                if length > best.length { best = (length, j) }
                j += 1
            }
            if best.length >= minimumRun {
                for k in 0..<best.length { pairs[i + k] = best.at + k }
                i += best.length
            } else {
                i += 1
            }
        }

        // Step 2: what the leak looks like.
        let matches: [Match] = me.indices.compactMap { index in
            guard let pair = pairs[index] else { return nil }
            let word = me[index], source = them[pair]
            let sourceLevel = themLoudness.average(from: source.start, to: source.end)
            guard sourceLevel > 0.001 else { return nil }
            return Match(time: word.start, offset: word.start - source.start,
                         gain: meLoudness.average(from: word.start, to: word.end) / sourceLevel)
        }
        guard !matches.isEmpty else { return me }

        // Step 3: judge what's left a phrase at a time. Single words are too short to measure reliably.
        var kept: [Word] = []
        var phrase: [Word] = []
        func finishPhrase() {
            if !phrase.isEmpty, !isLeak(phrase, matches: matches, them: them, meLoudness: meLoudness, themLoudness: themLoudness) { kept += phrase }
            phrase = []
        }
        for index in me.indices {
            if pairs[index] != nil { finishPhrase(); continue }
            if let last = phrase.last, me[index].start - last.end > 0.5 || last.text.last.map({ ".?!".contains($0) }) == true { finishPhrase() }
            phrase.append(me[index])
        }
        finishPhrase()
        return kept
    }

    private static func isLeak(_ phrase: [Word], matches: [Match], them: [Word], meLoudness: Loudness, themLoudness: Loudness) -> Bool {
        let phraseStart = phrase[0].start, phraseEnd = phrase[phrase.count - 1].end
        let around = matches.filter { abs($0.time - phraseStart) < nearby }
        guard around.count >= minimumRun else { return false }
        let offset = median(around.map(\.offset)), gain = median(around.map(\.gain))
        let start = phraseStart - offset, end = phraseEnd - offset
        guard them.contains(where: { $0.start < end && $0.end > start }) else { return false }
        let expected = themLoudness.average(from: start, to: end) * gain
        let needed = phrase.count == 1 ? louderThanLeakForOneWord : louderThanLeak
        return meLoudness.average(from: phraseStart, to: phraseEnd) < expected * needed
    }

    static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    private static func median<T: Comparable>(_ values: [T]) -> T { values.sorted()[values.count / 2] }
}
