import Testing
@testable import SummaryPostprocessing

/// A "quote first" statement is judged against its quote where the quote answers the check, and
/// against the whole transcript as before where it does not. Synthetic sentences only.
@Suite struct QuotedEvidenceTests {
    let processor = SummaryPostprocessor()

    private func run(_ statements: [String], quotes: [String]? = nil, lines: [String], participants: Set<String>? = []) -> PostprocessingOutput {
        let evidence = quotes.map { zip(statements, $0).map { QuotedEvidence(statement: $0, quote: $1) } } ?? []
        return processor.process(DraftText(title: "", summary: statements.joined(separator: " "), keyPoints: []), transcriptLines: lines,
                                 participants: participants, quotedEvidence: evidence)
    }

    // MARK: The quote is looked up again

    @Test func aQuoteIsFoundInOneLineOrTwoInARow() {
        let lines = ["The kiln is booked for Tuesday.", "Bring an apron.", "And closed shoes, no sandals."]
        #expect(QuotedEvidenceCheck.lines(of: "The kiln is booked for Tuesday", in: lines) == [0])
        #expect(QuotedEvidenceCheck.lines(of: "Bring an apron and closed shoes, no sandals", in: lines) == [1, 2])
        #expect(QuotedEvidenceCheck.lines(of: "The glaze arrives on Monday morning", in: lines).isEmpty)
        #expect(QuotedEvidenceCheck.lines(of: "Tuesday", in: lines).isEmpty)
    }

    @Test func aStatementWhoseQuoteWasNotSaidIsCheckedAsBefore() {
        let lines = ["Can the ferret come along?", "Ferrets are welcome, but not outside the carrier."]
        let statement = ["Ferrets are welcome but must stay in the carrier."]
        let plain = run(statement, lines: lines)
        #expect(run(statement, quotes: ["The parrot may sit on the porch all day"], lines: lines) == plain)
        #expect(run(statement, quotes: [""], lines: lines) == plain)
    }

    @Test func noEvidenceChangesNothing() {
        let lines = ["I'll watch the desk from two thirty to three.", "The hall is free until five."]
        let statements = ["Someone will watch the desk from 2:30 to 3:00.", "The hall is free until 5:00."]
        #expect(run(statements, quotes: [], lines: lines) == run(statements, lines: lines))
    }

    // MARK: Denials

    @Test func aDenialSaidInOtherWordsIsNotAFlip() {
        let lines = ["Can the ferret come along?", "Ferrets are welcome, but not outside the carrier."]
        let statement = ["Ferrets are welcome but must stay in the carrier."]
        let quoted = run(statement, quotes: ["Ferrets are welcome, but not outside the carrier."], lines: lines)
        #expect(quoted.summaryStatements == statement)
        #expect(quoted.reports.first?.evidenceLines == [1])
    }

    @Test func aStatementThatLostItsQuotesDenialIsNotExcused() {
        let quote = QuoteContext(lines: [0], text: AnalyzedText("Ferrets are not allowed outside the carrier.", isSpeech: true))
        #expect(!QuotedEvidenceCheck.keepsPolarity(AnalyzedText("Ferrets are allowed outside the carrier."), quote: quote))
        #expect(QuotedEvidenceCheck.keepsPolarity(AnalyzedText("Ferrets must stay in the carrier."), quote: quote))
        let plain = QuoteContext(lines: [0], text: AnalyzedText("I'll do it on Monday.", isSpeech: true))
        #expect(QuotedEvidenceCheck.keepsPolarity(AnalyzedText("Someone will paint the fence on Monday."), quote: plain))
    }

    @Test func aFlippedDenialIsRemovedWithItsQuoteToo() {
        let lines = ["What about pets?", "Ferrets are not allowed outside the carrier."]
        let statement = ["Ferrets are allowed outside the carrier."]
        let quoted = run(statement, quotes: ["Ferrets are not allowed outside the carrier"], lines: lines)
        #expect(quoted.summaryStatements.isEmpty)
        #expect(quoted.corrections == [ReasonCode.negationFlip.rawValue])
    }

    // MARK: Clock times

    @Test func anHourSaidAsABareNumberNextToAClockTimeIsSaid() {
        let lines = ["Who has the early slot?", "Then I'll watch the desk from two thirty to three, and the juniors come after that."]
        let statement = ["Someone will watch the desk from 2:30 to 3:00."]
        #expect(run(statement, quotes: ["I'll watch the desk from two thirty to three"], lines: lines).summaryStatements == statement)
        // The hour alone, where the value parser reads no clock time for it.
        let transcript = AnalyzedTranscript(lines: ["Then I'll take 1230 to one."])
        let quote = QuoteContext(lines: [0], text: AnalyzedText("Then I'll take 1230 to one.", isSpeech: true))
        for value in AnalyzedText("Someone takes 12:30 to 1:00.").values {
            #expect(QuotedEvidenceCheck.saysTime(value, quote: quote, transcript: transcript))
        }
        for value in AnalyzedText("Someone takes 12:45 to 3:00.").values {
            #expect(!QuotedEvidenceCheck.saysTime(value, quote: quote, transcript: transcript))
        }
    }

    @Test func aClockTimeTheRecognizerWroteAsOneNumberIsSaid() {
        let lines = ["Who has the early slot?", "I'll watch the desk from 2 to 230."]
        let statement = ["Someone will watch the desk from 2:00 to 2:30."]
        #expect(run(statement, quotes: ["I'll watch the desk from 2 to 230"], lines: lines).summaryStatements == statement)
    }

    @Test func aTimeTheQuoteDoesNotSayIsStillInvented() {
        let lines = ["Who has the early slot?", "Then I'll watch the desk from two thirty to three, and the juniors come after that."]
        let statement = ["Someone will watch the desk from 2:30 to 4:00."]
        let quoted = run(statement, quotes: ["I'll watch the desk from two thirty to three"], lines: lines)
        #expect(quoted.summaryStatements.isEmpty)
        #expect(quoted.corrections.contains(ReasonCode.inventedValue.rawValue))
    }

    @Test func aPlainNumberIsNotReadAsAClockTime() {
        let transcript = AnalyzedTranscript(lines: ["We sold 230 tickets and two raffle books."])
        let quote = QuoteContext(lines: [0], text: AnalyzedText("We sold 230 tickets", isSpeech: true))
        let time = AnalyzedText("The sale ran until 2:30.").values.first { $0.readings.contains { if case .time = $0 { return true } else { return false } } }
        #expect(time != nil)
        if let time { #expect(!QuotedEvidenceCheck.saysTime(time, quote: quote, transcript: transcript)) }
    }

    // MARK: Replaced values

    static let vanLines = [
        "My bike has a flat. Does anyone have room?", "I have a six seat van. I'll bring that one and we ride together.",
        "No bonfire this week, the wardens banned them.", "I'll get the snacks. Is forty dollars each okay?",
        "Make it thirty. We don't need juice, I'm bringing the lemonade from home.",
    ]

    @Test func aCorrectionOfANearerValueDoesNotTouchTheQuotedOne() {
        let statement = ["Someone will bring a six-seat van for the group to ride together."]
        let quoted = run(statement, quotes: ["I have a six seat van. I'll bring that one and we ride together."], lines: Self.vanLines)
        #expect(quoted.summaryStatements == statement)
    }

    @Test func isAboutFailsClosed() {
        let transcript = AnalyzedTranscript(lines: ["The rehearsal is Thursday.", "Actually, move it to Friday."])
        let corrections = CorrectionResolver().corrections(in: transcript)
        let quote = QuoteContext(lines: [0], text: AnalyzedText("The rehearsal is Thursday.", isSpeech: true))
        #expect(!corrections.isEmpty)
        for correction in corrections { #expect(QuotedEvidenceCheck.isAbout(correction, quote: quote, transcript: transcript)) }
        // A value replaced in the next line is still outdated, with its quote too.
        let statement = ["The rehearsal is on Thursday."]
        let quoted = run(statement, quotes: ["The rehearsal is Thursday."], lines: transcript.lines.map(\.text))
        #expect(quoted.summaryStatements.isEmpty)
        #expect(quoted.corrections == [ReasonCode.supersededValue.rawValue])
    }

    // MARK: Turned down or replaced by the reply

    @Test func anOfferTheNextLineReplacesIsNotAFact() {
        // The recognizer wrote the question without its question mark.
        let lines = ["I'll get the snacks is $40 each okay.", "Make it 30. We don't need juice."]
        let statement = ["Someone will get the snacks for $40 each."]
        #expect(run(statement, quotes: ["I'll get the snacks is $40 each okay"], lines: lines).summaryStatements.isEmpty)
        // The statement that reports the change stands.
        let change = ["The snacks cost $30 each, not $40."]
        #expect(run(change, quotes: ["Make it 30."], lines: lines).summaryStatements == change)
    }

    @Test func aPlaceTheNextLineTurnsDownIsNotAFact() {
        let lines = ["So Sunday at 4 at my garage.", "Okay.", "Not your garage, the door is stuck. At the depot."]
        let statement = ["The group meets on Sunday at 4:00 at the garage."]
        let quoted = run(statement, quotes: ["So Sunday at 4 at my garage."], lines: lines)
        #expect(quoted.summaryStatements.isEmpty)
        #expect(quoted.corrections == [ReasonCode.supersededValue.rawValue])
    }

    @Test func aValueCorrectedAfterAWaitIsNotAFact() {
        let lines = ["Our table is number 14, next to the stairs.", "Wait, I thought it was changed. Let me look it up.",
                     "It was changed. Table 31 now, by the lifts."]
        #expect(run(["The table is number 14, next to the stairs."], quotes: ["Our table is number 14, next to the stairs."], lines: lines)
            .summaryStatements.isEmpty)
        let now = ["The table is number 31 now, by the lifts."]
        #expect(run(now, quotes: ["Table 31 now, by the lifts."], lines: lines).summaryStatements == now)
    }

    @Test func aRoomTheNextLineCallsTakenIsNotAFact() {
        let lines = ["Then we meet at four fifteen in hall nine.", "Hall nine is booked on Mondays. The studio is free, though."]
        #expect(run(["The group meets at 4:15 in hall 9."], quotes: ["Then we meet at four fifteen in hall nine."], lines: lines)
            .summaryStatements.isEmpty)
    }

    @Test func aReplyThatAgreesOrSpeaksOfSomethingElseContestsNothing() {
        for reply in ["No problem, 40 copies it is.", "So no running in the hall. I'll be back around 5:30.", "Okay, and bring 12 pens.",
                      "No, wait, who has the key?"]
        {
            let lines = ["We need 40 copies for the visitors.", reply]
            let statement = ["The group needs 40 copies for the visitors."]
            #expect(run(statement, quotes: ["We need 40 copies for the visitors."], lines: lines).summaryStatements == statement)
        }
        #expect(QuotedEvidenceCheck.opensWithNo("No, not Friday."))
        #expect(QuotedEvidenceCheck.opensWithNo("Oh no. Make it eight."))
        #expect(!QuotedEvidenceCheck.opensWithNo("No driving home alone for her."))
        #expect(!QuotedEvidenceCheck.opensWithNo("Nobody goes before twelve."))
    }

    @Test func aShortReplyWithAnotherValueReplacesTheQuotedOne() {
        let lines = ["I'll bring chairs from the hall. Fifty of them.", "Thirty is plenty. We have some in the shed."]
        #expect(run(["Someone will bring 50 chairs from the hall."], quotes: ["I'll bring chairs from the hall. Fifty of them."], lines: lines)
            .summaryStatements.isEmpty)
        // A question back, an echo of the value, or a sentence that goes on to something else replaces nothing.
        for reply in ["Wasn't it thirty last year?", "Fifty, got it. Thirty are in the shed already.", "And the hall costs thirty dollars."] {
            let lines = ["I'll bring chairs from the hall. Fifty of them.", reply]
            let statement = ["Someone will bring 50 chairs from the hall."]
            #expect(run(statement, quotes: ["I'll bring chairs from the hall. Fifty of them."], lines: lines).summaryStatements == statement)
        }
    }

    @Test func withoutItsQuoteAStatementIsNotHeldToTheReply() {
        let lines = ["I'll get the snacks is $40 each okay.", "Make it 30. We don't need juice."]
        let statement = ["Someone will get the snacks for $40 each."]
        #expect(run(statement, quotes: ["The parrot may sit on the porch all day"], lines: lines) == run(statement, lines: lines))
    }

    // MARK: What the quote does not answer

    @Test func aCopyOfALongLineIsStillACopy() {
        let line = "The caretaker locks the side gate at half past six every evening during the winter term without fail"
        let quoted = run([line + "."], quotes: [line], lines: [line])
        #expect(quoted.summaryStatements.isEmpty)
        #expect(quoted == run([line + "."], lines: [line]))
    }

    @Test func aStatementThatNamesAParticipantKeepsTheSpeakerGuard() {
        let lines = ["Can you take the ladder back?", "Sure, I will take the ladder back on Friday."]
        let statement = ["Marta will take the ladder back on Friday."]
        let quoted = run(statement, quotes: ["I will take the ladder back on Friday"], lines: lines, participants: ["Marta"])
        #expect(quoted.summaryStatements == run(statement, lines: lines, participants: ["Marta"]).summaryStatements)
        #expect(!quoted.summaryStatements.contains(statement[0]))
    }

    // MARK: Trusting the quote (eighth round)

    private func trusting(_ statements: [String], quotes: [String], lines: [String], participants: Set<String>? = []) -> PostprocessingOutput {
        var configuration = PostprocessingConfiguration.standard
        configuration.trustsQuote = true
        return SummaryPostprocessor(configuration: configuration).process(
            DraftText(title: "", summary: statements.joined(separator: " "), keyPoints: []), transcriptLines: lines, participants: participants,
            quotedEvidence: zip(statements, quotes).map { QuotedEvidence(statement: $0, quote: $1) })
    }

    @Test func aTrustedQuoteKeepsAStatementTheReplyRuleRemoves() {
        let lines = ["I'll get the snacks is $40 each okay.", "Make it 30. We don't need juice."]
        let statement = ["Someone will get the snacks for $40 each."]
        #expect(trusting(statement, quotes: ["I'll get the snacks is $40 each okay"], lines: lines).summaryStatements == statement)
    }

    @Test func trustNeedsAQuoteThatWasSaid() {
        let lines = ["The hall is free until five."]
        let statement = ["The hall is free until 9:00."]
        #expect(trusting(statement, quotes: ["The barn is free until nine"], lines: lines).summaryStatements.isEmpty)
    }

    @Test func trustKeepsTheCopyLimitAndTheSpeakerGuard() {
        let line = "The caretaker locks the side gate at half past six every evening during the winter term without fail"
        #expect(trusting([line + "."], quotes: [line], lines: [line]).summaryStatements.isEmpty)
        let lines = ["Can you take the ladder back?", "Sure, I will take the ladder back on Friday."]
        let named = ["Marta will take the ladder back on Friday."]
        #expect(!trusting(named, quotes: ["I will take the ladder back on Friday"], lines: lines, participants: ["Marta"]).summaryStatements.contains(named[0]))
    }

    // MARK: Facts in a row

    @Test func twoFactsThatOnlyTogetherRepeatALongRunLoseOne() {
        let lines = ["The kitchen crew needs the hall today the drinks firm complained last time about spills", "Fine."]
        let statements = ["The kitchen crew needs the hall today.", "The drinks firm complained last time about spills.", "Someone agrees."]
        let quotes = ["The kitchen crew needs the hall today", "the drinks firm complained last time about spills", "Fine."]
        let plain = run(Array(statements.prefix(2)), lines: lines)
        let quoted = run(Array(statements.prefix(2)), quotes: Array(quotes.prefix(2)), lines: lines)
        #expect(!quoted.hasOverlongSourceRun)
        if plain.hasOverlongSourceRun {
            #expect(quoted.summaryStatements.count == plain.summaryStatements.count - 1)
            #expect(quoted.corrections.contains(ReasonCode.copyAdjacentAfterRemoval.rawValue))
        }
    }

    // MARK: Privacy

    @Test func correctionsHoldCodesOnly() {
        let quoted = run(["Someone will bring a six-seat van for the group to ride together.", "Someone will get the snacks for 40 dollars each."],
                         quotes: ["I have a six seat van. I'll bring that one and we ride together.", "I'll get the snacks. Is forty dollars each okay?"],
                         lines: Self.vanLines)
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(quoted.corrections.allSatisfy(codes.contains))
        #expect(quoted.reports.allSatisfy { codes.contains($0.reason) })
    }
}
