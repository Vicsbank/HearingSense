import Foundation
import Testing
@testable import SummaryPostprocessing

/// Window 10, second round: more clock-time forms of the speech recognizer ("8.30", "Thursday at
/// 345 works", "Tuesday the 4th of 1015", "at 5 instead of 430") and a short reply that opens with
/// one ("815 is fine."). Every sentence here is synthetic, written for these tests (a swim lesson,
/// a shuttle, a table booking …); none is from an evaluation dialog or a real conversation.
@Suite struct RecognizedNumberFormTests {
    private func repaired(_ text: String) -> String { RecognizedClockTimeRepair.repaired(text) }

    /// The output is the input with colons written in: inserted between hour and minutes, or in place
    /// of the period of "8.30". No other character changed, none added or removed.
    private func onlyClockColons(_ input: String, _ output: String) -> Bool {
        let before = Array(input), after = Array(output)
        var i = 0, j = 0
        while j < after.count {
            if i < before.count, before[i] == after[j] {
                i += 1
                j += 1
                continue
            }
            guard after[j] == ":" else { return false }
            if i < before.count, before[i] == "." { i += 1 }
            j += 1
        }
        return i == before.count
    }

    private var repairedPairs: [(String, String)] {
        [
            // The period between hour and minutes.
            ("We meet next Monday at 8.30.", "We meet next Monday at 8:30."),
            ("The pharmacy closes at 5.30, so hurry.", "The pharmacy closes at 5:30, so hurry."),
            ("The film runs from 7.15 to 9.45 tonight.", "The film runs from 7:15 to 9:45 tonight."),
            ("Lunch is until 12.45.", "Lunch is until 12:45."),
            ("Come by around 10.30 tomorrow.", "Come by around 10:30 tomorrow."),
            // A time right after a day takes a few more followers.
            ("Thursday at 345 works better for us.", "Thursday at 3:45 works better for us."),
            ("Booked for Friday, the 9th at 1015 with Dr. Amari.", "Booked for Friday, the 9th at 10:15 with Dr. Amari."),
            ("Tomorrow at 830 is fine.", "Tomorrow at 8:30 is fine."),
            ("Sunday by 1145 would be ideal.", "Sunday by 11:45 would be ideal."),
            // "at" heard as "of" after a day of the month of a weekday.
            ("The cleaning is on Monday the 3rd of 1130.", "The cleaning is on Monday the 3rd of 11:30."),
            ("It is Friday, the twelfth of 945.", "It is Friday, the twelfth of 9:45."),
            // A time given in place of another.
            ("Practice starts at 5 instead of 430 and ends at 630.", "Practice starts at 5 instead of 4:30 and ends at 6:30."),
            ("The bus now leaves at 715 instead of 645.", "The bus now leaves at 7:15 instead of 6:45."),
            ("We eat at 6 pm rather than 730.", "We eat at 6 pm rather than 7:30."),
            ("Pickup is at noon instead of 1230.", "Pickup is at noon instead of 12:30."),
            ("It opens at five instead of 545, then closes.", "It opens at five instead of 5:45, then closes."),
            // Already repaired by the first round: "and" with no number after it.
            ("The shuttle leaves Millbrook at 755 and we arrive at 9.", "The shuttle leaves Millbrook at 7:55 and we arrive at 9."),
        ]
    }

    @Test func newRecognizerFormsAreWrittenAsTimes() {
        for (input, expected) in repairedPairs {
            let output = repaired(input)
            #expect(output == expected, "\(input)")
            #expect(output != input && onlyClockColons(input, output), "\(input)")
        }
    }

    @Test func repairingTwiceChangesNothing() {
        for (input, _) in repairedPairs {
            let once = repaired(input)
            #expect(repaired(once) == once, "\(input)")
        }
        let lines = "Thursday at 345 works.\nIt is Monday the 3rd of 1130.\r\nWe close at 5.30 tonight."
        #expect(repaired(lines) == "Thursday at 3:45 works.\nIt is Monday the 3rd of 11:30.\r\nWe close at 5:30 tonight.")
        #expect(repaired(repaired(lines)) == repaired(lines))
    }

    @Test func decimalsThatMayBePricesRatesOrMeasuresStay() {
        let unchanged = [
            "The rate is at 8.15 now.", "Petrol is priced at 1.45.", "Interest stays at 4.25.",
            // A currency sign anywhere in the line keeps every "8.30" of it.
            "The fare is $4 and the bus leaves at 7.30.", "We ran 5.25 kilometres by 6.15.", "The score was 8.30 at halftime.",
            "The price went from 1.15 to 2.45.", "Each ticket is 7.30 at the door.",
            // Not a clock time: a whole hour, a leading zero, one minute digit, hour 13.
            "We are at 8.00 now.", "Meet at 08.30.", "Meet at 8.3.", "Meet at 13.30.", "Meet at 8.30.15.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func aDayDoesNotMakeACountOrARoomATime() {
        let unchanged = [
            // Minutes that are no multiple of five, a noun, a number after it, no day.
            "Thursday at 214 works for the room.", "Thursday at 345 people came.", "Thursday at 345 with 20 guests.",
            "Thursday at 345 is 2 hours away.", "Meet at 345 works too.", "Thursday priced at 345 is fine.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func ofIsATimeOnlyAfterADayOfAWeekday() {
        let unchanged = [
            "She came 4th of 1015 runners.", "It is the 4th of 1015.", "On Tuesday the 4th of 1015 people voted.",
            "Tuesday the 4th of 1200.", "A share of 1015 went to the club.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func insteadOfNeedsATimeOnBothSides() {
        let unchanged = [
            "We need 5 instead of 430 chairs.", "The team scored 230 instead of 145.", "It costs $5 instead of $430.",
            "Start at 5 instead of 430 people.", "Prices rose at 5 instead of 430.", "Meet at 5. Instead of 430 we can do 6.",
            "Use room 5 instead of 430.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func aReplyOrADepartureNamedByItsTimeIsLeftToTheChecks() {
        // One utterance at a time: a number that opens one can be anything; "the 715 to …" can be a route.
        #expect(repaired("905 is fine.") == "905 is fine.")
        #expect(repaired("the 715 to Lakeport is now leaving at 740.") == "the 715 to Lakeport is now leaving at 7:40.")
    }

    /// The fault this repairs: against the recognized lines a correct time is an invented value;
    /// against the repaired lines the same statements are kept.
    @Test func theGrounderFindsTheNewForms() {
        let recognized = ["The swim lesson is on Tuesday the 2nd of 1015.", "Thursday at 345 works better for us.",
                          "The pool closes at 5.30 on Thursdays."]
        let lines = recognized.map(RecognizedClockTimeRepair.repaired)
        #expect(lines == ["The swim lesson is on Tuesday the 2nd of 10:15.", "Thursday at 3:45 works better for us.",
                          "The pool closes at 5:30 on Thursdays."])
        let draft = DraftText(title: "", summary: "The swim lesson on Tuesday the 2nd was at 10:15. The family prefers Thursday at 3:45. "
            + "On Thursdays the pool shuts at 5:30.")
        let processor = SummaryPostprocessor()
        let raw = processor.process(draft, transcriptLines: recognized)
        #expect(!raw.summary.contains("10:15") && !raw.summary.contains("3:45"))
        #expect(raw.corrections.contains(ReasonCode.inventedValue.rawValue))
        // "at 5.30" was already read as a time by the parser.
        #expect(raw.summary.contains("5:30"))
        let fixed = processor.process(draft, transcriptLines: lines)
        #expect(fixed.summary.contains("10:15") && fixed.summary.contains("3:45") && fixed.summary.contains("5:30"))
        #expect(!fixed.corrections.contains(ReasonCode.inventedValue.rawValue))
    }
}

/// Window 10: "815 is fine." right after an utterance with a clock time is that time as well as the
/// number, for the grounder only (`RecognizedClockTimeRepair.replyClockTime`).
@Suite struct RecognizedReplyClockTests {
    private func grounded(_ lines: [String], _ statement: String) -> GroundingResult {
        ClaimGrounder(lines: lines).ground(statement)
    }

    @Test func aShortReplyAfterAClockTimeIsThatTime() {
        let result = grounded(["Is 7:30 too late for the table?", "845 is fine."], "The table is at 8:45.")
        #expect(result.verdict != .unsupported)
        #expect(result.reason != .inventedValue)
        let reply = AnalyzedTranscript(lines: ["Is 7:30 too late for the table?", "845 is fine."]).lines[1].values
        #expect(reply.count == 1)
        // The number stays a reading.
        #expect(reply.first?.readings == [.number(84500), .time(8, 45, nil)])
        let answered = AnalyzedTranscript(lines: ["Can we do 7:30?", "Yes, 8.45 works."]).lines[1].values
        #expect(answered.first?.readings == [.number(845), .time(8, 45, nil)])
    }

    @Test func anythingElseStaysANumber() {
        let cases: [[String]] = [
            // No clock time before it.
            ["Which room do you want?", "845 is fine."],
            // Minutes that are no multiple of five; a long utterance; not its first word; a noun after it.
            ["Is 7:30 too late?", "844 is fine."],
            ["Is 7:30 too late?", "845 is fine but we need a bigger table please."],
            ["Is 7:30 too late?", "We are 845 strong."],
            ["Is 7:30 too late?", "845 people are coming."],
            // Missing speech in between.
            ["Is 7:30 too late?", "[some speech here could not be transcribed]", "845 is fine."],
        ]
        for lines in cases {
            let minutes = lines.last == "844 is fine." ? "8:44" : "8:45"
            #expect(grounded(lines, "The table is at \(minutes).").reason == .inventedValue, "\(lines)")
        }
        // A reply makes no next reply: only a time said before it counts.
        let chain = AnalyzedTranscript(lines: ["Is 7:30 too late?", "845 is fine.", "915 works too."])
        #expect(chain.lines[2].values.first?.readings == [.number(91500)])
        // A recap statement is never read this way.
        #expect(AnalyzedText("845 is fine.").values.first?.readings == [.number(84500)])
    }

    @Test func thePostprocessorKeepsTheTimeOfTheReply() {
        let lines = ["We can seat you at 7:30 or later tonight.", "815 is fine."]
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: "The table is booked for 8:15."), transcriptLines: lines)
        #expect(output.summary.contains("8:15"))
        #expect(!output.corrections.contains(ReasonCode.inventedValue.rawValue))
        let unrelated = SummaryPostprocessor().process(DraftText(title: "", summary: "The table is booked for 8:15."),
                                                      transcriptLines: ["Which table do you want?", "815 is fine."])
        #expect(unrelated.corrections.contains(ReasonCode.inventedValue.rawValue))
    }
}
