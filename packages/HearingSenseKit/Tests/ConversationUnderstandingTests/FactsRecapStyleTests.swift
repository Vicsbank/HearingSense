import ConversationUnderstanding
import Testing

/// Window 10 experiment: the "facts" recap style (synthetic sentences only).
@Suite struct FactsRecapStyleTests {
    @Test func factsAreReadWithTheirLines() throws {
        let answer = #"""
        Here you go:
        {"title": "Book club plans", "facts": [{"line": 2, "fact": "The book club meets at the cafe"}, {"line": "3", "fact": "Snacks cost $4."}, "The next book is still open?"]}
        """#
        let parsed = try #require(OpenModelRecapProtocol.parseFacts(answer))
        #expect(parsed.title == "Book club plans")
        #expect(parsed.facts.map(\.line) == [2, 3, nil])
        #expect(parsed.draft.summary == "The book club meets at the cafe. Snacks cost $4. The next book is still open?")
        #expect(parsed.draft.keyPoints.isEmpty)
    }

    @Test func repeatsAndEmptyFactsAreDropped() throws {
        let answer = #"{"facts": [{"line": 1, "fact": "The pool opens at 7:00."}, {"line": 4, "fact": "the pool opens at 7:00."}, {"line": 0, "fact": "  "}, {"fact": "lockers need a coin."}]}"#
        let parsed = try #require(OpenModelRecapProtocol.parseFacts(answer, fallbackTitle: "Pool"))
        #expect(parsed.title == "Pool")
        #expect(parsed.draft.summary == "The pool opens at 7:00. Lockers need a coin.")
    }

    @Test func factsCitingOnlyAQuestionAreLeftOut() throws {
        let lines = ["Is the pool open on the holiday?", "No, it is closed that day.", "Lockers need a coin."]
        let answer = #"{"facts": [{"line": 1, "fact": "The pool is open on the holiday."}, {"line": 2, "fact": "The pool is closed on the holiday."}, {"line": 3, "fact": "Lockers need a coin."}, {"fact": "Towels are free."}, {"line": 9, "fact": "Showers are warm."}]}"#
        let parsed = try #require(OpenModelRecapProtocol.parseFacts(answer))
        #expect(parsed.draft(transcriptLines: lines).summary
            == "The pool is closed on the holiday. Lockers need a coin. Towels are free. Showers are warm.")
    }

    @Test func aQuestionTheNextLineAcceptsKeepsItsFact() throws {
        let lines = ["Could the lesson be on the weekend instead?", "Sure, the weekend works.", "Is the hall booked?", "Not yet."]
        let answer = #"{"facts": [{"line": 1, "fact": "The lesson moved to the weekend."}, {"line": 3, "fact": "The hall is booked."}]}"#
        let parsed = try #require(OpenModelRecapProtocol.parseFacts(answer))
        #expect(parsed.draft(transcriptLines: lines).summary == "The lesson moved to the weekend.")
        #expect(!OpenModelRecapProtocol.accepts("No, that is fine."))
        #expect(OpenModelRecapProtocol.accepts("The staff said yes, any train."))
    }

    @Test func noFactsIsUnreadable() {
        #expect(OpenModelRecapProtocol.parseFacts(#"{"title": "x", "facts": []}"#) == nil)
        #expect(OpenModelRecapProtocol.parseFacts("The pool opens at seven.") == nil)
        #expect(OpenModelRecapProtocol.parseFacts(#"{"summary": "The pool opens at seven."}"#) == nil)
    }

    @Test func linesAreNumberedForTheModel() {
        let message = OpenModelRecapProtocol.factsMessage(transcript: "First line.\nSecond line.", notes: [])
        #expect(message == "Transcript:\n1: First line.\n2: Second line.")
    }

    @Test func factsInstructionsHoldNoExampleValues() {
        for day in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"] {
            #expect(!OpenModelRecapProtocol.factsInstructions.contains(day))
        }
    }
}
