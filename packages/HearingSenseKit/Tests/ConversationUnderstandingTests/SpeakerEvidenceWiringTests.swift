@testable import ConversationUnderstanding
import Foundation
import SummaryPostprocessing
import Testing

/// Speaker-diarization feature: the recap engine says who said the lines a kept statement rests
/// on, from the speakers the excerpt's utterances carry, and nothing when they carry none. The
/// model's input never holds a speaker. A scripted summarizer and synthetic sentences.
private let origin = Date(timeIntervalSince1970: 1_790_000_000)
private func at(_ seconds: TimeInterval) -> Date { origin.addingTimeInterval(seconds) }

private let fairLines = ["the science fair booth needs volunteers from the robotics club", "the banner gets bright paint and glitter"]
private let booth = "The science fair booth needs robotics club volunteers."
private let banner = "The banner gets bright paint."
private let laterLine = "the snack stand sells lemonade and popcorn"
private let snacks = "The snack stand sells lemonade and popcorn."

private func excerpt(of lines: [String], speakers: [Int?]) -> ConversationExcerpt {
    var buffer = RollingConversationBuffer()
    buffer.begin(at: at(0))
    for (index, line) in lines.enumerated() {
        let start = 1 + Double(index) * 7
        buffer.append(BufferedUtterance(text: line, start: at(start), end: at(start + 5)), now: at(start + 5))
    }
    return buffer.excerpt(now: at(1 + Double(lines.count) * 7)).labelled(speakers: speakers)
}

private actor FairSummarizer: ConversationSummarizing {
    let recapDraft: RecapDraft
    let updateDraft: RecapDraft?
    private(set) var inputs: [String] = []

    init(recap: RecapDraft, update: RecapDraft? = nil) {
        recapDraft = recap
        updateDraft = update
    }

    func isAvailable() async -> Bool { true }
    nonisolated func prewarm() async {}

    func recap(transcript: String, notes: [String]) async throws -> RecapDraft {
        inputs.append(transcript)
        return recapDraft
    }

    func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        inputs.append(newTranscript)
        guard let updateDraft else { throw RecapError.modelFailure("scripted") }
        return updateDraft
    }
}

@Suite("Speaker evidence wiring (scripted summarizer)")
struct SpeakerEvidenceWiringTests {
    private let draft = RecapDraft(title: "Science fair", summary: booth + " " + banner)

    @Test func aRecapNamesTheSpeakersOfItsEvidenceLines() async {
        let summarizer = FairSummarizer(recap: draft)
        let recap = await ConversationRecapEngine(summarizer: summarizer).recap(excerpt(of: fairLines, speakers: [2, 1]))
        #expect(recap.isSummary)
        #expect(recap.speakerStatements == [AttributedStatement(statement: booth, isKeyPoint: false, speakers: [2]),
                                            AttributedStatement(statement: banner, isKeyPoint: false, speakers: [1])])
        // The model read the words only.
        #expect(await summarizer.inputs == [fairLines.joined(separator: "\n")])
        let record = ConversationRecord(recap: recap, at: at(60), status: .completed)
        #expect(record.fullText.contains("Speaker 1: " + banner))
        #expect(record.fullText.contains("Speaker 2: " + booth))
    }

    @Test func withoutSpeakersTheRecapIsTheSameAndNamesNoOne() async {
        let labelled = await ConversationRecapEngine(summarizer: FairSummarizer(recap: draft)).recap(excerpt(of: fairLines, speakers: [2, 1]))
        let plain = await ConversationRecapEngine(summarizer: FairSummarizer(recap: draft)).recap(excerpt(of: fairLines, speakers: [nil, nil]))
        #expect(plain.speakerStatements.isEmpty)
        #expect(plain.summary == labelled.summary && plain.keyPoints == labelled.keyPoints && plain.title == labelled.title)
        #expect(plain.corrections == labelled.corrections)
        #expect(!ConversationRecord(recap: plain, at: at(60), status: .completed).fullText.contains("Who said what"))
    }

    @Test func anUtteranceWithoutASpeakerLeavesOnlyItsStatementUnattributed() async {
        let recap = await ConversationRecapEngine(summarizer: FairSummarizer(recap: draft)).recap(excerpt(of: fairLines, speakers: [nil, 1]))
        #expect(recap.speakerStatements == [AttributedStatement(statement: banner, isKeyPoint: false, speakers: [1])])
    }

    @Test func anUpdateKeepsEarlierAttributionsAndAddsTheNewOnes() async {
        let summarizer = FairSummarizer(recap: draft, update: RecapDraft(title: "Science fair", summary: snacks))
        let engine = ConversationRecapEngine(summarizer: summarizer)
        let first = excerpt(of: fairLines, speakers: [2, 1])
        let recap = await engine.recap(first)
        let later = [BufferedUtterance(text: laterLine, start: at(40), end: at(45), speaker: 3)]
        let result = await engine.updateResult(recap, earlierTranscript: engine.transcript(of: first), new: later)
        guard case .updated(let updated) = result else { Issue.record("the update was not taken"); return }
        #expect(updated.speakerStatements == [AttributedStatement(statement: booth, isKeyPoint: false, speakers: [2]),
                                              AttributedStatement(statement: banner, isKeyPoint: false, speakers: [1]),
                                              AttributedStatement(statement: snacks, isKeyPoint: false, speakers: [3])])
    }

    @Test func anUpdateWithoutNewSpeakersNamesNoOne() async {
        let summarizer = FairSummarizer(recap: draft, update: RecapDraft(title: "Science fair", summary: snacks))
        let engine = ConversationRecapEngine(summarizer: summarizer)
        let first = excerpt(of: fairLines, speakers: [2, 1])
        let recap = await engine.recap(first)
        let later = [BufferedUtterance(text: laterLine, start: at(40), end: at(45))]
        let result = await engine.updateResult(recap, earlierTranscript: engine.transcript(of: first), new: later)
        guard case .updated(let updated) = result else { Issue.record("the update was not taken"); return }
        #expect(updated.summary.contains(snacks))
        #expect(updated.speakerStatements.isEmpty)
    }

    @Test func lineSpeakersFailClosedWhenLinesCannotBeMatched() {
        #expect(ConversationRecapEngine.lineSpeakers([("a b", 1), ("c d", 2)], keptText: "a b\nc d") == [1, 2])
        // The word bound kept only the end of the text.
        #expect(ConversationRecapEngine.lineSpeakers([("a b", 1), ("c d", 2)], keptText: "c d") == [2])
        #expect(ConversationRecapEngine.lineSpeakers([("a b", nil), ("c d", nil)], keptText: "a b\nc d").isEmpty)
        #expect(ConversationRecapEngine.lineSpeakers([("a b", 1)], keptText: "a b\nc d\ne f").isEmpty)
    }
}

@Suite("Key points without a clear voice")
struct UnclearSpeakerTests {
    @Test("Listed under Someone only beside named statements")
    func unclearKeyPoints() {
        let named = [AttributedStatement(statement: "The fair opens at nine.", isKeyPoint: true, speakers: [1])]
        let keyPoints = ["The fair opens at nine.", "Somebody brings the table.", "Somebody brings the table."]
        #expect(SpeakerStatementText.unclear(keyPoints: keyPoints, statements: named) == ["Somebody brings the table."])
        #expect(SpeakerStatementText.unclear(keyPoints: keyPoints, statements: []).isEmpty)
    }
}

@Suite("Background utterances left out of the excerpt")
struct BackgroundUtteranceTests {
    private func excerpt(_ texts: [String]) -> ConversationExcerpt {
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let utterances = texts.enumerated().map { index, text in
            BufferedUtterance(text: text, start: origin.addingTimeInterval(Double(index) * 4), end: origin.addingTimeInterval(Double(index) * 4 + 3))
        }
        return ConversationExcerpt(utterances: utterances, missing: [], windowStart: origin, windowEnd: origin.addingTimeInterval(120),
                                   startsAtBoundary: false, isTruncatedAtStart: false)
    }

    @Test("Flagged utterances go; a wrong list or one that leaves nothing changes nothing")
    func leavingOut() {
        let whole = excerpt(["The fair opens at nine.", "I already paid that bill.", "We need two tables."])
        #expect(whole.leavingOut([false, true, false]).utterances.map(\.text) == ["The fair opens at nine.", "We need two tables."])
        #expect(whole.leavingOut([true, true, true]) == whole)
        #expect(whole.leavingOut([false, true]) == whole)
        #expect(whole.leavingOut([false, false, false]) == whole)
    }
}

@Suite("Utterances cut where the speaker changes")
struct UtteranceCutTests {
    private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func utterance(_ text: String, at start: TimeInterval, timed: Bool = true) -> BufferedUtterance {
        let count = text.split(separator: " ").count
        let spans = (0 ..< count).map { DateInterval(start: origin.addingTimeInterval(start + Double($0) * 0.4), duration: 0.4) }
        return BufferedUtterance(text: text, start: origin.addingTimeInterval(start), end: origin.addingTimeInterval(start + Double(count) * 0.4),
                                 wordSpans: timed ? spans : [])
    }

    @Test("A cut gives each part its words, times and speaker")
    func cut() {
        let one = utterance("we meet at the north gate is that before nine", at: 0)
        let result = ConversationExcerpt.labelled([one], speakers: [nil], pieces: [[(words: 0 ..< 6, speaker: 1), (words: 6 ..< 10, speaker: 2)]])
        #expect(result.map(\.text) == ["we meet at the north gate", "is that before nine"])
        #expect(result.map(\.speaker) == [1, 2])
        #expect(abs(result[1].start.timeIntervalSince(origin) - 2.4) < 1e-6)
        #expect(result[1].wordSpans.count == 4)
    }

    @Test("Without a time for each word, or with ranges that do not cover the words, nothing is cut")
    func notCut() {
        let untimed = utterance("we meet at the north gate is that before nine", at: 0, timed: false)
        let pieces = [[(words: 0 ..< 6, speaker: 1), (words: 6 ..< 10, speaker: 2)]]
        #expect(ConversationExcerpt.labelled([untimed], speakers: [1], pieces: pieces).map(\.text) == [untimed.text])
        let timed = utterance("we meet at the north gate is that before nine", at: 0)
        let gap = [[(words: 0 ..< 5, speaker: 1), (words: 6 ..< 10, speaker: 2)]]
        let result = ConversationExcerpt.labelled([timed], speakers: [1], pieces: gap)
        #expect(result.count == 1 && result[0].speaker == 1)
    }

    @Test("A background voice's part of a cut utterance is left out; never everything")
    func background() {
        let one = utterance("we meet at the north gate is that before nine", at: 0)
        let pieces = [[(words: 0 ..< 6, speaker: 1), (words: 6 ..< 10, speaker: 2)]]
        #expect(ConversationExcerpt.labelled([one], speakers: [nil], pieces: pieces, background: [2]).map(\.text) == ["we meet at the north gate"])
        #expect(ConversationExcerpt.labelled([one], speakers: [nil], pieces: pieces, background: [1, 2]).count == 2)
    }
}
