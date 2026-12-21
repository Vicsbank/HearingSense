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
