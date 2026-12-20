import ConversationUnderstanding
import Testing

/// Diarization v2, third round: the ledger kept line by line (synthetic sentences only).
@Suite struct FactLedgerTests {
    @Test func aLaterLineReplacesOnlyNotesItWasShown() {
        var ledger = FactLedger()
        ledger.add(line: 0, notes: ["The pool opens at 7:00.", "Lockers need a coin"])
        ledger.add(line: 3, notes: ["The pool opens at 8:00, not 7:00."], replaces: [1, 2], offered: [1])
        #expect(ledger.standing.map(\.text) == ["Lockers need a coin.", "The pool opens at 8:00, not 7:00."])
        #expect(ledger.notes[0].replacedAt == 3)
    }

    @Test func aDenialIsNeverReplacedAndALineWithoutNotesReplacesNothing() {
        var ledger = FactLedger()
        ledger.add(line: 0, notes: ["Diving is not allowed.", "Towels are free."])
        ledger.add(line: 1, notes: ["Diving is fine."], replaces: [1], offered: [1, 2])
        ledger.add(line: 2, notes: [], replaces: [2], offered: [1, 2])
        #expect(ledger.standing.count == 3)
    }

    @Test func repeatedNotesAndQuestionsAreNotKept() {
        var ledger = FactLedger()
        ledger.add(line: 0, notes: ["Towels are free.", "Is the sauna open?"])
        ledger.add(line: 1, notes: ["towels are free."])
        #expect(ledger.summary == "Towels are free.")
    }

    @Test func aQuestionIsOpenUntilALaterLineSaysSomething() {
        var ledger = FactLedger()
        ledger.add(line: 0, notes: [], question: "Someone asked if the sauna is open")
        #expect(ledger.open.map(\.text) == ["Someone asked if the sauna is open."])
        ledger.add(line: 1, notes: [])
        #expect(ledger.open.count == 1)
        ledger.add(line: 2, notes: ["The sauna is closed today."])
        #expect(ledger.open.isEmpty)
    }

    @Test func relatedNotesShareAWordWithTheLine() {
        var ledger = FactLedger()
        ledger.add(line: 0, notes: ["The pool opens at 7:00.", "Lockers need a coin.", "The sauna costs $5."])
        #expect(ledger.related(to: "Actually the pool opens at eight").map(\.id) == [1])
        #expect(ledger.related(to: "Okay, thanks.").isEmpty)
    }

    @Test func theAnswerIsRead() throws {
        let parsed = try #require(OpenModelRecapProtocol.parseLedger(#"{"notes": ["The pool opens at 8:00, not 7:00.", " "], "replaces": [1, "2"], "question": ""}"#))
        #expect(parsed.notes == ["The pool opens at 8:00, not 7:00."])
        #expect(parsed.replaces == [1, 2])
        #expect(parsed.question == nil)
        #expect(OpenModelRecapProtocol.parseLedger("nothing") == nil)
        #expect(OpenModelRecapProtocol.parseTitle(#"{"title": "Pool rules"}"#) == "Pool rules")
    }
}
