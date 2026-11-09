@testable import ConversationUnderstanding
import Foundation
import Testing

/// Window 10: a clock time the recognizer wrote as a bare number ("at 815") reaches the model and
/// the checks repaired, on every path (recap, Continue, rewrite), while the buffer keeps what was
/// recognized. A scripted summarizer and synthetic sentences: this proves the wiring, not a model.
private let origin = Date(timeIntervalSince1970: 1_780_000_000)
private func at(_ seconds: TimeInterval) -> Date { origin.addingTimeInterval(seconds) }

private func excerpt(of lines: [String]) -> ConversationExcerpt {
    var buffer = RollingConversationBuffer()
    buffer.begin(at: at(0))
    for (index, line) in lines.enumerated() {
        let start = 1 + Double(index) * 7
        buffer.append(BufferedUtterance(text: line, start: at(start), end: at(start + 5)), now: at(start + 5))
    }
    return buffer.excerpt(now: at(1 + Double(lines.count) * 7))
}

/// Records the text each request was given (in memory, test-only). Cannot rewrite.
private actor RecordingSummarizer: ConversationSummarizing {
    let recapDraft: RecapDraft?
    let updateDraft: RecapDraft?
    private(set) var recapInputs: [String] = []
    private(set) var updateInputs: [String] = []
    private(set) var rewriteInputs: [String] = []

    init(recap: RecapDraft? = nil, update: RecapDraft? = nil) {
        recapDraft = recap
        updateDraft = update
    }

    func isAvailable() async -> Bool { true }
    nonisolated func prewarm() async {}

    func recap(transcript: String, notes: [String]) async throws -> RecapDraft {
        recapInputs.append(transcript)
        guard let recapDraft else { throw RecapError.modelFailure("scripted") }
        return recapDraft
    }

    func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        updateInputs.append(newTranscript)
        guard let updateDraft else { throw RecapError.modelFailure("scripted") }
        return updateDraft
    }

    func rewrite(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        rewriteInputs.append(newTranscript)
        throw RecapError.restatementUnsupported
    }
}

@Suite("Window 10 recognized clock times (scripted summarizer)")
struct RecognizedClockTimeWiringTests {
    private let recognized = ["Yes, the buses leave from the front entrance at 815, so students should be in room 214 by 8.",
                              "We should be back at school by 230 before pickup."]
    private let summary = "The buses leave at 8:15 from the front entrance. School return is by 2:30 before pickup."

    @Test func theRecapModelAndTheGroundingLinesReadTheRepairedTimes() async {
        let excerpt = excerpt(of: recognized)
        let summarizer = RecordingSummarizer(recap: RecapDraft(title: "Field trip", summary: summary))
        let engine = ConversationRecapEngine(summarizer: summarizer)
        let transcript = engine.transcript(of: excerpt)
        #expect(transcript == "Yes, the buses leave from the front entrance at 8:15, so students should be in room 214 by 8.\n"
            + "We should be back at school by 2:30 before pickup.")
        // The buffer keeps what was recognized; only the model's input is repaired.
        #expect(excerpt.utterances.map(\.text) == recognized)
        let recap = await engine.recap(excerpt)
        #expect(await summarizer.recapInputs == [transcript])
        // The grounding lines are split from the same text: the model's times are found there.
        #expect(recap.isSummary)
        #expect(recap.summary.contains("8:15") && recap.summary.contains("2:30"))
        #expect(!recap.corrections.contains("invented_value"))
    }

    @Test func continueReadsRepairedNewAndEarlierLines() async {
        let previous = ConversationRecap(title: "Field trip", summary: "The field trip is on Thursday.", source: .languageModel)
        // The caller may still hold earlier lines as recognized.
        let earlier = "the trip is still on for Thursday and the buses leave from the front entrance at 815, so be early"
        let later = [BufferedUtterance(text: recognized[1], start: at(40), end: at(44))]
        let summarizer = RecordingSummarizer(update: RecapDraft(title: "Field trip", summary: summary))
        let updated = await ConversationRecapEngine(summarizer: summarizer).update(previous, earlierTranscript: earlier, new: later)
        #expect(await summarizer.updateInputs == ["We should be back at school by 2:30 before pickup."])
        #expect(later.map(\.text) == [recognized[1]])
        // 8:15 is supported only by the earlier line, 2:30 only by the new one.
        #expect(updated?.summary.contains("8:15") == true)
        #expect(updated?.summary.contains("2:30") == true)
        #expect(updated?.summary.contains("The field trip is on Thursday.") == true)
    }

    @Test func aRewriteRequestReadsTheRepairedNewSpeech() async {
        let previous = ConversationRecap(title: "T", summary: "The team meeting is on Friday at 7:45. Bring $20 for the tickets.",
                                         source: .languageModel)
        let earlier = "the team meeting is Friday at seven forty five\nplease bring twenty dollars for the tickets"
        let later = [BufferedUtterance(text: "sorry make that Saturday instead of Friday for the team meeting", start: at(40), end: at(44)),
                     BufferedUtterance(text: "the parking lot opens at 645 before lunch", start: at(45), end: at(48))]
        // The addition drops 7:45, so the earlier statement stays outdated and a rewrite is asked for.
        let summarizer = RecordingSummarizer(update: RecapDraft(title: "T", summary: "The team meeting was moved from Friday to Saturday."))
        _ = await ConversationRecapEngine(summarizer: summarizer).update(previous, earlierTranscript: earlier, new: later)
        let rewrites = await summarizer.rewriteInputs
        #expect(rewrites.count == 1)
        #expect(rewrites.first?.contains("the parking lot opens at 6:45 before lunch") == true)
        #expect(rewrites.first?.contains("645") == false)
        #expect(await summarizer.updateInputs.first?.contains("opens at 6:45 before lunch") == true)
    }

    /// The final save gate holds a recap against the text as given and as repaired, so the repair
    /// cannot let a copy through: against the recognized line alone, "8 15" breaks this 18-word
    /// copy into two short runs and the gate would pass it.
    @Test func theSaveGateIsNotLoosenedByTheRepair() {
        let engine = ConversationRecapEngine(summarizer: RecordingSummarizer())
        let line = "remind every family that the buses leave at 815 for the north gate beside the old gym"
        let copied = "Remind every family that the buses leave at 8:15 for the north gate beside the old gym. "
            + "Students should also pack a lunch and a water bottle."
        #expect(!engine.maySave(ConversationRecap(title: "T", summary: copied, source: .languageModel), transcript: line))
        let ordinary = ConversationRecap(title: "T", summary: summary, source: .languageModel)
        #expect(engine.maySave(ordinary, transcript: recognized.joined(separator: "\n")))
    }
}
