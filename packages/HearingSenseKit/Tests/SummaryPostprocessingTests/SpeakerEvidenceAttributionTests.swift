import Foundation
import Testing
@testable import SummaryPostprocessing

/// Speaker diarization joined to the checked recap (`SpeakerEvidenceAttribution`): who said the
/// lines that support each kept statement, taken from the grounding's evidence lines (never from the
/// model), and fail closed. Every case runs the real `SummaryPostprocessor`. Every sentence here is
/// synthetic, written for these tests (a school fair, a chess club, a team meeting); none is from an
/// evaluation dialog or a real conversation.

/// Two utterances, each with one plain fact.
private let fairLines = ["the science fair booth needs volunteers from the robotics club", "the banner gets bright paint and glitter"]
private let booth = "The science fair booth needs robotics club volunteers."
private let banner = "The banner gets bright paint."
private let glitter = "Glitter goes on the banner."
/// One fact said over two utterances.
private let snackLines = ["the snack stand sells lemonade", "and popcorn"]
private let snacks = "The snack stand sells lemonade and popcorn."
/// A whole spoken sentence, its copy in a draft, and a checked restatement of it.
private let chessLine = "the chess club practices new openings during lunch"
private let chessCopy = "The chess club practices new openings during lunch."
private let chessRestated = "During lunch, the chess club practices new openings."

private func said(_ statement: String, keyPoint: Bool = false, by speakers: [Int]) -> AttributedStatement {
    AttributedStatement(statement: statement, isKeyPoint: keyPoint, speakers: speakers)
}

/// The one report that keeps `text` in its list (nil: none, or more than one).
private func keepingReport(_ output: PostprocessingOutput, _ text: String, isKeyPoint: Bool = false) -> StatementReport? {
    let reports = output.reports.filter { $0.text == text && $0.isKeyPoint == isKeyPoint && !$0.verdict.removesStatement }
    return reports.count == 1 ? reports.first : nil
}

@Suite struct SpeakerEvidenceAttributionTests {
    let postprocessor = SummaryPostprocessor()

    private var fair: PostprocessingOutput {
        postprocessor.process(DraftText(title: "", summary: booth + " " + banner), transcriptLines: fairLines)
    }

    @Test func aStatementSupportedByOneUtteranceGetsThatUtterancesSpeaker() throws {
        let output = fair
        #expect(output.summaryStatements == [booth, banner])
        let boothReport = try #require(keepingReport(output, booth))
        #expect(boothReport.verdict == .supported)
        #expect(boothReport.evidenceLines == [0])
        let bannerReport = try #require(keepingReport(output, banner))
        #expect(bannerReport.verdict == .supported)
        #expect(bannerReport.evidenceLines == [1])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 1]) == [said(booth, by: [2]), said(banner, by: [1])])
    }

    @Test func aStatementWhoseEvidenceSpansTwoSpeakersGetsBothInAscendingOrder() throws {
        let output = postprocessor.process(DraftText(title: "", summary: snacks), transcriptLines: snackLines)
        let report = try #require(keepingReport(output, snacks))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines == [0, 1])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 1]) == [said(snacks, by: [1, 2])])
        // One voice said both lines: one speaker.
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 2]) == [said(snacks, by: [2])])
    }

    @Test func anEvidenceLineWithoutAKnownSpeakerLeavesTheStatementUnattributed() {
        let output = postprocessor.process(DraftText(title: "", summary: snacks), transcriptLines: snackLines)
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, nil]).isEmpty)
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [nil, 2]).isEmpty)
        // Speakers are numbered from 1: a 0 is no speaker.
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 0]).isEmpty)
        // The other statement of a recap is still attributed.
        #expect(SpeakerEvidenceAttribution.attribute(fair, lineSpeakers: [nil, 1]) == [said(banner, by: [1])])
    }

    @Test func anUncertainStatementIsNotAttributedEvenAfterAVerifierConfirmsIt() throws {
        let cheerful = "The banner looks cheerful and festive."
        let output = postprocessor.process(DraftText(title: "", summary: banner + " " + cheerful), transcriptLines: fairLines)
        try #require(output.summaryStatements == [banner, cheerful])
        #expect(output.uncertainStatements == [cheerful])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 2]) == [said(banner, by: [2])])
        // Confirmed by a model verifier: supported now, but its evidence lines are still those of a
        // grounding that could not decide.
        let confirmed = output.applying(verifierVerdicts: [cheerful: true])
        #expect(confirmed.reports.contains { $0.text == cheerful && $0.verdict == .supported })
        #expect(confirmed.summaryStatements == [banner, cheerful])
        #expect(SpeakerEvidenceAttribution.attribute(confirmed, lineSpeakers: [1, 2]) == [said(banner, by: [2])])
        // Rejected by it: gone from the output and from the attribution.
        let rejected = output.applying(verifierVerdicts: [cheerful: false])
        #expect(rejected.summaryStatements == [banner])
        #expect(SpeakerEvidenceAttribution.attribute(rejected, lineSpeakers: [1, 2]) == [said(banner, by: [2])])
    }

    @Test func aRemovedStatementNeverAppears() {
        let lines = fairLines + ["Theo does not reply to messages"]
        let invented = "The banner costs $40."
        let flipped = "Theo replies to messages."
        let filler = "The conversation covered several topics."
        let repeated = "The banner gets the bright paint."
        let output = postprocessor.process(DraftText(title: "", summary: [banner, invented, flipped, filler].joined(separator: " "),
                                                     keyPoints: [repeated]),
                                           transcriptLines: lines)
        #expect(output.summaryStatements == [banner])
        #expect(output.keyPoints.isEmpty)
        #expect(output.reports.contains { $0.text == invented && $0.reason == ReasonCode.inventedValue.rawValue })
        #expect(output.reports.contains { $0.text == flipped && $0.reason == ReasonCode.negationFlip.rawValue })
        #expect(output.reports.contains { $0.text == repeated && $0.verdict == .duplicate })
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 2, 3]) == [said(banner, by: [2])])
    }

    @Test func aRestatedCopyIsAttributedFromTheUtteranceItRestates() throws {
        let lines = [fairLines[1], chessLine]
        let draft = DraftText(title: "", summary: chessCopy)
        let strict = SummaryPostprocessor(configuration: PostprocessingConfiguration(keptCopyMaximumWords: 0))
        // No restatement: the copy is left out, and nothing is attributed.
        let left = strict.process(draft, transcriptLines: lines)
        #expect(left.summaryStatements.isEmpty)
        #expect(SpeakerEvidenceAttribution.attribute(left, lineSpeakers: [1, 2]).isEmpty)
        // The checked restatement stands in its place, read at its own evidence: the utterance it restates.
        let restated = strict.process(draft, transcriptLines: lines, restatements: [chessCopy: chessRestated])
        #expect(restated.summaryStatements == [chessRestated])
        let report = try #require(keepingReport(restated, chessRestated))
        #expect(report.verdict == .restated)
        #expect(report.evidenceLines == [1])
        #expect(SpeakerEvidenceAttribution.attribute(restated, lineSpeakers: [1, 2]) == [said(chessRestated, by: [2])])
        // Kept as it was said (within the approved copy limits): the same speaker.
        let kept = postprocessor.process(draft, transcriptLines: lines)
        #expect(kept.summaryStatements == [chessCopy])
        #expect(keepingReport(kept, chessCopy)?.verdict == .keptShortCopy)
        #expect(SpeakerEvidenceAttribution.attribute(kept, lineSpeakers: [1, 2]) == [said(chessCopy, by: [2])])
    }

    @Test func aStatementRepairedInPlaceIsAttributedUnderItsKeptText() throws {
        // The month nobody said is taken out (`UnsaidMonthRepair`); what is attributed is what is kept.
        let lines = ["the cleaning is on Tuesday the fourth at ten fifteen", "Thursday the sixth works"]
        let output = postprocessor.process(DraftText(title: "", summary: "The cleaning is on Tuesday, October 4th at 10:15."),
                                           transcriptLines: lines)
        let repaired = "The cleaning is on Tuesday, 4th at 10:15."
        try #require(output.summaryStatements == [repaired])
        let report = try #require(keepingReport(output, repaired))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines == [0])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 1]) == [said(repaired, by: [2])])
    }

    @Test func aKeyPointIsAttributedAsAKeyPointAfterTheSummary() {
        let output = postprocessor.process(DraftText(title: "", summary: booth, keyPoints: [glitter]), transcriptLines: fairLines)
        #expect(output.keyPoints == [glitter])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 1])
            == [said(booth, by: [2]), said(glitter, keyPoint: true, by: [1])])
    }

    @Test func evidenceBeyondTheSpeakerListIsUnattributed() {
        // Speakers known for the first line only.
        #expect(SpeakerEvidenceAttribution.attribute(fair, lineSpeakers: [2]) == [said(booth, by: [2])])
    }

    @Test func moreSpeakersThanTheMaximumLeaveTheStatementUnattributed() throws {
        let lines = ["the snack stand sells lemonade", "and popcorn", "and pretzels"]
        let all = "The snack stand sells lemonade, popcorn and pretzels."
        let output = postprocessor.process(DraftText(title: "", summary: all), transcriptLines: lines)
        let report = try #require(keepingReport(output, all))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines == [0, 1, 2])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 2, 3]).isEmpty)
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 2, 3], maximumSpeakers: 3) == [said(all, by: [1, 2, 3])])
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [3, 1, 3]) == [said(all, by: [1, 3])])
    }

    @Test func withoutAnyKnownSpeakerNothingIsAttributed() {
        let output = fair
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: []).isEmpty)
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [nil, nil]).isEmpty)
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [2, 1], maximumSpeakers: 0).isEmpty)
        // Nothing said, nothing kept: nothing to attribute.
        let empty = postprocessor.process(DraftText(title: "", summary: ""), transcriptLines: [])
        #expect(SpeakerEvidenceAttribution.attribute(empty, lineSpeakers: [1]).isEmpty)
    }

    @Test func theMissingSpeechMarkerAsEvidenceLeavesTheStatementUnattributed() throws {
        let lines = ["the snack stand sells lemonade", "[some speech here could not be transcribed]", "and popcorn"]
        let output = postprocessor.process(DraftText(title: "", summary: snacks), transcriptLines: lines)
        let report = try #require(keepingReport(output, snacks))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines.contains(1))
        // Also when the caller gave the marker line a speaker.
        #expect(SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 1, 1]).isEmpty)
    }

    // MARK: Updates

    @Test func anUpdateKeepsEarlierAttributionsAndReadsTheAdditionAtTheNewLines() throws {
        let first = fair
        let earlier = SpeakerEvidenceAttribution.attribute(first, lineSpeakers: [2, 1])
        try #require(earlier == [said(booth, by: [2]), said(banner, by: [1])])
        let saved = DraftText(title: first.title, summary: first.summary, keyPoints: first.keyPoints)
        let merged = postprocessor.merge(earlier: saved, addition: DraftText(title: "", summary: snacks), newLines: snackLines,
                                         earlierLines: fairLines)
        #expect(merged.summaryStatements == [booth, banner, snacks])
        // Evidence lines of an update index the earlier lines, then the new ones.
        let report = try #require(keepingReport(merged, snacks))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines == [2, 3])
        let expected = [said(booth, by: [2]), said(banner, by: [1]), said(snacks, by: [1, 3])]
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: earlier, lineSpeakers: [2, 1, 1, 3]) == expected)
        // The earlier statements keep what was found when they were written.
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: earlier, lineSpeakers: [nil, nil, 1, 3]) == expected)
        // Nothing saved for them, or saved for the other list: only the new statement.
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: [], lineSpeakers: [2, 1, 1, 3]) == [expected[2]])
        let asKeyPoints = earlier.map { said($0.statement, keyPoint: true, by: $0.speakers) }
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: asKeyPoints, lineSpeakers: [2, 1, 1, 3]) == [expected[2]])
        // Saved entries out of order, over the maximum or disagreeing give nothing.
        let malformed = [said(booth, by: [2, 1]), said(banner, by: [1]), said(banner, by: [2])]
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: malformed, lineSpeakers: [2, 1, 1, 3]) == [expected[2]])
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: [said(booth, by: [1, 2, 3])], lineSpeakers: [2, 1, 1, 3])
            == [expected[2]])
        // `attribute` (a first recap) takes no statement for an earlier one.
        #expect(SpeakerEvidenceAttribution.attribute(merged, lineSpeakers: [2, 1, 1, 3]) == [expected[2]])
        // No known speaker in this run: nothing, also for the earlier statements.
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: earlier, lineSpeakers: [nil, nil, nil, nil]).isEmpty)
    }

    @Test func anUpdateDropsTheAttributionOfAnEarlierStatementItReplacedOrMarked() throws {
        let earlier = DraftText(title: "Team meeting",
                                summary: "The team meeting is on Thursday at 3 PM in room 204. Priya will bring the slides.",
                                keyPoints: ["The team meeting is on Thursday."])
        let earlierLines = ["the team meeting is on Thursday at three p.m. in room two oh four", "Priya will bring the slides"]
        let newLines = ["actually let's move the team meeting to Friday", "same time same room", "and Sam will order lunch"]
        let addition = DraftText(title: "", summary: "The team meeting was moved to Friday. Priya will bring the slides. Sam will order lunch.",
                                 keyPoints: ["The meeting is now on Friday.", "Sam orders lunch."])
        let merged = postprocessor.merge(earlier: earlier, addition: addition, newLines: newLines, earlierLines: earlierLines)
        let marked = "Superseded: The team meeting is on Thursday at 3 PM in room 204."
        let replacement = "The meeting is now on Friday."
        try #require(merged.summaryStatements.contains(marked))
        try #require(merged.keyPoints.first == replacement)
        // What the first recap stored: the earlier lines were said by speakers 1 and 2.
        let stored = [said("The team meeting is on Thursday at 3 PM in room 204.", by: [1]), said("Priya will bring the slides.", by: [2]),
                      said("The team meeting is on Thursday.", keyPoint: true, by: [1])]
        let attributed = SpeakerEvidenceAttribution.attributeMerge(merged, earlier: stored, lineSpeakers: [1, 2, 3, 3, 4])
        // The earlier statement that stands as it was keeps its speaker (the addition repeated it: a duplicate).
        #expect(attributed.contains(said("Priya will bring the slides.", by: [2])))
        // The marked one and the replaced one lose theirs.
        #expect(!attributed.contains { $0.statement.contains("Thursday") })
        // The replacement stands where the earlier key point stood, but is read at its own line: the
        // new line said by speaker 3, never the earlier key point's speaker 1.
        let report = try #require(keepingReport(merged, replacement, isKeyPoint: true))
        #expect(report.verdict == .supported)
        #expect(report.evidenceLines == [2])
        #expect(attributed.filter { $0.statement == replacement } == [said(replacement, keyPoint: true, by: [3])])
    }

    @Test func anEarlierStatementHeldAsACopyLosesItsAttribution() {
        let long = "the science fair booth needs volunteers from the robotics club and extra tables near the stage"
        let held = "The science fair booth needs volunteers from the robotics club and extra tables near the stage."
        let merged = postprocessor.merge(earlier: DraftText(title: "", summary: held), addition: DraftText(title: "", summary: snacks),
                                         newLines: snackLines, earlierLines: [long])
        #expect(merged.summaryStatements == [held, snacks])
        #expect(merged.copiedNeedingRestatement.contains(held))
        #expect(merged.exceedsPrivacyLimits)
        #expect(!merged.unchangedEarlier.contains(StatementKey(text: held, isKeyPoint: false)))
        #expect(SpeakerEvidenceAttribution.attributeMerge(merged, earlier: [said(held, by: [1])], lineSpeakers: [1, 2, 1])
            == [said(snacks, by: [1, 2])])
    }

    // MARK: Privacy and bookkeeping

    @Test func theResultAndTheBookkeepingHoldOnlyKeptStatementsAndLineNumbers() {
        let draft = DraftText(title: "", summary: [booth, "The banner costs $40.", banner].joined(separator: " "), keyPoints: [glitter])
        let output = postprocessor.process(draft, transcriptLines: fairLines)
        // One entry per kept statement, in the order kept, and nothing else.
        #expect(output.keptEvidence.map(\.key.text) == output.summaryStatements + output.keyPoints)
        #expect(output.keptEvidence.map(\.key.isKeyPoint) == output.summaryStatements.map { _ in false } + output.keyPoints.map { _ in true })
        #expect(output.unchangedEarlier.isEmpty)
        let attributed = SpeakerEvidenceAttribution.attribute(output, lineSpeakers: [1, 2])
        #expect(attributed.count == 3)
        // What it returns is the output's own text, never a line of the transcript.
        #expect(attributed.allSatisfy { (output.summaryStatements + output.keyPoints).contains($0.statement) })
        #expect(attributed.allSatisfy { !fairLines.contains($0.statement) })
        #expect(attributed.allSatisfy { entry in entry.speakers.allSatisfy { [1, 2].contains($0) } })
        // The new step leaves the checks' results as they were.
        let again = postprocessor.process(draft, transcriptLines: fairLines)
        #expect(again == output)
        #expect(output.reports.map(\.reason) == again.reports.map(\.reason))
    }

    #if os(macOS)
    /// Privacy: the attribution is pure. Its source writes nothing anywhere (no logging, files or
    /// defaults), so no transcript or recap text can leave memory through it.
    @Test func theAttributionWritesNothingAnywhere() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SummaryPostprocessing/SpeakerEvidenceAttribution.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        #expect(text.contains("public enum SpeakerEvidenceAttribution"))
        for banned in ["print(", "debugPrint(", "dump(", "NSLog", "os_log", "Logger", "OSLog", "FileManager", "UserDefaults", ".write("] {
            #expect(!text.contains(banned), "\(banned)")
        }
    }
    #endif
}
