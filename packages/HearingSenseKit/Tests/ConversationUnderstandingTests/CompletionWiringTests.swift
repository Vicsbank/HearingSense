@testable import ConversationUnderstanding
import Foundation
import Testing

/// Window 10: completing details the checked recap left out (`Policy.maximumCompletions`). A
/// scripted summarizer and synthetic sentences: this proves the wiring, not a model.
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

/// Answers every completion request with the scripted sentence for the target line's text.
private actor CompletingSummarizer: ConversationSummarizing {
    let draft: RecapDraft
    let answers: [String: String]
    private(set) var requests: [(lines: [String], targets: [Int])] = []

    init(draft: RecapDraft, answers: [String: String]) {
        self.draft = draft
        self.answers = answers
    }

    func isAvailable() async -> Bool { true }
    nonisolated func prewarm() async {}
    func recap(transcript: String, notes: [String]) async throws -> RecapDraft { draft }
    func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft { throw RecapError.modelFailure("scripted") }

    func complete(lines: [String], targets: [Int]) async throws -> [Int: String] {
        requests.append((lines, targets))
        var result: [Int: String] = [:]
        for target in targets {
            if let answer = answers.first(where: { lines[target - 1].contains($0.key) })?.value { result[target] = answer }
        }
        return result
    }
}

@Suite("Window 10 completion of left-out details (scripted summarizer)")
struct CompletionWiringTests {
    private let lines = ["The choir concert is in the old town hall this spring.",
                         "Rehearsals are on Tuesdays in the music room.",
                         "The tickets cost $12 at the door.",
                         "Parking behind the hall is free after 6:00."]
    private let summary = "A spring choir concert will take place in the old town hall. Choir rehearsals happen every Tuesday in the music room."

    private func engine(_ summarizer: CompletingSummarizer, completions: Int) -> ConversationRecapEngine {
        var policy = ConversationRecapEngine.Policy()
        policy.maximumCompletions = completions
        return ConversationRecapEngine(summarizer: summarizer, policy: policy)
    }

    @Test func offByDefault() async {
        let summarizer = CompletingSummarizer(draft: RecapDraft(title: "Choir concert", summary: summary), answers: ["$12": "Tickets cost $12."])
        let recap = await ConversationRecapEngine(summarizer: summarizer).recap(excerpt(of: lines))
        #expect(recap.isSummary)
        #expect(await summarizer.requests.isEmpty)
        #expect(!recap.summary.contains("$12"))
    }

    @Test func aCheckedCompletionIsAddedAndEverythingKeptStays() async {
        let summarizer = CompletingSummarizer(draft: RecapDraft(title: "Choir concert", summary: summary),
                                              answers: ["$12": "Admission at the door is $12.",
                                                        "6:00": "Free parking is available behind the hall from 6:00."])
        let recap = await engine(summarizer, completions: 4).recap(excerpt(of: lines))
        let requests = await summarizer.requests
        #expect(requests.count == 1)
        #expect(recap.isSummary)
        #expect(recap.summary.contains("$12"))
        #expect(recap.summary.contains("town hall") && recap.summary.contains("Tuesday"))
        #expect(recap.corrections.contains("completed_detail"))
    }

    @Test func aCompletionTheChecksRemoveDoesNotCostTheRecap() async {
        // The answer invents a price; the checks remove it, and the recap stays as first checked.
        let summarizer = CompletingSummarizer(draft: RecapDraft(title: "Choir concert", summary: summary),
                                              answers: ["$12": "Tickets cost $15 at the door.",
                                                        "6:00": "Parking behind the hall costs $4 after 9:00."])
        let first = await engine(summarizer, completions: 0).recap(excerpt(of: lines))
        let recap = await engine(summarizer, completions: 4).recap(excerpt(of: lines))
        #expect(recap.isSummary)
        #expect(!recap.summary.contains("$15") && !recap.summary.contains("9:00"))
        #expect(recap.summary == first.summary)
        #expect(!recap.corrections.contains("completed_detail"))
    }

    @Test func nothingLeftOutMeansNoRequest() async {
        // "Free parking" is not read as the amount "free" (a known leniency of `CoverageGaps`).
        let full = summary + " Admission at the door is $12. From 6:00, the parking behind the hall is free."
        let summarizer = CompletingSummarizer(draft: RecapDraft(title: "Choir concert", summary: full), answers: [:])
        let recap = await engine(summarizer, completions: 4).recap(excerpt(of: lines))
        #expect(recap.isSummary)
        #expect(await summarizer.requests.isEmpty)
    }
}
