import Foundation
import Testing
@testable import Jot

/// Builds words 0.3 s long, one after another, starting at `start`.
private func words(_ text: String, at start: Double) -> [Word] {
    text.split(separator: " ").enumerated().map { Word(text: String($1), start: start + Double($0) * 0.3, end: start + Double($0) * 0.3 + 0.28) }
}

private func loudness(_ parts: [(ClosedRange<Double>, Float)], seconds: Double = 60) -> Loudness {
    var values = [Float](repeating: 0.0005, count: Int(seconds / Loudness.step))
    for (range, level) in parts {
        for i in Int(range.lowerBound / Loudness.step)..<Int(range.upperBound / Loudness.step) { values[i] = level }
    }
    return Loudness(values: values)
}

private func text(_ words: [Word]) -> String { words.map(\.text).joined(separator: " ") }

struct EchoRemoverTests {
    let them = words("We should ship the new site on Friday after the review.", at: 5)
    let themLoudness = loudness([(5...8.6, 0.2)])

    @Test func removesLeakedSpeech() {
        let me = words("We should ship the new site on Friday after the review.", at: 5.25)
        #expect(EchoRemover.clean(me: me, them: them, meLoudness: loudness([(5.25...8.85, 0.02)]), themLoudness: themLoudness).isEmpty)
    }

    @Test func removesMisheardLeak() {
        let me = words("We should ship the new sight in fried day after the review.", at: 5.25)
        #expect(EchoRemover.clean(me: me, them: them, meLoudness: loudness([(5.25...8.85, 0.02)]), themLoudness: themLoudness).isEmpty)
    }

    @Test func keepsMeTalkingOverThem() {
        let me = words("We should ship the new site", at: 5.25) + words("wait hold on.", at: 7.05)
        let mine = loudness([(5.25...7.05, 0.02), (7.05...8, 0.15)])
        #expect(text(EchoRemover.clean(me: me, them: them, meLoudness: mine, themLoudness: themLoudness)) == "wait hold on.")
    }

    @Test func keepsMyRepeatAfterTheySaidIt() {
        let me = words("We should ship the new site", at: 20)
        #expect(EchoRemover.clean(me: me, them: them, meLoudness: loudness([(20...22, 0.1)]), themLoudness: themLoudness) == me)
    }

    @Test func headphonesRemoveNothing() {
        let me = words("Yes, I agree with that.", at: 6)
        #expect(EchoRemover.clean(me: me, them: them, meLoudness: loudness([(6...7.5, 0.01)]), themLoudness: themLoudness) == me)
    }
}

struct TranscriptTests {
    @Test func ordersSpeakersAndJoinsPhrases() {
        let lines = Transcript.merge(me: words("Sounds good.", at: 4), them: words("Hello there.", at: 0) + words("Shall we start?", at: 1) + words("Great.", at: 6))
        #expect(lines.map { "\($0.speaker.rawValue): \($0.text)" } == ["Them: Hello there. Shall we start?", "Me: Sounds good.", "Them: Great."])
    }

    @Test func clockShowsHoursWhenNeeded() {
        #expect(Transcript.clock(65) == "01:05")
        #expect(Transcript.clock(3725) == "1:02:05")
    }
}
