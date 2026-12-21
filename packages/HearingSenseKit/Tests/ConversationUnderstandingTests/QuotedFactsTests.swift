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

    @Test func optionsAreReadFromAList() {
        let options = OpenModelRecapProtocol.QuotedOptions(list: "people, chunks=12,lines,settle,coverage,other")
        #expect(options == .init(people: true, chunkLines: 12, coverage: true, perLine: true, settle: true))
        #expect(OpenModelRecapProtocol.QuotedOptions(list: "") == .init())
        #expect(OpenModelRecapProtocol.quotedInstructions(.init(people: true)).contains("Someone will bring the tent."))
        #expect(!OpenModelRecapProtocol.quotedInstructions.contains("Someone will bring the tent."))
        #expect(OpenModelRecapProtocol.quotedInstructions(.init(perLine: true)).contains(#"{"line": 1, "fact""#))
    }

    @Test func aWindowIsShownWithItsContextNumbersAndMarks() {
        let message = OpenModelRecapProtocol.quotedMessage(lines: ["Lockers need a coin.", "Towels are free."], context: ["Hello."],
                                                           numbered: true, first: 7, marked: [1])
        #expect(message.contains("Hello.\n\n"))
        #expect(message.hasSuffix("Transcript:\n7. Lockers need a coin.\n>> 8. Towels are free."))
        #expect(OpenModelRecapProtocol.quotedMessage(lines: ["Lockers need a coin."]) == "Transcript:\nLockers need a coin.")
    }

    @Test func citedLinesAndReplacedFactsAreRead() throws {
        let parsed = try #require(OpenModelRecapProtocol.parseQuotedFacts(#"{"facts": [{"line": 2, "fact": "Towels are free."}, {"line": "3", "fact": "No diving."}]}"#))
        #expect(parsed.facts.map(\.line) == [2, 3])
        #expect(OpenModelRecapProtocol.parseOutdated(#"{"outdated": [2, "3", 9, 0]}"#, count: 4) == [1, 2])
        #expect(OpenModelRecapProtocol.parseOutdated("none", count: 4) == nil)
        #expect(OpenModelRecapProtocol.settleMessage(facts: ["A.", "B."]) == "Facts:\n1. A.\n2. B.")
    }

    @Test func linesWithoutAQuoteAreFound() {
        let lines = ["Is the pool open on the holiday?", "No, it is closed that day.", "Okay, thanks.", "Lockers need a coin, and towels are free."]
        #expect(QuotedFactCheck.lines(of: "open on the holiday? No, it is closed", in: lines) == [0, 1])
        #expect(QuotedFactCheck.lines(of: "Lockers need a coin", in: lines) == [3])
        #expect(QuotedFactCheck.uncovered(lines: lines, covered: [0, 1]) == [3])
    }
}

/// Third round: what code can see that the facts of a line leave out.
@Suite struct QuotedGapTests {
    @Test func aLineWithALostDenialNumberDayOrPledgeHasAGap() {
        #expect(QuotedFactCheck.hasGap(line: "Dogs are allowed, but not off the leash.", facts: ["Dogs are allowed."]))
        #expect(!QuotedFactCheck.hasGap(line: "Dogs are allowed, but not off the leash.", facts: ["Dogs must stay on the leash."]))
        #expect(QuotedFactCheck.hasGap(line: "The pool opens at seven on Sunday.", facts: ["The pool opens on Sunday."]))
        #expect(QuotedFactCheck.hasGap(line: "The pool opens at seven on Sunday.", facts: ["The pool opens at 7:00."]))
        #expect(!QuotedFactCheck.hasGap(line: "The pool opens at seven on Sunday.", facts: ["The pool opens at 7:00 on Sunday."]))
        #expect(QuotedFactCheck.hasGap(line: "I'll bring the towels and the pool has a slide.", facts: ["The pool has a slide."]))
        #expect(QuotedFactCheck.hasGap(line: "Lockers need a coin.", facts: []))
        #expect(!QuotedFactCheck.hasGap(line: "Okay, thanks.", facts: []))
    }

    @Test func aFactThatAddsNothingRepeats() {
        let known = ["The pool opens at 7:00 on Sunday."]
        #expect(QuotedFactCheck.repeats("The pool opens on Sunday at 7:00.", known: known))
        #expect(!QuotedFactCheck.repeats("The pool opens at 8:00 on Sunday.", known: known))
        #expect(!QuotedFactCheck.repeats("The pool does not open on Sunday.", known: known))
        #expect(!QuotedFactCheck.repeats("Lockers need a coin.", known: known))
    }

    @Test func aReportedQuestionIsNoFact() {
        #expect(QuotedFactCheck.isReportedQuestion("Someone asks if the sauna is open."))
        #expect(QuotedFactCheck.isReportedQuestion("The group is asking whether towels are free."))
        #expect(!QuotedFactCheck.isReportedQuestion("The sauna is open."))
    }

    @Test func theCheckAnswerNamesTheNotesToLeaveOut() {
        let answer = #"{"notes": [{"note": 1, "verdict": "keep"}, {"note": 2, "verdict": "changed"}, {"note": "3", "verdict": "unsure"}, {"note": 9, "verdict": "changed"}]}"#
        #expect(OpenModelRecapProtocol.parseCheck(answer, count: 3) == [1, 2])
        #expect(OpenModelRecapProtocol.parseCheck("nothing", count: 3) == nil)
    }
}

@Suite struct QuotedReplyTests {
    @Test func theOptionIsReadFromTheList() {
        let options = OpenModelRecapProtocol.QuotedOptions(list: "people,gaps,replies,after=3")
        #expect(options.replies && options.fill && options.replyLines == 3)
        #expect(!OpenModelRecapProtocol.QuotedOptions(list: "people,gaps").replies)
    }

    @Test func settledTurnsOnTheReplyRequestToo() {
        let options = OpenModelRecapProtocol.QuotedOptions(list: "people,gaps,settled")
        #expect(options.replies && options.settled)
        #expect(!OpenModelRecapProtocol.QuotedOptions(list: "people,gaps,replies").settled)
        #expect(OpenModelRecapProtocol.settledInstructions.contains("{\"sentence\""))
    }

    @Test func onlyAClearChangedRemovesAFact() {
        #expect(OpenModelRecapProtocol.parseReply("CHANGED") == true)
        #expect(OpenModelRecapProtocol.parseReply(" changed.") == true)
        #expect(OpenModelRecapProtocol.parseReply("STANDS") == false)
        #expect(OpenModelRecapProtocol.parseReply("STANDS, not CHANGED") == false)
        // No readable answer: the fact stays.
        #expect(OpenModelRecapProtocol.parseReply("I am not sure") == nil)
        #expect(OpenModelRecapProtocol.parseReply("") == nil)
    }

    @Test func theRequestShowsTheFactItsLineAndTheLinesAfter() {
        let message = OpenModelRecapProtocol.replyMessage(fact: "The hall costs 40 dollars.", line: "The hall is forty dollars.",
                                                          after: ["It went up, fifty five now.", "Fine."])
        #expect(message.contains("Fact: The hall costs 40 dollars."))
        #expect(message.contains("- It went up, fifty five now.\n- Fine."))
    }
}
