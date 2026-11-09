import Foundation
import Testing
@testable import SummaryPostprocessing

/// Window 10: clock times the speech recognizer wrote as bare numbers ("at 815"). Synthetic
/// sentences only (the two field-trip lines are the Mac recognizer's output for a fictional
/// text-to-speech dialog); nothing here comes from a real conversation.
@Suite struct RecognizedClockTimeRepairTests {
    private func repaired(_ text: String) -> String { RecognizedClockTimeRepair.repaired(text) }

    /// Nothing but `colons` colons was inserted: every other character is as it was, and no
    /// half of the day was added.
    private func onlyColonsInserted(_ input: String, _ output: String, colons: Int) -> Bool {
        output.count == input.count + colons && output.filter { $0 != ":" } == input.filter { $0 != ":" }
    }

    private let departure = "Yes, the buses lead from the front entrance at 815, so students should be in room 214 by 8."
    private let back = "We should be back at school by 230 before pickup."

    private var repairedPairs: [(String, String)] {
        [
            (departure, "Yes, the buses lead from the front entrance at 8:15, so students should be in room 214 by 8."),
            (back, "We should be back at school by 2:30 before pickup."),
            ("The library is open from 815 to 930 on Monday.", "The library is open from 8:15 to 9:30 on Monday."),
            ("Office hours are between 1045 and 1130.", "Office hours are between 10:45 and 11:30."),
            ("Practice runs from 1145 until 1215, then lunch.", "Practice runs from 11:45 until 12:15, then lunch."),
            ("The dentist is at 945 am tomorrow.", "The dentist is at 9:45 am tomorrow."),
            ("Pickup is at 315 p.m. today.", "Pickup is at 3:15 p.m. today."),
            ("The call is at 1030 PM.", "The call is at 10:30 PM."),
            ("We start at 1015 sharp.", "We start at 10:15 sharp."),
            ("Lunch ends by 1245.", "Lunch ends by 12:45."),
            ("The shuttle comes at 745", "The shuttle comes at 7:45"),
            ("Come by around 430 tonight.", "Come by around 4:30 tonight."),
            ("Wake up around 630 tomorrow morning.", "Wake up around 6:30 tomorrow morning."),
            ("The game starts at 705 in the evening.", "The game starts at 7:05 in the evening."),
            ("Doors open at 645 this Friday!", "Doors open at 6:45 this Friday!"),
            ("Back by 230\nthen home", "Back by 2:30\nthen home"),
            ("Back by 230\r\nthen home", "Back by 2:30\r\nthen home"),
        ]
    }

    @Test func theRecognizedFieldTripTimesAreWrittenAsTimes() {
        #expect(repaired(departure) == "Yes, the buses lead from the front entrance at 8:15, so students should be in room 214 by 8.")
        #expect(repaired(back) == "We should be back at school by 2:30 before pickup.")
        // Room 214 and the whole hour "8" stay as they were.
        #expect(repaired(departure).contains("room 214 by 8."))
    }

    @Test func rangesMeridiemsAndFourDigitHoursAreRepairedAsSaid() {
        for (input, expected) in repairedPairs {
            let output = repaired(input)
            #expect(output == expected, "\(input)")
            let colons = expected.count - input.count
            #expect(colons >= 1 && onlyColonsInserted(input, output, colons: colons), "\(input)")
        }
    }

    @Test func repairingTwiceChangesNothingAndTheRestIsByteIdentical() {
        for (input, _) in repairedPairs {
            let once = repaired(input)
            #expect(repaired(once) == once, "\(input)")
        }
        let line = "Café closes — we leave at 845\tthen walk  by 1130 before “lunch”."
        #expect(repaired(line) == "Café closes — we leave at 8:45\tthen walk  by 11:30 before “lunch”.")
        #expect(onlyColonsInserted(line, repaired(line), colons: 2))
        #expect(repaired("") == "")
        #expect(repaired("See you at noon.") == "See you at noon.")
        #expect(repaired("Meet at 8:15, then at 9:30.") == "Meet at 8:15, then at 9:30.")
    }

    @Test func aRangeWithOneEndThatDoesNotQualifyStaysWhole() {
        for text in ["The shift runs from 815 to 1330.", "Seats go from 1200 until 230 tonight.",
                     "Between 145 and 155 people came.", "Prices rose from 120 to 150.",
                     "The class grew from 115 to 145 students.", "We have letters from 1150 students.",
                     "Open from 815 on Monday."]
        {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func addressesCountsMoneyAndIdentifiersStay() {
        let unchanged = [
            // Addresses and rooms.
            "She lives at 815 Main Street.", "The office is at 214 Elm Road.", "Please wait in room 214.",
            "Meet me at 214 on the second floor.", "Meet me at 214 in the science wing.",
            // Counts, margins and prices.
            "The gym fits about 230 people.", "We expect around 150.", "There were about 145 before lunch.",
            "The petition needs signatures by 1015 people.", "The fundraiser grew by 230 before the deadline.",
            "Sales grew by about 150 before Friday.", "Our team won by 115.", "The jacket is priced at 245.",
            "The room is 12 by 150.", "We raised 230 dollars by Friday.",
            // Money, percentages, ordinals.
            "The order costs $815 at the door.", "Tickets are at $230 tonight.", "Attendance is at 115% today.",
            "Attendance is at 115 % today.", "They finished at 215th place.",
            // Flight, bus and gate numbers; the same digits used as a code elsewhere in the line.
            "Flight 815 lands at noon.", "Take bus 230 to the museum.", "Gate 815 opens at 815.",
            "We are in room 214, so meet at 214.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func invalidClockValuesWholeHoursAndYearsStay() {
        let unchanged = [
            "Meet at 860.", "Meet at 1330.", "Meet at 0815.", "Meet at 1260.", "Meet at 015.", "Meet at 81.",
            "Meet at 81500.", "Doors open at 800 tonight.", "Forms are due by 1000.", "Lunch is at 1200.",
            "The school opened in 2026.", "We have lived here since 1999.", "The bridge is done by 2030.",
            "Prices went from 1990 to 2000 levels.",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func digitsTouchingPunctuationOrOtherNumbersStay() {
        let unchanged = [
            "The rate is at 8.15 now.", "We sold out by 1,215.", "Meet at 815-930.", "Meet at 815/930.", "Meet at 815:30.",
            "The vans leave at 815, 845 and 930.", "The vans leave at 815 and 930.", "The vans leave at 815 930.",
            "Rooms open by 230, 240 and 250.", "Call us (at 815) today.", "Ask at #815.", "Meet at 815am.",
            "Meet at, 815 then.", "Meet at 815...",
            // A line break ends the context: "at" on one line does not reach a number on the next.
            "Meet me at\n815 people came",
        ]
        for text in unchanged {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    @Test func otherLanguagesPassUnchanged() {
        for text in ["Nos vemos a las 815 mañana.", "Wir treffen uns um 815.", "On se voit à 815.", "我们八点 815 见面。", "明天 at 815 见面"] {
            #expect(repaired(text) == text, "\(text)")
        }
    }

    /// The fault this repairs: against the recognized lines a correct time is an invented value;
    /// against the repaired lines the same statements are kept.
    @Test func theGrounderFindsTheRepairedTimes() {
        let lines = [departure, back]
        let draft = DraftText(title: "", summary: "The buses leave at 8:15 from the front entrance. School return is by 2:30 before pickup.")
        let processor = SummaryPostprocessor()
        let recognized = processor.process(draft, transcriptLines: lines)
        #expect(!recognized.summary.contains("8:15") && !recognized.summary.contains("2:30"))
        #expect(recognized.corrections.contains(ReasonCode.inventedValue.rawValue))
        let fixed = processor.process(draft, transcriptLines: lines.map(RecognizedClockTimeRepair.repaired))
        #expect(fixed.summary.contains("8:15") && fixed.summary.contains("2:30"))
        #expect(!fixed.corrections.contains(ReasonCode.inventedValue.rawValue))
    }

    /// Every word that can trigger a repair is a time preposition of the normalizer, so the
    /// grounder reads the repaired value as a time as well.
    @Test func theTriggerWordsAreTimePrepositionsOfTheNormalizer() {
        let triggers = RecognizedClockTimeRepair.prepositions.union(RecognizedClockTimeRepair.hedges)
            .union(RecognizedClockTimeRepair.ranges.keys)
        #expect(triggers.isSubset(of: EnglishNormalizer.timePrepositions))
    }

    #if os(macOS)
    /// Privacy: the repair is pure. Its source writes nothing anywhere (no logging, files or
    /// defaults), so no transcript text can leave memory through it.
    @Test func theRepairWritesNothingAnywhere() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SummaryPostprocessing/RecognizedClockTimeRepair.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        #expect(text.contains("public enum RecognizedClockTimeRepair"))
        for banned in ["print(", "debugPrint(", "dump(", "NSLog", "os_log", "Logger", "OSLog", "FileManager", "UserDefaults", ".write("] {
            #expect(!text.contains(banned), "\(banned)")
        }
    }
    #endif
}
