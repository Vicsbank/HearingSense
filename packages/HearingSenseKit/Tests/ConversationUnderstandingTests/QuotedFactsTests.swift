import ConversationUnderstanding
import Testing

/// Diarization v2 experiments: facts with their quotes, and speakers read from the context
/// (synthetic sentences only).
@Suite struct QuotedFactsTests {
    @Test func quotedFactsAreRead() throws {
        let answer = #"{"title": "Pool rules", "facts": [{"quote": "the pool opens at seven", "fact": "The pool opens at 7:00."}, {"quote": "", "fact": " "}]}"#
        let parsed = try #require(OpenModelRecapProtocol.parseQuotedFacts(answer))
        #expect(parsed.title == "Pool rules")
        #expect(parsed.facts == [.init(quote: "the pool opens at seven", fact: "The pool opens at 7:00.")])
    }

    @Test func anAnswerCutOffKeepsItsCompleteEntries() throws {
        let answer = #"{"title": "Pool rules", "facts": [{"quote": "lockers need a coin", "fact": "Lockers need a coin."}, {"quote": "no diving", "fact": "Diving is not allowed."}, {"quote": "towels are fr"#
        let parsed = try #require(OpenModelRecapProtocol.parseQuotedFacts(answer))
        #expect(parsed.title == "Pool rules")
        #expect(parsed.facts.map(\.fact) == ["Lockers need a coin.", "Diving is not allowed."])
        #expect(OpenModelRecapProtocol.parseQuotedFacts("no facts here") == nil)
    }

    @Test func aQuoteIsFoundInItsLineOrAcrossTwo() {
        let lines = ["Is the pool open on the holiday?", "No, it is closed that day.", "Lockers need a coin, and towels are free."]
        #expect(QuotedFactCheck.line(of: "Lockers need a coin", in: lines) == 2)
        #expect(QuotedFactCheck.line(of: "open on the holiday? No, it is closed", in: lines) == 0)
        #expect(QuotedFactCheck.line(of: "the sauna costs five dollars", in: lines) == nil)
        #expect(QuotedFactCheck.line(of: "coin", in: lines) == nil)
    }

    @Test func aLostDenialIsNoticed() {
        #expect(QuotedFactCheck.losesDenial(quote: "we don't sell drinks this year", fact: "Drinks are sold this year."))
        #expect(!QuotedFactCheck.losesDenial(quote: "we don't sell drinks this year", fact: "No drinks are sold this year."))
        #expect(!QuotedFactCheck.losesDenial(quote: "no campfires this weekend", fact: "Campfires are banned this weekend."))
        #expect(!QuotedFactCheck.losesDenial(quote: "it's on Tuesday, not Wednesday", fact: "The visit was moved to Tuesday."))
        #expect(QuotedFactCheck.losesDenial(quote: "only until four thirty", fact: "Practice is at 4:30."))
        #expect(!QuotedFactCheck.losesDenial(quote: "the pool opens at seven", fact: "The pool opens at 7:00."))
        #expect(!QuotedFactCheck.losesDenial(quote: "nothing with peanuts", fact: "The food can't contain peanuts."))
    }

    @Test func denialsTheWrittenRecapLostAreListed() {
        let facts = ["No drinks are sold this year.", "Cookies cost $2.", "Dogs must not be off the leash."]
        let statements = ["Cookies cost $2 and drinks are sold this year.", "Dogs are not allowed off the leash."]
        #expect(QuotedFactCheck.denialsMissing(from: statements, facts: facts) == ["No drinks are sold this year."])
        #expect(QuotedFactCheck.denialsMissing(from: ["Cookies cost $2."], facts: facts) == ["No drinks are sold this year.", "Dogs must not be off the leash."])
    }

    @Test func speakersAreReadOnlyForOpenLinesAndKnownVoices() throws {
        let lines: [(text: String, speaker: Int?)] = [("Who brings the tent?", 1), ("I do.", nil), ("Thanks.", nil), ("Fine.", 2), ("Okay.", nil)]
        #expect(OpenModelRecapProtocol.speakerMessage(lines: lines).contains("2. ?: I do."))
        let answer = #"{"lines": [{"line": 2, "speaker": "S2"}, {"line": 3, "speaker": "unknown"}, {"line": 4, "speaker": "S1"}, {"line": 5, "speaker": "S7"}, {"line": 9, "speaker": "S1"}]}"#
        let parsed = try #require(OpenModelRecapProtocol.parseSpeakers(answer, lines: lines))
        #expect(parsed == [1: 2])
        #expect(OpenModelRecapProtocol.parseSpeakers("nothing", lines: lines) == nil)
    }
}
