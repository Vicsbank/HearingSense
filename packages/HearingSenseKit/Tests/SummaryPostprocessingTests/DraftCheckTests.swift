import Testing
@testable import SummaryPostprocessing

/// Window 10, second round: statements that only say a topic came up, a value the draft itself says
/// was changed, answers to denied questions, ranges with a shared scale, "a month", an unsaid month
/// name, and "8.30" written for a clock time. Every sentence here is synthetic, written for these
/// tests (a ride share, a table booking, a photo project, a budget); none is from an evaluation
/// dialog or a real conversation.

@Suite struct TopicOnlyMentionTests {
    private func isFiller(_ text: String) -> Bool { SummaryQualityEditor.isFiller(AnalyzedText(text)) }

    @Test func aStatementThatOnlySaysATopicCameUpIsFiller() {
        for text in ["The email about the science fair was mentioned.", "The ride share for practice this week was discussed.",
                     "Theo was mentioned.", "A nut allergy was mentioned for one guest.", "A deposit and $20 were mentioned.",
                     "Payment for the room is being discussed.", "The parking question has been brought up again.",
                     "The lunch order was talked about during the call."]
        {
            #expect(isFiller(text), "\(text)")
        }
    }

    @Test func aMentionWithContentAPlanAnAbsenceOrAnEventTimeStays() {
        for text in ["Rosa, who was mentioned as a contact, has a spare key.", "Theo was mentioned as the new captain.",
                     "The budget will be discussed at the meeting.", "The new schedule was discussed at 3:00.",
                     "No other flights were mentioned in the conversation.", "The nut allergy was noted as still in effect.",
                     "The price was raised for members.", "It was mentioned that the bus leaves at 8.",
                     "The schedule was discussed and confirmed for the team."]
        {
            #expect(!isFiller(text), "\(text)")
        }
    }

    @Test func thePostprocessorDropsTheMentionAndKeepsTheFact() {
        let lines = ["can we sort out the ride share for practice this week", "practice moved to the east field because the west field is wet"]
        let output = SummaryPostprocessor().process(
            DraftText(title: "", summary: "The ride share for practice this week was discussed. Practice moved to the east field."),
            transcriptLines: lines)
        #expect(output.summaryStatements == ["Practice moved to the east field."])
        #expect(output.fillerCount == 1)
        #expect(output.removedCount == 0)
        #expect(SummaryQualityEditor.withoutTrailingCommentary("Practice moved to the east field, and the ride share was discussed.")
            == "Practice moved to the east field.")
    }
}

private let booking = [
    "I booked a table for Friday under the name Varga for four people at six thirty",
    "for four we need the corner table which is free at seven fifteen, not at six thirty",
    "seven fifteen is fine",
]

@Suite struct DraftChangeTests {
    @Test func aValueTheDraftSaysWasChangedIsCutFromTheOtherStatements() {
        let draft = DraftText(title: "", summary: "A table was booked for Friday under the name Varga for four people at 6:30. "
            + "The time was changed from 6:30 to 7:15 for the corner table. The restaurant confirmed four people at 6:30.")
        let output = SummaryPostprocessor().process(draft, transcriptLines: booking)
        #expect(output.summaryStatements == ["A table was booked for Friday under the name Varga for four people.",
                                             "The time was changed from 6:30 to 7:15 for the corner table.",
                                             "The restaurant confirmed four people."])
        #expect(output.corrections.count(where: { $0 == ReasonCode.removedOutdatedValue.rawValue }) == 2)
        #expect(output.removedCount == 0)
    }

    @Test func anOutdatedValueThatCannotBeCutTakesItsStatement() {
        let draft = DraftText(title: "", summary: "The time was changed from 6:30 to 7:15 for the corner table. The 6:30 table for four is confirmed.")
        let output = SummaryPostprocessor().process(draft, transcriptLines: booking)
        #expect(output.summaryStatements == ["The time was changed from 6:30 to 7:15 for the corner table."])
        #expect(output.reports.contains { $0.text == "The 6:30 table for four is confirmed." && $0.reason == ReasonCode.supersededValue.rawValue })
        #expect(output.removedCount == 1)
    }

    @Test func aRangeAHistoryWordAnUnrelatedNumberOrTheNewValueKeepTheStatement() {
        // "From … to …" without a change word is a range.
        let shift = SummaryPostprocessor().process(
            DraftText(title: "", summary: "The shift runs from 6:30 to 7:15. Helpers arrive at 6:30."),
            transcriptLines: ["the shift runs from six thirty to seven fifteen", "helpers arrive at six thirty"])
        #expect(shift.summaryStatements.contains("Helpers arrive at 6:30."))
        #expect(!shift.corrections.contains(ReasonCode.removedOutdatedValue.rawValue))
        let grounder = ClaimGrounder(lines: booking)
        let changes = DraftChanges(statements: ["The time was changed from 6:30 to 7:15 for the corner table."], grounder: grounder)
        #expect(changes.outdatedValue(in: AnalyzedText("The original booking was at 6:30.")) == nil)
        #expect(changes.outdatedValue(in: AnalyzedText("The booking moved from 6:30 to a later slot.")) == nil)
        #expect(changes.outdatedValue(in: AnalyzedText("The corner table at 7:15 replaced the 6:30 one.")) == nil)
        #expect(changes.outdatedValue(in: AnalyzedText("Is the table still at 6:30?")) == nil)
        // A plain number needs a word of the change: numbers recur for unrelated things.
        let group = ClaimGrounder(lines: ["the group went from six to eight people", "please bring six chairs"])
        let counted = DraftChanges(statements: ["The group changed from 6 to 8 people."], grounder: group)
        #expect(counted.outdatedValue(in: AnalyzedText("Bring 6 chairs.")) == nil)
        #expect(counted.outdatedValue(in: AnalyzedText("The group has 6 people.")) != nil)
    }
}

@Suite struct AnsweredQuestionTests {
    @Test func aStatementThatReportsTheNoToAQuestionIsNotAFlippedNegation() {
        let quiz = ClaimGrounder(lines: ["will there be a group quiz", "not this week", "the quiz is only for the final unit"])
        #expect(quiz.ground("There is no group quiz this week.").verdict != .unsupported)
    }

    @Test func aStatementThatReportsTheAnswerToADeniedQuestionIsKept() {
        let photos = ClaimGrounder(lines: ["do we still need fifteen photos", "no, the teacher said twelve photos are enough now"])
        #expect(photos.ground("The photo requirement is now twelve.").verdict != .unsupported)
        #expect(photos.ground("Fifteen photos are still required.").verdict == .unsupported)
        let repair = ClaimGrounder(lines: ["will the repair cost anything", "no, it is covered"])
        #expect(repair.ground("Repairs are covered.").verdict != .unsupported)
        #expect(repair.ground("The repair costs money.").reason == .deniedQuestion)
        // A value the answer rejects ("instead of five thirty") supports nothing.
        let start = ClaimGrounder(lines: ["is the start time the same", "no, it starts at six instead of five thirty"])
        #expect(start.ground("The start time changed from 5:30 to 6:00.").verdict != .unsupported)
        #expect(start.ground("The start time is still 5:30.").verdict == .unsupported)
    }

    @Test func aNotInAConditionIsNoDenial() {
        let team = ClaimGrounder(lines: ["the coach said if Theo does not reply by Friday, he moves to another team"])
        #expect(team.ground("Theo must reply by Friday or move to another team.").verdict != .unsupported)
        let messages = ClaimGrounder(lines: ["Theo does not reply to messages"])
        #expect(messages.ground("Theo replies to messages.").reason == .negationFlip)
        #expect(AnalyzedTranscript(lines: ["if it rains we do not play"]).lines[0].conditionallyNegatedStems.contains("play"))
    }
}

@Suite struct SpokenNumberFormTests {
    let normalizer = EnglishNormalizer()

    @Test func aRangeSharesTheScaleOfItsUpperEnd() {
        let words = normalizer.values(in: "between forty two and forty eight thousand")
        #expect(words.first?.readings.contains(.number(4_200_000)) == true)
        #expect(words.first?.readings.contains(.number(4200)) == true)
        #expect(normalizer.values(in: "between 42 and 48,000").first?.readings.contains(.number(4_200_000)) == true)
        #expect(normalizer.values(in: "from two to three hundred people").first?.readings.contains(.number(20000)) == true)
        // No scale, or a lower end out of proportion: nothing is added.
        #expect(normalizer.values(in: "between forty two and forty eight").first?.readings == [.number(4200)])
        #expect(normalizer.values(in: "between 2 and 48,000").first?.readings.contains(.number(200_000)) == false)
        let budget = ClaimGrounder(lines: ["the budget is between forty two and forty eight thousand"])
        #expect(budget.ground("The budget is between $42,000 and $48,000.").verdict != .unsupported)
    }

    @Test func aMonthInSpeechIsOneMonthButNotInARecapOrAFrequency() {
        let battery = ClaimGrounder(lines: ["I would not wait longer than a month with that battery"])
        #expect(battery.ground("The battery should be replaced within one month.").verdict != .unsupported)
        #expect(AnalyzedText("Replace it within a month.").values.isEmpty)
        #expect(AnalyzedTranscript(lines: ["take it twice a day"]).lines[0].values.isEmpty)
        #expect(AnalyzedTranscript(lines: ["it takes half an hour"]).lines[0].values.isEmpty)
    }

    @Test func aClockTimeWrittenWithAPeriodIsATimeAfterATimeWord() {
        let close = normalizer.values(in: "we close at 5.30")
        #expect(close.first?.readings.contains(.time(5, 30, nil)) == true)
        #expect(close.first?.readings.contains(.number(530)) == true)
        #expect(normalizer.values(in: "it costs 5.30").first?.readings == [.number(530)])
        #expect(normalizer.values(in: "we close at 5.3").first?.readings == [.number(530)])
        #expect(ClaimGrounder(lines: ["we close at 5.30"]).ground("The shop closes at 5:30.").verdict != .unsupported)
        #expect(ClaimGrounder(lines: ["the rate is 5.30"]).ground("The shop closes at 5:30.").reason == .inventedValue)
    }
}

@Suite struct UnsaidMonthRepairTests {
    private let cleaning = ["the cleaning is on Tuesday the fourth at ten fifteen", "Thursday the sixth works"]

    private func repaired(_ statement: String, _ lines: [String]) -> String {
        UnsaidMonthRepair.repaired(statement, transcript: AnalyzedTranscript(lines: lines))
    }

    @Test func aMonthNobodySaidIsTakenOffASaidDay() {
        let statement = "The cleaning moved from Tuesday, October 4th to Thursday, October 6th."
        #expect(repaired(statement, cleaning) == "The cleaning moved from Tuesday, 4th to Thursday, 6th.")
        #expect(repaired(repaired(statement, cleaning), cleaning) == repaired(statement, cleaning))
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: "The cleaning is on Tuesday, October 4th at 10:15."),
                                                   transcriptLines: cleaning)
        #expect(output.summary == "The cleaning is on Tuesday, 4th at 10:15.")
        #expect(output.corrections == [ReasonCode.removedUnsaidMonth.rawValue])
        #expect(output.removedCount == 0)
    }

    @Test func aSaidMonthAnUnsaidDayOrAnUnclearFormStays() {
        #expect(repaired("The cleaning is on Tuesday, October 4th.", ["the cleaning is on Tuesday October fourth"])
            == "The cleaning is on Tuesday, October 4th.")
        #expect(repaired("The cleaning is on Tuesday, October 4th.", ["the cleaning is on Tuesday"]) == "The cleaning is on Tuesday, October 4th.")
        #expect(repaired("The cleaning is on October 4th.", cleaning) == "The cleaning is on October 4th.")
        #expect(repaired("The cleaning is on Tuesday, October 4.", cleaning) == "The cleaning is on Tuesday, October 4.")
        #expect(repaired("", []) == "")
    }
}
