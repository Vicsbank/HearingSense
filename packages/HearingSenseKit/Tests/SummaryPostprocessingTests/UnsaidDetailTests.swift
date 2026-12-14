import Testing
@testable import SummaryPostprocessing

/// Window 10: what a recap adds that nobody said, deleted from the statement (an AM/PM on a clock
/// time, a channel on a message, a last clause about the conversation itself). Every sentence here
/// is synthetic, written for these tests (a choir, a bike shop, a club); none is from an
/// evaluation dialog or a real conversation.

/// The output is the input with characters taken out, in order: nothing added or replaced.
private func onlyDeletes(_ input: String, _ output: String) -> Bool {
    var rest = Substring(input)
    for character in output {
        guard let index = rest.firstIndex(of: character) else { return false }
        rest = rest[rest.index(after: index)...]
    }
    return true
}

private let rehearsal = [
    "the choir rehearsal is at three o'clock in the music room",
    "the hall closes at nine",
    "the bake sale runs from noon to four",
]

@Suite struct UnsaidMeridiemRepairTests {
    private func repaired(_ statement: String, _ lines: [String] = rehearsal) -> String {
        UnsaidMeridiemRepair.repaired(statement, transcript: AnalyzedTranscript(lines: lines))
    }

    @Test func aHalfOfTheDayNobodySaidIsTakenOutAndTheTimeStays() {
        let pairs = [
            ("Choir rehearsal is at 3:00 PM in the music room.", "Choir rehearsal is at 3:00 in the music room."),
            ("The hall closes at 9 PM.", "The hall closes at 9."),
            ("The hall closes at 9 p.m.", "The hall closes at 9."),
            ("The hall closes at 9pm, so plan ahead.", "The hall closes at 9, so plan ahead."),
            ("The hall closes at 9 in the evening.", "The hall closes at 9."),
            // "Noon" is a time of its own: "from noon to four" does not say "p.m." for four.
            ("The bake sale runs from noon to 4 PM.", "The bake sale runs from noon to 4."),
        ]
        for (statement, expected) in pairs {
            let output = repaired(statement)
            #expect(output == expected, "\(statement)")
            #expect(onlyDeletes(statement, output))
            // A second pass changes nothing.
            #expect(repaired(output) == output)
        }
    }

    @Test func aHalfOfTheDayThatWasSaidStays() {
        #expect(repaired("The hall closes at 9 PM.", ["the hall closes at nine p.m."]) == "The hall closes at 9 PM.")
        #expect(repaired("The hall closes at 9 PM.", ["the hall closes at nine in the evening"]) == "The hall closes at 9 PM.")
        #expect(repaired("The hall closes at 9 PM.", ["the hall closes at nine tonight"]) == "The hall closes at 9 PM.")
        // "Noon" is 12 PM and "midnight" 12 AM.
        let meals = ["lunch is served at noon", "the doors lock at midnight"]
        #expect(repaired("Lunch is served at 12 PM.", meals) == "Lunch is served at 12 PM.")
        #expect(repaired("The doors lock at 12 AM.", meals) == "The doors lock at 12 AM.")
        // A part of the day said elsewhere keeps the phrase.
        #expect(repaired("The hall closes at 9 in the evening.", ["the hall closes at nine", "the choir sings there in the evening"])
            == "The hall closes at 9 in the evening.")
    }

    @Test func aRangeWithOneQualifiedEndIsLeftAsItIs() {
        // "From two to five p.m.": that "p.m." is the first time's too.
        let fair = ["the fair runs from two to five p.m."]
        #expect(repaired("The fair runs from 2 PM to 5 PM.", fair) == "The fair runs from 2 PM to 5 PM.")
        #expect(repaired("The fair runs from 2 to 5 PM.", fair) == "The fair runs from 2 to 5 PM.")
    }

    @Test func aHalfOfTheDayInWordsNearTheTimeKeepsIt() {
        // The answer to a question that named the afternoon.
        #expect(repaired("They meet on Thursday at 2 PM.", ["can we meet on Thursday afternoon?", "yes, at two works"])
            == "They meet on Thursday at 2 PM.")
        // The same line names the morning.
        #expect(repaired("The dentist is tomorrow at 9 AM.", ["the dentist is tomorrow morning at nine"])
            == "The dentist is tomorrow at 9 AM.")
    }

    @Test func anEditThatWouldBreakTheSentenceIsNotMade() {
        let deadline = ["the deadline is at five"]
        // A bare number would read as a count: no time word before it, or a noun after it.
        #expect(repaired("The 5 PM deadline is firm.", deadline) == "The 5 PM deadline is firm.")
        #expect(repaired("The deadline is 5 PM.", deadline) == "The deadline is 5 PM.")
        // "H:MM" stays a time on its own.
        #expect(repaired("The deadline is 5:00 PM.", deadline) == "The deadline is 5:00.")
        // The period of "p.m." before a capital may also end a sentence.
        #expect(repaired("The hall closes at 9 p.m. Friday to Sunday.") == "The hall closes at 9 p.m. Friday to Sunday.")
    }

    @Test func aTimeNobodySaidIsLeftToTheGrounder() {
        #expect(repaired("The hall opens at 7 PM.") == "The hall opens at 7 PM.")
        #expect(repaired("The hall closes at 9 PM.", []) == "The hall closes at 9 PM.")
        #expect(repaired("", []) == "")
        // Number words are not edited.
        #expect(repaired("The hall closes at nine PM.") == "The hall closes at nine PM.")
    }

    @Test func thePostprocessorKeepsTheSaidTimeWithoutTheUnsaidHalf() {
        let draft = DraftText(title: "Hall closes at 9 PM",
                              summary: "Choir rehearsal is at 3:00 PM in the music room. The hall closes at 9 PM.",
                              keyPoints: ["The bake sale runs from noon to 4 PM."])
        let output = SummaryPostprocessor().process(draft, transcriptLines: rehearsal)
        #expect(output.summaryStatements == ["Choir rehearsal is at 3:00 in the music room.", "The hall closes at 9."])
        #expect(output.keyPoints == ["The bake sale runs from noon to 4."])
        #expect(output.title == "Hall closes at 9")
        #expect(output.corrections.count(where: { $0 == ReasonCode.removedUnsaidMeridiem.rawValue }) == 4)
        #expect(output.unverifiedStatements.isEmpty)
        #expect(output.removedCount == 0)
        // A correction, never a report of its own: one report per statement.
        #expect(output.reports.count == 3)
    }

    @Test func anEditThatWouldMakeTheStatementACopyIsNotMade() {
        // As the recognizer writes it: without the "PM" the statement would be the spoken sentence.
        let lines = ["The hall closes at 9."]
        #expect(repaired("The hall closes at 9 PM.", lines) == "The hall closes at 9.")
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: "The hall closes at 9 PM."), transcriptLines: lines)
        #expect(output.summary == "The hall closes at 9 PM.")
        #expect(!output.corrections.contains(ReasonCode.removedUnsaidMeridiem.rawValue))
        #expect(output.unverifiedStatements == ["The hall closes at 9 PM."])
        #expect(output.removedCount == 0)
    }
}

private let bikeShop = [
    "the bike shop opens at ten on Saturday",
    "bring the receipt for the repair",
]

@Suite struct TrailingCommentaryTests {
    private func cut(_ statement: String) -> String { SummaryQualityEditor.withoutTrailingCommentary(statement) }

    @Test func aLastClauseAboutTheConversationItselfIsCut() {
        let pairs = [
            ("The bike shop opens at 10 on Saturday, and the chat ended with no further changes to the plan.",
             "The bike shop opens at 10 on Saturday."),
            ("Bring the receipt for the repair; the overall plan remains unchanged from the original conversation.",
             "Bring the receipt for the repair."),
            ("The shop opens at 10, but no other details were mentioned.", "The shop opens at 10."),
            ("The shop opens at 10, and the discussion ended, with nothing else mentioned.", "The shop opens at 10."),
        ]
        for (statement, expected) in pairs {
            #expect(cut(statement) == expected, "\(statement)")
            #expect(onlyDeletes(statement, cut(statement)))
            #expect(cut(expected) == expected)
        }
    }

    @Test func aClauseWithAFactANameAValueOrAModalStays() {
        let kept = [
            "The bike shop opens at 10, and the chat ended with Ada paying for the repair.",
            "The bike shop opens at 10, and the discussion ended at 11.",
            "The bike shop opens at 10, and no further changes to the repair were mentioned.",
            "The bike shop opens at 10; the plan may change after the discussion.",
            "The bike shop opens at 10, and the plan remains unchanged.",
            // Too little would remain.
            "It opens, and the chat ended.",
            "",
        ]
        for statement in kept { #expect(cut(statement) == statement, "\(statement)") }
    }

    @Test func aWholeStatementAboutTheConversationIsFillerButOneWithANumberOrANameIsNot() {
        #expect(SummaryQualityEditor.isFiller(AnalyzedText("The original plan remains unchanged since the earlier discussion.")))
        #expect(SummaryQualityEditor.isFiller(AnalyzedText("Nothing else was mentioned in the final discussion.")))
        for text in ["The plan remains unchanged.", "The plan remains unchanged after the discussion with Ada.",
                     "The discussion ended with 3 tasks left.", "No other changes were mentioned by Ada.",
                     "The repair plan remains unchanged from the discussion."]
        {
            #expect(!SummaryQualityEditor.isFiller(AnalyzedText(text)), "\(text)")
        }
    }

    @Test func thePostprocessorKeepsTheFactAndDropsTheCommentary() {
        let draft = DraftText(title: "", summary: "The bike shop opens at 10 on Saturday, and the chat ended with no further changes to the plan. "
            + "The original plan remains unchanged since the earlier discussion.")
        let output = SummaryPostprocessor().process(draft, transcriptLines: bikeShop)
        #expect(output.summaryStatements == ["The bike shop opens at 10 on Saturday."])
        #expect(output.fillerCount == 1)
        #expect(output.removedCount == 0)
        #expect(output.corrections == [ReasonCode.removedCommentaryClause.rawValue])
        // A statement that said nothing as written stays filler after the cut.
        let empty = SummaryPostprocessor().process(DraftText(title: "", summary: "The plan remains unchanged, and no other details were mentioned."),
                                                  transcriptLines: bikeShop)
        #expect(empty.summaryStatements.isEmpty)
        #expect(empty.fillerCount == 1)
        #expect(empty.corrections.isEmpty)
        // Both edits on one statement, in order.
        let pool = SummaryPostprocessor().process(
            DraftText(title: "", summary: "The pool closes at 6:00 PM, and the chat ended with no further changes to the plan."),
            transcriptLines: ["the pool closes at six"])
        #expect(pool.summary == "The pool closes at 6:00.")
        #expect(pool.corrections == [ReasonCode.removedCommentaryClause.rawValue, ReasonCode.removedUnsaidMeridiem.rawValue])
    }
}

private let club = [
    "the club dues are twelve dollars this term",
    "the coach sends the whole team a reminder on Monday evening",
    "practice moves to the north gym",
]

@Suite struct UnsaidChannelRepairTests {
    private func repaired(_ statement: String, _ lines: [String] = club) -> String {
        UnsaidChannelRepair.repaired(statement, transcript: AnalyzedTranscript(lines: lines))
    }

    @Test func aChannelNobodySaidIsTakenOffTheMessage() {
        let pairs = [
            ("A reminder email goes to the whole team on Monday evening.", "A reminder goes to the whole team on Monday evening."),
            ("The team will get a reminder email on Monday evening.", "The team will get a reminder on Monday evening."),
            ("The email reminder goes out on Monday evening.", "The reminder goes out on Monday evening."),
            ("A text reminder goes out on Monday.", "A reminder goes out on Monday."),
        ]
        for (statement, expected) in pairs {
            #expect(repaired(statement) == expected, "\(statement)")
            #expect(onlyDeletes(statement, repaired(statement)))
            #expect(repaired(expected) == expected)
        }
        // The article still fits: "an update".
        #expect(repaired("An email update goes out on Monday.", ["there will be an update on Monday"]) == "An update goes out on Monday.")
        // The channel was said, but for another matter far from the message.
        let far = ["email the coach about the trophy", "the bus leaves at noon", "lunch is at one", "bring a water bottle",
                   "the coach sends a reminder on Monday"]
        #expect(repaired("A reminder email goes out on Monday.", far) == "A reminder goes out on Monday.")
    }

    @Test func aChannelSaidInOtherWordsStays() {
        #expect(repaired("A reminder message is due on Monday.", ["text me a reminder on Monday"]) == "A reminder message is due on Monday.")
        #expect(repaired("The reminder message will be sent.", ["the coach sends a text reminder"]) == "The reminder message will be sent.")
        #expect(repaired("A reminder email goes out on Monday.", ["the coach sends a reminder on Monday", "probably through the school app"])
            == "A reminder email goes out on Monday.")
        #expect(repaired("A reminder email goes out on Monday.", ["the coach sends a reminder on Monday", "or emails it, whichever"])
            == "A reminder email goes out on Monday.")
    }

    @Test func aMessageNobodySaidOrAnUnsafeEditStays() {
        // No reminder was said: the channel cannot be tied to anything.
        #expect(repaired("A reminder email goes out on Monday.", ["the coach lets everyone know on Monday"])
            == "A reminder email goes out on Monday.")
        for statement in ["An email reminder goes out on Monday.", "The reminder email address is on the flyer.",
                          "Reminder emails go out on Monday.", "The coach will email a reminder on Monday.", ""]
        {
            #expect(repaired(statement) == statement, "\(statement)")
        }
    }

    @Test func thePostprocessorKeepsTheMessageWithoutTheUnsaidChannel() {
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: "A reminder email goes to the whole team on Monday evening."),
                                                   transcriptLines: club)
        #expect(output.summary == "A reminder goes to the whole team on Monday evening.")
        #expect(output.corrections == [ReasonCode.removedUnsaidChannel.rawValue])
        #expect(output.removedCount == 0)
    }
}

/// Privacy: what the edits leave for diagnostics is codes and counts only.
@Suite struct UnsaidDetailPrivacyTests {
    @Test func editsLeaveCodesOnly() {
        let lines = rehearsal + bikeShop + club
        let draft = DraftText(title: "Hall closes at 9 PM",
                              summary: "The hall closes at 9 PM, and the chat ended with no further changes to the plan. "
                                  + "A reminder email goes to the whole team on Monday evening.",
                              keyPoints: ["The original plan remains unchanged since the earlier discussion."])
        let output = SummaryPostprocessor().process(draft, transcriptLines: lines)
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(output.corrections.allSatisfy(codes.contains))
        #expect(output.reports.allSatisfy { codes.contains($0.reason) })
        #expect(output.reasonCounts.keys.allSatisfy(codes.contains))
        for code in [ReasonCode.removedUnsaidMeridiem, .removedCommentaryClause, .removedUnsaidChannel] {
            #expect(output.corrections.contains(code.rawValue))
        }
        // No code carries a word of the conversation.
        let spoken = Set(lines.flatMap { SummaryText.words(in: $0) })
        for code in output.corrections + output.reports.map(\.reason) {
            #expect(!code.split(separator: "_").contains { spoken.contains(String($0)) && $0.count > 4 })
        }
        // Every kept word was a word of the draft.
        let written = Set(SummaryText.words(in: draft.title + " " + draft.summary + " " + draft.keyPoints.joined(separator: " ")))
        for statement in output.summaryStatements + output.keyPoints + [output.title] {
            #expect(SummaryText.words(in: statement).allSatisfy(written.contains))
        }
        // The same input gives the same output.
        #expect(SummaryPostprocessor().process(draft, transcriptLines: lines) == output)
    }
}
