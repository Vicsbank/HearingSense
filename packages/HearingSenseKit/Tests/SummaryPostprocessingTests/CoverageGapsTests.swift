import Foundation
import Testing
@testable import SummaryPostprocessing

/// Window 10: transcript lines with a time, date, money, count, code or name that no kept statement
/// covers (`CoverageGaps`). Every line here is synthetic, written for these tests (a vet visit, a
/// bake sale, a recital …); none is from an evaluation dialog or a real conversation.
@Suite struct CoverageGapsTests {
    private let visit = [
        "Good morning, Harbor Vet Clinic, this is Nell speaking.",
        "Hi, I need to move the checkup for my dog Pepper. It is on Wednesday the 9th at 2:15.",
        "I can offer Friday the 11th at 4:30 or Saturday at 9:45.",
        "Friday at 4:30 works better.",
        "Done, Pepper is now booked for Friday the 11th at 4:30 with Dr. Lindqvist.",
        "Is parking still $5?",
        "No, parking is free now.",
        "[some speech here could not be transcribed]",
        "Do we need to bring the vaccine records?",
        "Yes, and the visit costs $65.",
    ]
    private let keptVisit = ["Pepper's checkup is now on Friday the 11th at 4:30.", "The vaccine records must be brought."]

    private func gaps(_ statements: [String], _ lines: [String], participants: Set<String> = [], limit: Int = CoverageGaps.defaultLimit)
        -> [CoverageGap]
    {
        CoverageGaps.find(statements: statements, transcriptLines: lines, participants: participants, limit: limit)
    }

    @Test func uncoveredMoneyComesBeforeAnUncoveredName() {
        // The old day, the alternatives not taken, the greeting, the self-introduction, the questions,
        // the replaced parking price and the missing speech are no gaps.
        #expect(gaps(keptVisit, visit) == [
            CoverageGap(line: 6, kinds: [.money], priority: 111, contextLines: [5, 6]),
            CoverageGap(line: 9, kinds: [.money], priority: 111, contextLines: [8, 9]),
            CoverageGap(line: 4, kinds: [.name], priority: 11, contextLines: [4]),
        ])
        #expect(gaps(keptVisit, visit, limit: 2).map(\.line) == [6, 9])
        #expect(gaps(keptVisit, visit, limit: 0).isEmpty)
    }

    @Test func aFactSaidOnSeveralLinesCountsOnceOnTheRichestLine() {
        // Nothing kept: Friday, the 11th, 4:30 and Pepper are on lines 2, 3 and 4; line 4 says the most.
        #expect(gaps([], visit) == [
            CoverageGap(line: 4, kinds: [.time, .date, .name], priority: 135, contextLines: [4]),
            CoverageGap(line: 6, kinds: [.money], priority: 111, contextLines: [5, 6]),
            CoverageGap(line: 9, kinds: [.money], priority: 111, contextLines: [8, 9]),
        ])
        let recital = ["The recital is at 6:45 on Thursday in the east hall.", "Thursday works."]
        #expect(gaps([], recital) == [CoverageGap(line: 0, kinds: [.time, .date], priority: 122, contextLines: [0])])
        // A value the recap has is no gap anywhere it is said.
        #expect(gaps(["The recital is at 6:45 on Thursday."], recital).isEmpty)
    }

    @Test func aValueTheSpeechReplacedIsNoGap() {
        // In the same line: "6:15 instead of 5:45".
        let practice = ["Practice starts at 6:15 instead of 5:45 and ends at 7:30."]
        #expect(gaps(["Practice starts at 6:15."], practice) == [CoverageGap(line: 0, kinds: [.time], priority: 111, contextLines: [0])])
        #expect(gaps(["Practice starts at 6:15 and ends at 7:30."], practice).isEmpty)
        // In a later line: the old time is no gap where it was first said either.
        let sale = ["The bake sale starts at 3:30 on Friday.", "Sorry, the bake sale starts at 4:15, not 3:30."]
        #expect(gaps(["The bake sale is on Friday."], sale) == [CoverageGap(line: 1, kinds: [.time], priority: 111, contextLines: [1])])
    }

    @Test func aQuestionIsNeverAGapButItsAnswerCanBe() {
        let chairs = ["Do we still need twelve chairs?", "No, eight chairs are enough."]
        #expect(gaps([], chairs) == [CoverageGap(line: 1, kinds: [.quantity], priority: 11, contextLines: [0, 1])])
        // Answered or not, what a question says is not settled by it.
        #expect(gaps([], ["Is the recital still on the 14th?", "Yes, it is."]).isEmpty)
        #expect(gaps([], ["Got it, the recital is on the 14th. Is that still the plan?", "Not yet."]).isEmpty)
        // A question inside a line: its time is no gap, the rest of the line can be.
        #expect(gaps([], ["Thanks. Can we keep the 3:15 slot? The new room is C 7."])
            == [CoverageGap(line: 0, kinds: [.code], priority: 11, contextLines: [0])])
        // The recognizer split a question off: its second half, answered with a "yes", is no gap either.
        #expect(gaps([], ["Shall I book you in for Friday?", "Leaving on the 20th.", "Yes, that's right."]).isEmpty)
        #expect(gaps([], ["Shall I book you in for Friday?", "Leaving on the 20th."])
            == [CoverageGap(line: 1, kinds: [.date], priority: 111, contextLines: [0, 1])])
    }

    @Test func aValueChangedLaterIsNoGapAndTheFinalOneCanBe() {
        // "Oh wait, no, sorry" two lines on changes the 8th; the final dates are on the last line.
        let cabin = ["I'd like a cabin for two nights from the 8th.", "Arriving on the 8th, leaving on the 10th?",
                     "Yes. Oh wait, no, sorry, from the 9th. So leaving on the 11th.", "Ninth to eleventh, two nights."]
        #expect(gaps([], cabin) == [CoverageGap(line: 3, kinds: [.date, .quantity], priority: 123, contextLines: [2, 3])])
        // In the same line: "say six. No, actually, five thirty".
        #expect(gaps([], ["Let's say six. No, actually, five thirty, because the hall closes early."])
            == [CoverageGap(line: 0, kinds: [.time], priority: 111, contextLines: [0])])
        // The next line replaces the day and the hours: "Could it be Thursday instead?"
        let plumber = ["The plumber can come on Tuesday between ten and noon.", "I teach until two on Tuesdays. Could it be Thursday instead?",
                       "Thursday works, at nine."]
        #expect(gaps([], plumber) == [CoverageGap(line: 2, kinds: [.time, .date], priority: 122, contextLines: [1, 2])])
        // A cue word for something else changes nothing: "no rush" is no "no".
        #expect(gaps([], ["The review is on Thursday at 9:30.", "Okay, no rush then."])
            == [CoverageGap(line: 0, kinds: [.time, .date], priority: 122, contextLines: [0])])
    }

    @Test func participantsGreetingsAndSelfIntroductionsAreNoNames() {
        let ladder = ["On Sunday Theo will bring the ladder."]
        #expect(gaps([], ladder).first?.kinds == [.date, .name])
        #expect(gaps([], ladder, participants: ["theo"]).first?.kinds == [.date])
        #expect(gaps(["The ladder comes on Sunday."], ladder, participants: ["theo"]).isEmpty)
        // "Hi Marta," and "this is Owen speaking" name the people talking; the practice is a fact.
        let crown = ["Hi Marta, this is Owen speaking.", "Your crown is ready at Lakeside Dental."]
        #expect(gaps([], crown) == [CoverageGap(line: 1, kinds: [.name], priority: 11, contextLines: [1])])
        #expect(gaps(["The crown is ready at Lakeside Dental."], crown).isEmpty)
        // Small talk says nothing: "today" in "how are you today?" is no date to complete.
        let plumber = ["Hi Dana, how are you today?", "Fine, thanks. The plumber comes on Friday."]
        #expect(gaps([], plumber) == [CoverageGap(line: 1, kinds: [.date], priority: 111, contextLines: [1])])
    }

    @Test func codesAreCoveredAsWrittenOrAsLetterAndNumber() {
        let meeting = ["Let's meet in room C 14 on Monday.", "The spare key is in locker 27."]
        #expect(gaps(["The meeting is on Monday in room C14."], meeting)
            == [CoverageGap(line: 1, kinds: [.code], priority: 11, contextLines: [1])])
        #expect(gaps(["The meeting is on Monday in room C14.", "The spare key is in locker 27."], meeting).isEmpty)
        // The number of a code is no count of its own.
        #expect(gaps(["The spare key is in locker 27."], ["The spare key is in locker 27."]).isEmpty)
    }

    @Test func emptyMissingOrUnknownInputGivesNoGap() {
        #expect(gaps([], []).isEmpty)
        #expect(gaps([], ["[some speech here could not be transcribed]"]).isEmpty)
        #expect(gaps([], ["Good morning, Harbor Vet Clinic."]).isEmpty)
        #expect(CoverageGaps.contextLines(forLine: 5, transcriptLines: ["One line only."]).isEmpty)
    }

    @Test func contextIsTheLineBeforeAShortAnswerAndTheAnswerToAQuestion() {
        let lines = ["Do you need anything else?", "Yes, just the forms.", "The forms are due on Friday at the front desk downstairs."]
        #expect(CoverageGaps.contextLines(forLine: 0, transcriptLines: lines) == [0, 1])
        #expect(CoverageGaps.contextLines(forLine: 1, transcriptLines: lines) == [0, 1])
        #expect(CoverageGaps.contextLines(forLine: 2, transcriptLines: lines) == [2])
        #expect(CoverageGaps.contextLines(forLine: 1, transcriptLines: ["[some speech here could not be transcribed]", "Yes."]) == [1])
    }

    @Test func theResultIsDeterministic() {
        #expect(gaps([], visit) == gaps([], visit))
        #expect(gaps(keptVisit, visit) == gaps(keptVisit, visit))
    }

    /// Privacy: a gap holds line indices, kinds and a priority, never text.
    @Test func aGapHoldsNoText() {
        for gap in gaps([], visit) {
            for child in Mirror(reflecting: gap).children {
                #expect(!(child.value is String) && !(child.value is Substring) && !(child.value is [String]), "\(child.label ?? "")")
            }
        }
    }

    #if os(macOS)
    /// Privacy: the gap finder is pure. Its source writes nothing anywhere (no logging, files or
    /// defaults), so no transcript text can leave memory through it.
    @Test func theGapFinderWritesNothingAnywhere() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SummaryPostprocessing/CoverageGaps.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        #expect(text.contains("public enum CoverageGaps"))
        for banned in ["print(", "debugPrint(", "dump(", "NSLog", "os_log", "Logger", "OSLog", "FileManager", "UserDefaults", ".write("] {
            #expect(!text.contains(banned), "\(banned)")
        }
    }
    #endif
}
