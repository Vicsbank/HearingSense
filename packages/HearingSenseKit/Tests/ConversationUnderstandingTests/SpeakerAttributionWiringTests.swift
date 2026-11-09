@testable import ConversationUnderstanding
import Foundation
import Testing

/// Window 10: names used only to address someone never reach the model or the checks, on every
/// path (recap, Continue, rewrite, save gate), and a statement that says which participant said,
/// does or owns something is restated without the person or left out. The buffer keeps what was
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

/// Records what each request was given (in memory, test-only) and answers restating requests from
/// a script. Cannot rewrite.
private actor RecordingSpeakerSummarizer: ConversationSummarizing {
    let recapDraft: RecapDraft?
    let updateDraft: RecapDraft?
    let restatements: [String: String]
    private(set) var recapInputs: [String] = []
    private(set) var updateInputs: [String] = []
    private(set) var rewriteInputs: [String] = []
    private(set) var restateRequests: [String] = []

    init(recap: RecapDraft? = nil, update: RecapDraft? = nil, restatements: [String: String] = [:]) {
        recapDraft = recap
        updateDraft = update
        self.restatements = restatements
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

    func restate(_ statement: String) async throws -> String {
        restateRequests.append(statement)
        guard let answer = restatements[statement] else { throw RecapError.restatementUnsupported }
        return answer
    }
}

@Suite("Window 10 speaker attribution (scripted summarizer)")
struct SpeakerAttributionWiringTests {
    private let recognized = ["Hi Bram, did the bakery confirm the cake?",
                              "Almost, Nell. The deposit is due on Thursday and pickup is Friday at noon.",
                              "Pim will bring the candles."]

    @Test func theModelReadsNoAddressTermAndARestatementLeavesThePersonOut() async {
        let excerpt = excerpt(of: recognized)
        let summarizer = RecordingSpeakerSummarizer(
            recap: RecapDraft(title: "Cake order",
                              summary: "The cake deposit is due on Thursday. Bram will pick up the cake on Friday at noon. Pim will bring the candles."),
            restatements: ["Someone will pick up the cake on Friday at noon.": "The cake will be picked up on Friday at noon."])
        let engine = ConversationRecapEngine(summarizer: summarizer)
        let transcript = engine.transcript(of: excerpt)
        #expect(transcript == "Hi, did the bakery confirm the cake?\nAlmost. The deposit is due on Thursday and pickup is Friday at noon.\n"
            + "Pim will bring the candles.")
        // The buffer keeps what was recognized; only the model's input changes.
        #expect(excerpt.utterances.map(\.text) == recognized)
        let recap = await engine.recap(excerpt)
        #expect(await summarizer.recapInputs == [transcript])
        // The model is asked to restate the statement without the person: it never sees the name.
        #expect(await summarizer.restateRequests == ["Someone will pick up the cake on Friday at noon."])
        #expect(recap.isSummary)
        #expect(recap.summary.contains("The cake will be picked up on Friday at noon."))
        #expect(recap.summary.contains("Pim will bring the candles."))
        #expect(!recap.fullText.contains("Bram") && !recap.fullText.contains("Nell"))
        #expect(recap.corrections.contains("restated_speaker"))
    }

    @Test func withoutARestatementTheStatementIsLeftOutAndTheRecapStillShown() async {
        let summarizer = RecordingSpeakerSummarizer(recap: RecapDraft(
            title: "Cake order",
            summary: "The cake deposit is due on Thursday. The listener will pick up the cake on Friday at noon. I will bring the candles."))
        let recap = await ConversationRecapEngine(summarizer: summarizer).recap(excerpt(of: recognized))
        #expect(await summarizer.restateRequests == ["Someone will pick up the cake on Friday at noon.", "Someone will bring the candles."])
        // Leaving out who did something does not count as a draft that failed its checks.
        #expect(recap.isSummary)
        #expect(recap.summary == "The cake deposit is due on Thursday.")
        #expect(recap.corrections.filter { $0 == "unverifiable_speaker" }.count == 2)
    }

    @Test func continueFindsTheNamesInTheEarlierAndTheNewSpeech() async {
        let previous = ConversationRecap(title: "Cake order", summary: "The cake deposit is due on Thursday.", source: .languageModel)
        let later = [BufferedUtterance(text: "Thanks, Bram, I will collect the cake on Friday at noon.", start: at(40), end: at(45))]
        let summarizer = RecordingSpeakerSummarizer(
            update: RecapDraft(title: "Cake order", summary: "Bram will collect the cake on Friday at noon."),
            restatements: ["Someone will collect the cake on Friday at noon.": "The cake will be collected on Friday at noon."])
        let updated = await ConversationRecapEngine(summarizer: summarizer)
            .update(previous, earlierTranscript: "Hi Bram, did the bakery confirm the cake?\nThe deposit is due on Thursday.", new: later)
        #expect(await summarizer.updateInputs == ["Thanks, I will collect the cake on Friday at noon."])
        #expect(later.map(\.text) == ["Thanks, Bram, I will collect the cake on Friday at noon."])
        #expect(updated?.summary == "The cake deposit is due on Thursday. The cake will be collected on Friday at noon.")
        #expect(updated?.fullText.contains("Bram") == false)

        // Named in the third person in the earlier speech, the name is a person talked about: it stays.
        let mentioned = RecordingSpeakerSummarizer(update: RecapDraft(title: "Cake order", summary: "The cake is collected on Friday at noon."))
        _ = await ConversationRecapEngine(summarizer: mentioned)
            .update(previous, earlierTranscript: "Bram fixed the oven yesterday.\nThe deposit is due on Thursday.", new: later)
        #expect(await mentioned.updateInputs == ["Thanks, Bram, I will collect the cake on Friday at noon."])
    }

    @Test func aRewriteRequestReadsTheNewSpeechWithoutAddressTerms() async {
        let previous = ConversationRecap(title: "T", summary: "The team meeting is on Friday at 7:45. Bring $20 for the tickets.",
                                         source: .languageModel)
        let earlier = "the team meeting is Friday at seven forty five\nplease bring twenty dollars for the tickets"
        let later = [BufferedUtterance(text: "sorry make that Saturday instead of Friday for the team meeting", start: at(40), end: at(44)),
                     BufferedUtterance(text: "Thanks, Bram, the parking lot opens before lunch", start: at(45), end: at(48))]
        // The addition drops 7:45, so the earlier statement stays outdated and a rewrite is asked for.
        let summarizer = RecordingSpeakerSummarizer(update: RecapDraft(title: "T", summary: "The team meeting was moved from Friday to Saturday."))
        _ = await ConversationRecapEngine(summarizer: summarizer).update(previous, earlierTranscript: earlier, new: later)
        let rewrites = await summarizer.rewriteInputs
        #expect(rewrites.count == 1)
        #expect(rewrites.first?.contains("Thanks, the parking lot opens before lunch") == true)
        #expect(rewrites.first?.contains("Bram") == false)
    }

    /// The save gate holds a recap against the text as given and as the model read it, so taking
    /// a name out cannot let a copy through: against the recognized line alone, the name breaks
    /// this 13-word run and the gate would pass it.
    @Test func theSaveGateIsNotLoosenedByRemovingAddressTerms() {
        let engine = ConversationRecapEngine(summarizer: RecordingSpeakerSummarizer())
        let line = "Thanks, Bram, the north door code changes to the new number after the tasting on Friday"
        let copied = ConversationRecap(title: "T", summary: "Thanks the north door code changes to the new number after the tasting. "
            + "A fresh keypad combination applies once guests arrive.", source: .languageModel)
        #expect(!engine.maySave(copied, transcript: line))
        // The same words with the name also said in the third person: nothing is taken out, and the
        // copy is within the limits of the recognized text.
        #expect(engine.maySave(copied, transcript: line + "\nBram fixed the oven"))
    }

    @Test func theInstructionsSayNotToTellWhoAndHoldNoExampleValues() {
        let instructions = [OpenModelRecapProtocol.recapInstructions, OpenModelRecapProtocol.updateInstructions,
                            OpenModelRecapProtocol.rewriteInstructions, OpenModelRecapProtocol.restateInstructions]
        let days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        let months = ["January", "February", "March", "April", "June", "July", "August", "September", "October", "November", "December"]
        for text in instructions {
            #expect(text.contains("\"the speaker\""))
            for word in days + months { #expect(!text.contains(word)) }
        }
        #expect(!OpenModelRecapProtocol.recapInstructions.contains("unless a name was"))
        // Placeholders only, never a name.
        #expect(OpenModelRecapProtocol.recapInstructions.contains("<name>"))
    }
}
