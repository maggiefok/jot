import Foundation
import Testing
@testable import Jot

struct EvidenceTests {
    let checker: EvidenceChecker

    init() {
        let said: [(Transcript.Speaker, String)] = [
            (.them, "Okay, so let's agree on it. We move the return window to the top of the page."),
            (.me, "Agreed. I'll send the new draft by Friday."),
            (.them, "Great. And someone should book a room for the customer interviews."),
            (.me, "True. We have five customers confirmed."),
            (.them, "On the button color, maybe we go with blue? I'm not sure."),
            (.me, "Let's leave that open until we see the tests."),
            (.them, "Fine. Priya will pull the call numbers for December."),
            (.them, "Can you talk to the warehouse team next week?"),
            (.me, "Yes, no problem."),
            (.them, "I'll set up the test account."),
        ]
        let lines = said.enumerated().map { Transcript.Line(speaker: $1.0, start: Double($0) * 10, end: Double($0) * 10 + 8, text: $1.1) }
        checker = EvidenceChecker(transcript: Transcript(engine: "test", lines: lines))
    }

    private func action(_ quote: String, owner: String = "not stated", due: String = "not stated") -> MeetingNotes.ActionItem? {
        checker.check([.init(quote: quote, task: "Do the thing", owner: owner, due: due)]).first
    }
    private func decision(_ quote: String, _ text: String = "Change the page") -> MeetingNotes.Decision? {
        checker.check([.init(quote: quote, decision: text)]).first
    }

    @Test func keepsAStatedOwnerAndDate() {
        let item = action("I'll send the new draft by Friday.", owner: "Me", due: "by Friday")
        #expect(item?.owner == "Me" && item?.due == "Friday" && item?.time == "00:10" && item?.unclear == nil)
    }
    @Test func removesAnInventedOwner() { #expect(action("Someone should book a room for the customer interviews.", owner: "Me")?.owner == nil) }
    @Test func removesAnInventedDate() { #expect(action("Someone should book a room for the customer interviews.", due: "next Tuesday")?.due == nil) }
    @Test func keepsANameThatWasSaid() { #expect(action("Priya will pull the call numbers for December.", owner: "Priya")?.owner == "Priya") }
    @Test func replacesANameThatWasNot() {
        #expect(action("Priya will pull the call numbers for December.", owner: "Jessica Walters")?.owner == "Priya")
        #expect(action("Someone should book a room for the customer interviews.", owner: "Jessica Walters")?.owner == nil)
    }
    @Test func agreeingToARequestMakesItMine() {
        let item = action("Can you talk to the warehouse team next week?", owner: "Them", due: "next week")
        #expect(item?.owner == "Me" && item?.due == "next week")
    }
    @Test func theirPromiseIsNotMine() {
        let item = action("I'll set up the test account.", owner: "Me")
        #expect(item != nil && item?.owner == nil && item?.unclear != nil)
    }
    @Test func flagsAQuoteNobodySaid() {
        let item = action("Jessica will draw thirty thousand from contingency.", owner: "Jessica", due: "today")
        #expect(item?.owner == nil && item?.due == nil && item?.unclear != nil)
    }

    @Test func keepsARealDecision() {
        let item = decision("We move the return window to the top of the page.", "Move the return window to the top of the page.")
        #expect(item != nil && item?.unclear == nil && item?.time == "00:00")
    }
    @Test func tasksAreNotDecisions() {
        #expect(decision("I'll send the new draft by Friday.") == nil)
        #expect(decision("Priya will pull the call numbers for December.") == nil)
        #expect(decision("Someone should book a room for the customer interviews.", "A room has been booked.") == nil)
    }
    @Test func openQuestionsAreNotDecisions() {
        #expect(decision("Let's leave that open until we see the tests.", "Test the color first") == nil)
        #expect(decision("Maybe we go with blue?", "Use blue buttons.")?.unclear != nil)
    }
    @Test func fillerIsDropped() {
        #expect(!LocalNotesWriter.isUseful("The meeting lasted 9 minutes."))
        #expect(LocalNotesWriter.isUseful("The meeting room needs booking."))
        #expect(LocalNotesWriter.cleanTitle("**\"Returns Page Changes\"**\nmore") == "Returns Page Changes")
    }
    @Test func longMeetingsAreReadInSections() {
        let lines = (0..<100).map { Transcript.Line(speaker: .me, start: Double($0), end: Double($0) + 1, text: String(repeating: "word ", count: 50)) }
        let parts = LocalNotesWriter.sections(Transcript(engine: "test", lines: lines))
        #expect(parts.count == 4)
        #expect(parts[0].lines.first == lines.first && parts[3].lines.last == lines.last)
        #expect(Set(parts.flatMap(\.lines).map(\.start)).count == 100)
    }
    @Test func fillsInANameAndDayTheModelMissed() {
        let lines = [Transcript.Line(speaker: .them, start: 0, end: 5, text: "Move it to the 3rd of March. Dana will update the calendar by Thursday."),
                     Transcript.Line(speaker: .me, start: 6, end: 8, text: "It's doing a test.")]
        let checker = EvidenceChecker(transcript: Transcript(engine: "test", lines: lines))
        let items = checker.check([.init(quote: "Dana will update the calendar by Thursday.", task: "Update the calendar", owner: "not stated", due: "not stated"),
                                   .init(quote: "It's doing a test.", task: "Continue testing", owner: "not stated", due: "not stated")])
        #expect(items[0].owner == "Dana" && items[0].due == "Thursday")
        let nextDoor = checker.check([.init(quote: "Move it to the 3rd of March.", task: "Update calendar with the new date", owner: "not stated", due: "not stated")])
        #expect(nextDoor.first?.owner == "Dana" && nextDoor.first?.due == "Thursday")
        #expect(items[1].owner == nil && items[1].unclear != nil)
        #expect(checker.withoutInventedYears("Launch on March 3rd, 2026") == "Launch on March 3rd")
    }
    @Test func keepsAYearThatWasSaid() {
        let checker = EvidenceChecker(transcript: Transcript(engine: "test", lines: [.init(speaker: .me, start: 0, end: 1, text: "March 3rd, 2027 works.")]))
        #expect(checker.withoutInventedYears("Launch on March 3rd, 2027") == "Launch on March 3rd, 2027")
    }
    @Test func speakerLabelsReadNaturally() {
        #expect(LocalNotesWriter.naturalSpeaker("Them struggled. Me and Them agreed.") == "The other side struggled. Me and the other side agreed.")
    }
    @Test func aDueDateHasToSayWhen() {
        let quote = "Someone should book a room for the customer interviews."
        #expect(action(quote, due: "book a room for the customer interviews")?.due == nil)
        #expect(action(quote, due: "book a room")?.due == nil)
        #expect(action("Can you talk to the warehouse team next week?", due: "next week")?.due == "next week")
        let review = EvidenceChecker(transcript: Transcript(engine: "test", lines: [.init(speaker: .them, start: 0, end: 5, text: "Let's review the report in detail at next week's meeting.")]))
        #expect(review.check([.init(quote: "Let's review the report in detail", task: "Review", owner: "not stated", due: "next week's meeting")]).first?.due == "next week's meeting")
        #expect(action(quote, due: "before the customer interviews")?.due == "the customer interviews")
    }
    @Test func twoPeopleAreNotOneName() {
        let line = "Cheryl, can you and Ricky discuss the options? Dana Smith should book the room."
        let checker = EvidenceChecker(transcript: Transcript(engine: "test", lines: [.init(speaker: .them, start: 0, end: 5, text: line)]))
        func owner(_ quote: String, _ name: String) -> String? {
            checker.check([.init(quote: quote, task: "Do the thing", owner: name, due: "not stated")]).first?.owner
        }
        #expect(owner("Cheryl, can you and Ricky discuss the options?", "Ricky Cheryl") == "Ricky and Cheryl")
        #expect(owner("Cheryl, can you and Ricky discuss the options?", "Cheryl and Ricky") == "Cheryl and Ricky")
        #expect(owner("Dana Smith should book the room.", "Dana Smith") == "Dana Smith")
    }
}
