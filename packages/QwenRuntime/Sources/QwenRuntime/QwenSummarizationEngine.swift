import ConversationUnderstanding
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
#if os(iOS) && !targetEnvironment(simulator)
import os
#endif

/// Qwen3.5-4B (MLX, 4-bit) as a summarization engine (Window 9). Runs fully on the device through
/// mlx-swift-lm; nothing is sent anywhere. The weights are read from a local directory (see
/// `QwenModelLocator`); this type never downloads.
///
/// One loaded model is reused for every request (`container`); each request uses a fresh chat
/// session, because a summary of different speech must not see an earlier request's tokens. The
/// model is greedy (temperature 0) and has its thinking switched off. Generation runs on the
/// MLX/Swift-concurrency executors, never on the main thread.
public actor QwenSummarizationEngine: SummarizationEngine {
    public struct Metrics: Hashable, Sendable {
        public var loadSeconds: TimeInterval = 0
        public var promptTokens = 0
        public var generatedTokens = 0
        public var promptSeconds: TimeInterval = 0
        public var generateSeconds: TimeInterval = 0
        public var totalSeconds: TimeInterval = 0
        /// MLX's own count of bytes in use / at peak after the request.
        public var activeBytes = 0
        public var peakBytes = 0
        public var tokensPerSecond: Double { generateSeconds > 0 ? Double(generatedTokens) / generateSeconds : 0 }
    }

    public nonisolated let identity: SummarizationEngineIdentity
    private let modelDirectory: URL
    private let maxRecapTokens: Int
    /// Window 10 experiment: how a first recap is asked for (`OpenModelRecapProtocol.RecapStyle`).
    private let recapStyle: OpenModelRecapProtocol.RecapStyle
    private let quotedOptions: OpenModelRecapProtocol.QuotedOptions
    private var container: ModelContainer?
    private var loading: Task<ModelContainer, Error>?
    private var loadFailure: String?
    private let execution = SummaryExecutionGate()
    public private(set) var lastMetrics = Metrics()
    public private(set) var loadSeconds: TimeInterval?
    /// Counts of the last "quote first" recap (`RecapStyle.quoted`); numbers only.
    public struct QuotedCounts: Hashable, Sendable {
        public var listed = 0
        /// Left out: the quote is not in the transcript.
        public var unquoted = 0
        /// The fact had lost the quote's "not": restated with it / left out.
        public var denialsRestored = 0
        public var denialsDropped = 0
        /// Facts added again after the written recap had lost their "not" (`quotedNarrative`).
        public var denialsReadded = 0
        /// Lines no quote pointed at before the coverage request; facts left out as replaced.
        public var uncovered = 0
        public var settled = 0
        public var requests = 0
        public var generatedTokens = 0
    }
    public private(set) var lastQuotedCounts = QuotedCounts()

    /// - Parameter maxRecapTokens: generation limit for a full recap.
    /// - Parameter recapStyle: `.narrative` (the app's recap) or `.facts` (Window 10 experiment).
    public init(modelDirectory: URL, maxRecapTokens: Int = 700, recapStyle: OpenModelRecapProtocol.RecapStyle = .narrative,
                quotedOptions: OpenModelRecapProtocol.QuotedOptions = .init()) {
        self.quotedOptions = quotedOptions
        self.modelDirectory = modelDirectory
        self.maxRecapTokens = maxRecapTokens
        self.recapStyle = recapStyle
        self.identity = QwenModelLocator.identity(of: modelDirectory)
    }

    // MARK: SummarizationEngine

    public func isAvailable() async -> Bool { await unavailabilityReason() == nil }

    public func unavailabilityReason() async -> String? {
        // The pinned local runtime uses its real CPU allocator/ops in Simulator.
        // Only the adapter's CPU backend is allowed to execute Simulator requests.
        #if targetEnvironment(simulator)
        guard Device.defaultDevice().deviceType == .cpu else { return "qwen_simulator_backend_misconfigured" }
        #endif
        if let loadFailure { return loadFailure }
        #if os(iOS) && !targetEnvironment(simulator)
        // A jetsam kill cannot be caught for fallback. Refuse a fresh load when iOS says
        // the app lacks headroom for the measured 3.03 GB MLX peak plus process overhead.
        // Do not apply the cold-load budget to an already resident/shared load.
        if container == nil, loading == nil, os_proc_available_memory() < 3_600_000_000 {
            return "qwen_insufficient_memory_budget"
        }
        #endif
        return QwenModelLocator.problem(with: modelDirectory)
    }

    public nonisolated static var executionBackend: String {
        Device.defaultDevice().deviceType == .cpu ? "cpu" : "metal"
    }

    public func releaseResources() async {
        try? await execution.perform { await self.releaseIdleResources() }
    }

    private func releaseIdleResources() {
        loading?.cancel()
        loading = nil
        container = nil
        MLX.Memory.clearCache()
    }

    public func prewarm() async {
        _ = try? await execution.perform { try await self.ensureLoaded() }
    }

    /// Loads the weights (once). Concurrent callers share one load.
    @discardableResult
    func ensureLoaded() async throws -> ModelContainer {
        if let container { return container }
        if let loading { return try await loading.value }
        if let problem = await unavailabilityReason() { throw RecapError.modelFailure(problem) }
        #if os(iOS) && !targetEnvironment(simulator)
        // Retaining the default multi-GB allocator cache exceeds iPhone process budgets.
        // Bound reusable buffers; active model tensors remain governed by MLX/iOS.
        MLX.Memory.cacheLimit = 64 * 1024 * 1024
        MLX.Memory.clearCache()
        #endif
        let directory = modelDirectory
        let task = Task<ModelContainer, Error> {
            try await loadModelContainer(from: directory, using: HubTokenizerLoader())
        }
        loading = task
        let started = Date()
        SummaryRequest.current?.record(.load)
        do {
            let loaded = try await task.value
            try Task.checkCancellation()
            guard !task.isCancelled else { throw CancellationError() }
            container = loaded
            loading = nil
            loadSeconds = Date().timeIntervalSince(started)
            SummaryRequest.current?.record(.load, .completed, duration: loadSeconds ?? 0)
            return loaded
        } catch {
            loading = nil
            if error is CancellationError { throw CancellationError() }
            // Remembered: an engine that cannot load is not asked again until the app restarts.
            loadFailure = "qwen_load_failed_" + String(describing: type(of: error))
            throw RecapError.modelFailure(loadFailure ?? "qwen_load_failed")
        }
    }

    // MARK: ConversationSummarizing

    public func recap(transcript: String, notes: [String]) async throws -> RecapDraft {
        if recapStyle == .facts {
            let answer = try await generate(instructions: OpenModelRecapProtocol.factsInstructions,
                                            prompt: OpenModelRecapProtocol.factsMessage(transcript: transcript, notes: notes),
                                            maxTokens: maxRecapTokens)
            guard let parsed = OpenModelRecapProtocol.parseFacts(answer) else { throw RecapError.modelFailure("qwen_unreadable_answer") }
            let draft = parsed.draft(transcriptLines: transcript.split(whereSeparator: \.isNewline).map(String.init))
            guard !draft.summary.isEmpty else { throw RecapError.modelFailure("qwen_no_settled_fact") }
            return draft
        }
        if recapStyle == .quoted || recapStyle == .quotedNarrative { return try await quotedRecap(transcript: transcript, notes: notes) }
        let answer = try await generate(instructions: OpenModelRecapProtocol.recapInstructions,
                                        prompt: OpenModelRecapProtocol.recapMessage(transcript: transcript, notes: notes),
                                        maxTokens: maxRecapTokens)
        guard let parsed = OpenModelRecapProtocol.parseRecap(answer) else { throw RecapError.modelFailure("qwen_unreadable_answer") }
        return parsed.draft
    }

    /// Diarization v2 experiment: facts with their quotes first, checked against the transcript,
    /// then the recap (the checked facts themselves, or a second request that writes it from them).
    private func quotedRecap(transcript: String, notes: [String]) async throws -> RecapDraft {
        var counts = QuotedCounts()
        let options = quotedOptions
        let lines = transcript.split(whereSeparator: \.isNewline).map(String.init)
        if options.each { return try await ledgerRecap(lines: lines) }
        let instructions = OpenModelRecapProtocol.quotedInstructions(options)
        var title = ""
        var entries: [OpenModelRecapProtocol.QuotedFact] = []
        /// One request, added to what was gathered. false: the answer could not be read.
        func add(_ answer: (title: String, facts: [OpenModelRecapProtocol.QuotedFact], tokens: Int)?) -> Bool {
            counts.requests += 1
            counts.generatedTokens += answer?.tokens ?? 0
            guard let answer else { return false }
            if title.isEmpty { title = answer.title }
            for var entry in answer.facts {
                if options.perLine {
                    // A cited line stands for the quote.
                    guard let number = entry.line, lines.indices.contains(number - 1) else { counts.unquoted += 1; continue }
                    entry.quote = lines[number - 1]
                }
                entries.append(entry)
            }
            return true
        }
        let notesText = notes.isEmpty ? "" : "Notes:\n" + notes.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        var readable = false
        if options.chunkLines > 0, lines.count > options.chunkLines + options.chunkLines / 2 {
            // Window by window; the three lines before a window come along for understanding.
            var start = 0
            while start < lines.count {
                var end = min(lines.count, start + options.chunkLines)
                if lines.count - end < options.chunkLines / 2 { end = lines.count }
                let message = OpenModelRecapProtocol.quotedMessage(lines: Array(lines[start ..< end]),
                                                                   context: Array(lines[max(0, start - 3) ..< start]),
                                                                   numbered: options.perLine, first: start + 1)
                if add(try await quotedAnswer(instructions, notesText + message, maxTokens: 300 + (end - start) * 60)) { readable = true }
                start = end
            }
        } else {
            readable = add(try await quotedAnswer(instructions, notesText + OpenModelRecapProtocol.quotedMessage(lines: lines, numbered: options.perLine),
                                                  maxTokens: max(maxRecapTokens, 1800)))
        }
        guard readable else { throw RecapError.modelFailure("qwen_unreadable_answer") }
        if options.coverage {
            // The lines no fact rests on, asked about once more.
            let covered = Set(entries.flatMap { QuotedFactCheck.lines(of: $0.quote, in: lines) })
            let open = QuotedFactCheck.uncovered(lines: lines, covered: covered)
            counts.uncovered = open.count
            if !open.isEmpty {
                let more = try? await quotedAnswer(instructions, OpenModelRecapProtocol.quotedMessage(lines: lines, numbered: options.perLine, marked: Set(open)),
                                                   maxTokens: 200 + open.count * 60)
                _ = add(more ?? nil)
            }
        }
        var filled = Set<Int>()
        if options.fill {
            // Every line no fact rests on (or, with `gaps`, whose facts leave out something code can see),
            // on its own with the lines before it.
            var resting: [Int: [String]] = [:]
            for entry in entries {
                for place in QuotedFactCheck.lines(of: entry.quote, in: lines) { resting[place, default: []].append(entry.fact) }
            }
            let open = options.gaps
                ? lines.indices.filter { QuotedFactCheck.hasGap(line: lines[$0], facts: resting[$0] ?? []) }
                : QuotedFactCheck.uncovered(lines: lines, covered: Set(resting.keys), minimumWords: 3)
            counts.uncovered = open.count
            for index in open {
                let known = resting[index] ?? []
                let message = OpenModelRecapProtocol.quotedMessage(lines: [lines[index]],
                                                                   context: Array(lines[max(0, index - options.contextLines) ..< index]),
                                                                   known: known)
                let first = entries.count
                _ = add(try? await quotedAnswer(instructions, message, maxTokens: 260))
                // Only what rests on that line and is not there already.
                var own: [OpenModelRecapProtocol.QuotedFact] = []
                for entry in entries[first...] where QuotedFactCheck.line(of: entry.quote, in: lines) == index
                    && !QuotedFactCheck.repeats(entry.fact, known: known + own.map(\.fact)) { own.append(entry) }
                entries.removeSubrange(first...)
                for entry in own { filled.insert(entries.count); entries.append(entry) }
            }
            if options.check, !filled.isEmpty {
                let order = filled.sorted()
                let answer = try? await generate(instructions: OpenModelRecapProtocol.checkInstructions,
                                                 prompt: OpenModelRecapProtocol.checkMessage(notes: order.map { entries[$0].fact }, lines: lines),
                                                 maxTokens: 40 + order.count * 22)
                counts.requests += 1
                counts.generatedTokens += lastMetrics.generatedTokens
                if let out = answer.flatMap({ OpenModelRecapProtocol.parseCheck($0, count: order.count) }) {
                    counts.settled = out.count
                    let gone = Set(out.map { order[$0] })
                    entries = entries.indices.filter { !gone.contains($0) }.map { entries[$0] }
                }
            }
        }
        counts.listed = entries.count
        var kept: [String] = []
        var places: [Int] = []
        var quotes: [String] = []
        var seen = Set<String>()
        var restatements = 0
        for entry in entries {
            guard let place = QuotedFactCheck.line(of: entry.quote, in: lines) else { counts.unquoted += 1; continue }
            var fact = entry.fact
            // A question copied as a fact is not one.
            if fact.hasSuffix("?") || (options.fill && QuotedFactCheck.isReportedQuestion(fact)) { continue }
            if QuotedFactCheck.losesDenial(quote: entry.quote, fact: fact) {
                // A cited line can hold several facts, only one of them with the "not": no restatement there.
                if options.perLine { counts.denialsDropped += 0 } else {
                    // One short request: the quote itself, restated as a recap sentence that keeps its "not".
                    var restored: String?
                    if restatements < 4 {
                        restatements += 1
                        counts.requests += 1
                        if let again = try? await restate(entry.quote), !QuotedFactCheck.losesDenial(quote: entry.quote, fact: again) { restored = again }
                        counts.generatedTokens += lastMetrics.generatedTokens
                    }
                    guard let restored else { counts.denialsDropped += 1; continue }
                    counts.denialsRestored += 1
                    fact = restored
                }
            }
            let sentence = QuotedFactCheck.sentence(fact)
            if !sentence.isEmpty, seen.insert(sentence.lowercased()).inserted {
                kept.append(sentence)
                places.append(place)
                quotes.append(entry.quote)
            }
        }
        // In the order of the conversation (a coverage request adds earlier lines last).
        let order = kept.indices.sorted { (places[$0], $0) < (places[$1], $1) }
        kept = order.map { kept[$0] }
        quotes = order.map { quotes[$0] }
        if options.settle, kept.count > 1 {
            let answer = try? await generate(instructions: OpenModelRecapProtocol.settleInstructions,
                                             prompt: OpenModelRecapProtocol.settleMessage(facts: kept), maxTokens: 120)
            counts.requests += 1
            counts.generatedTokens += lastMetrics.generatedTokens
            // Never more than a fifth of the facts, and never a fact that carries a denial or a correction.
            if let outdated = answer.flatMap({ OpenModelRecapProtocol.parseOutdated($0, count: kept.count) })?
                .filter({ !QuotedFactCheck.hasDenial(kept[$0]) }), !outdated.isEmpty, outdated.count * 5 <= kept.count
            {
                counts.settled = outdated.count
                quotes = kept.indices.filter { !outdated.contains($0) }.map { quotes[$0] }
                kept = kept.indices.filter { !outdated.contains($0) }.map { kept[$0] }
            }
        }
        if options.replies {
            let changed = await settled(statements: kept, quotes: quotes, lines: lines, after: options.replyLines, rewrite: options.settled)
            counts.requests += kept.count + (options.settled ? changed.count : 0)
            if changed.count < kept.count {
                let all = zip(kept, quotes).map { QuotedEvidence(statement: $0, quote: $1) }
                let out = Self.applying(changed, to: all)
                kept = out.map(\.statement)
                quotes = out.map(\.quote)
            }
        }
        let parsed = (title: title, facts: entries)
        guard !kept.isEmpty else { throw RecapError.modelFailure("qwen_no_quoted_fact") }
        lastQuotedCounts = counts
        guard recapStyle == .quotedNarrative else {
            // The statements are the facts themselves: each travels with its quote, for the app's checks.
            var draft = RecapDraft(title: parsed.title, summary: kept.joined(separator: " "))
            draft.quotedEvidence = zip(kept, quotes).map { QuotedEvidence(statement: $0, quote: $1) }
            return draft
        }
        let written = try await generate(instructions: OpenModelRecapProtocol.fromFactsInstructions,
                                         prompt: OpenModelRecapProtocol.fromFactsMessage(facts: kept), maxTokens: maxRecapTokens)
        counts.requests += 1
        counts.generatedTokens += lastMetrics.generatedTokens
        guard var draft = OpenModelRecapProtocol.parseRecap(written, fallbackTitle: parsed.title)?.draft, !draft.summary.isEmpty else {
            lastQuotedCounts = counts
            return RecapDraft(title: parsed.title, summary: kept.joined(separator: " "))
        }
        // The last check: a fact with a "not" that the written recap no longer carries is added as it is.
        var statements: [String] = draft.keyPoints
        draft.summary.enumerateSubstrings(in: draft.summary.startIndex..., options: .bySentences) { piece, _, _, _ in
            if let piece { statements.append(piece) }
        }
        let missing = QuotedFactCheck.denialsMissing(from: statements, facts: kept)
        counts.denialsReadded = missing.count
        draft.keyPoints += missing
        lastQuotedCounts = counts
        return draft
    }

    /// The ledger of the last `each` recap (notes with their lines, replaced ones included).
    public private(set) var lastLedger = FactLedger()

    /// One line of a conversation added to a ledger (`FactLedger`): a single short request.
    /// false: the answer could not be read (the ledger is unchanged).
    @discardableResult
    public func note(line index: Int, of lines: [String], into ledger: inout FactLedger, options: OpenModelRecapProtocol.QuotedOptions) async throws -> Bool {
        let context = Array(lines[max(0, index - options.contextLines) ..< index])
        let related = options.replacing ? ledger.related(to: (context.suffix(2) + [lines[index]]).joined(separator: " ")) : []
        let answer = try await generate(instructions: OpenModelRecapProtocol.ledgerInstructions(people: options.people, replacing: options.replacing),
                                        prompt: OpenModelRecapProtocol.ledgerMessage(context: context, line: lines[index], related: related),
                                        maxTokens: 220)
        guard let parsed = OpenModelRecapProtocol.parseLedger(answer) else { return false }
        var notes = parsed.notes
        // The line denies or limits something and no note of it shows that: the line restated once.
        if QuotedFactCheck.hasDenial(lines[index]), !notes.isEmpty, QuotedFactCheck.words(lines[index]).count >= 4,
           !notes.contains(where: { !QuotedFactCheck.losesDenial(quote: lines[index], fact: $0) }),
           let again = try? await restate(lines[index]), !QuotedFactCheck.losesDenial(quote: lines[index], fact: again)
        {
            notes.append(again)
        }
        ledger.add(line: index, notes: notes, replaces: parsed.replaces, offered: related.map(\.id), question: parsed.question)
        return true
    }

    private func ledgerRecap(lines: [String]) async throws -> RecapDraft {
        var counts = QuotedCounts()
        var ledger = FactLedger()
        var readable = 0
        for index in lines.indices {
            if try await note(line: index, of: lines, into: &ledger, options: quotedOptions) { readable += 1 } else { counts.unquoted += 1 }
            counts.requests += 1
            counts.generatedTokens += lastMetrics.generatedTokens
        }
        counts.listed = ledger.notes.count
        counts.settled = ledger.notes.count - ledger.standing.count
        lastQuotedCounts = counts
        lastLedger = ledger
        guard readable > 0, !ledger.standing.isEmpty else { throw RecapError.modelFailure("qwen_no_quoted_fact") }
        let named = try? await generate(instructions: OpenModelRecapProtocol.titleInstructions,
                                        prompt: "Notes:\n" + ledger.standing.prefix(30).map { "- " + $0.text }.joined(separator: "\n"), maxTokens: 40)
        return RecapDraft(title: named.flatMap(OpenModelRecapProtocol.parseTitle) ?? "Conversation", summary: ledger.summary)
    }

    private func quotedAnswer(_ instructions: String, _ message: String, maxTokens: Int) async throws
        -> (title: String, facts: [OpenModelRecapProtocol.QuotedFact], tokens: Int)?
    {
        let answer = try await generate(instructions: instructions, prompt: message, maxTokens: maxTokens)
        guard let parsed = OpenModelRecapProtocol.parseQuotedFacts(answer) else { return nil }
        return (parsed.title, parsed.facts, lastMetrics.generatedTokens)
    }

    /// Diarization v2 experiment: the speakers of utterances the audio left without one, as the
    /// model reads them from the context (`OpenModelRecapProtocol.speakerInstructions`). Keys are
    /// 0-based line indices; a line it calls unknown, or does not answer, is not in the result.
    public func resolveSpeakers(lines: [(text: String, speaker: Int?)]) async throws -> [Int: Int] {
        let open = lines.count { $0.speaker == nil }
        guard open > 0, lines.contains(where: { $0.speaker != nil }) else { return [:] }
        let answer = try await generate(instructions: OpenModelRecapProtocol.speakerInstructions,
                                        prompt: OpenModelRecapProtocol.speakerMessage(lines: lines), maxTokens: 40 + open * 16)
        guard let speakers = OpenModelRecapProtocol.parseSpeakers(answer, lines: lines) else { throw RecapError.modelFailure("qwen_unreadable_answer") }
        return speakers
    }

    public func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        let answer = try await generate(instructions: OpenModelRecapProtocol.updateInstructions,
                                        prompt: OpenModelRecapProtocol.updateMessage(previous: previous, newTranscript: newTranscript),
                                        maxTokens: 350)
        guard var parsed = OpenModelRecapProtocol.parseRecap(answer, fallbackTitle: previous.title) else {
            throw RecapError.modelFailure("qwen_unreadable_answer")
        }
        // The addition only; `ConversationRecapEngine` merges it with the earlier recap.
        parsed.draft.title = previous.title
        parsed.draft.outdated = parsed.outdated
        return parsed.draft
    }

    public func rewrite(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft {
        let answer = try await generate(instructions: OpenModelRecapProtocol.rewriteInstructions,
                                        prompt: OpenModelRecapProtocol.rewriteMessage(previous: previous, newTranscript: newTranscript),
                                        maxTokens: maxRecapTokens)
        guard var parsed = OpenModelRecapProtocol.parseRecap(answer, fallbackTitle: previous.title) else {
            throw RecapError.modelFailure("qwen_unreadable_answer")
        }
        parsed.draft.title = previous.title
        return parsed.draft
    }

    /// The `replies` option: the statements that the lines after their quote turned down or changed,
    /// by the model's own reading (one short request each). A statement whose quote is the last line,
    /// or whose answer cannot be read, stays.
    ///
    /// Guards in code, because the model's one-word answer is noisy: a statement that itself carries a
    /// denial or a correction is not asked about (it reports the change), and a later line that is
    /// only a question is not shown (a doubt is not a correction).
    public func takenBack(statements: [String], quotes: [String], lines: [String], after: Int = 2) async -> Set<Int> {
        var gone = Set<Int>()
        for (index, statement) in statements.enumerated() where index < quotes.count {
            if QuotedFactCheck.hasDenial(statement) { continue }
            guard let place = QuotedFactCheck.lines(of: quotes[index], in: lines).max(), place + 1 < lines.count else { continue }
            let later = lines[(place + 1) ..< min(lines.count, place + 1 + after)]
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasSuffix("?") || $0.contains(". ") }
            if later.isEmpty { continue }
            let answer = try? await generate(instructions: OpenModelRecapProtocol.replyInstructions,
                                             prompt: OpenModelRecapProtocol.replyMessage(fact: statement, line: lines[place], after: later),
                                             maxTokens: 8)
            if answer.flatMap(OpenModelRecapProtocol.parseReply) == true { gone.insert(index) }
        }
        return gone
    }

    /// `takenBack`, and with `rewrite` what the later lines settled instead: for every statement the
    /// model calls changed, a sentence that names what was turned down, with the later line it rests
    /// on as its quote - or nil (the statement is just left out) when the model's sentence cannot be
    /// read or carries no denial.
    public func settled(statements: [String], quotes: [String], lines: [String], after: Int = 2, rewrite: Bool) async -> [Int: QuotedEvidence?] {
        var out: [Int: QuotedEvidence?] = [:]
        for index in await takenBack(statements: statements, quotes: quotes, lines: lines, after: after).sorted() {
            out[index] = QuotedEvidence?.none
            guard rewrite, let place = QuotedFactCheck.lines(of: quotes[index], in: lines).max() else { continue }
            let later = Array(lines[(place + 1) ..< min(lines.count, place + 1 + after)])
            let answer = try? await generate(instructions: OpenModelRecapProtocol.settledInstructions,
                                             prompt: OpenModelRecapProtocol.replyMessage(fact: statements[index], line: lines[place], after: later),
                                             maxTokens: 70)
            guard let sentence = answer.flatMap(OpenModelRecapProtocol.parseSentence), QuotedFactCheck.hasDenial(sentence) else { continue }
            // The quote: the later line that shares most words with the sentence.
            let words = Set(QuotedFactCheck.words(sentence))
            guard let best = later.max(by: { Set(QuotedFactCheck.words($0)).intersection(words).count < Set(QuotedFactCheck.words($1)).intersection(words).count })
            else { continue }
            out[index] = QuotedEvidence(statement: QuotedFactCheck.sentence(sentence), quote: best)
        }
        return out
    }

    /// The statements with the changed ones left out or replaced by what was settled (once each).
    public static func applying(_ changed: [Int: QuotedEvidence?], to all: [QuotedEvidence]) -> [QuotedEvidence] {
        var out: [QuotedEvidence] = []
        let standing = all.indices.filter { changed[$0] == nil }.map { all[$0].statement }
        var added: [String] = []
        for (index, item) in all.enumerated() {
            guard let entry = changed[index] else { out.append(item); continue }
            guard let new = entry, !QuotedFactCheck.repeats(new.statement, known: standing + added) else { continue }
            added.append(new.statement)
            out.append(new)
        }
        return out
    }

    public func restate(_ statement: String) async throws -> String {
        let answer = try await generate(instructions: OpenModelRecapProtocol.restateInstructions,
                                        prompt: "Sentence:\n" + statement, maxTokens: 90)
        guard let sentence = OpenModelRecapProtocol.parseSentence(answer) else { throw RecapError.modelFailure("qwen_unreadable_answer") }
        return sentence
    }

    public func complete(lines: [String], targets: [Int]) async throws -> [Int: String] {
        guard !targets.isEmpty else { return [:] }
        let answer = try await generate(instructions: OpenModelRecapProtocol.completeInstructions,
                                        prompt: OpenModelRecapProtocol.completeMessage(lines: lines, targets: targets),
                                        maxTokens: 40 + targets.count * 50)
        guard let sentences = OpenModelRecapProtocol.parseCompletions(answer, targets: targets) else {
            throw RecapError.modelFailure("qwen_unreadable_answer")
        }
        return sentences
    }

    public func evidence(for statements: [String], in lines: [String]) async throws -> [StatementEvidence]? {
        guard !statements.isEmpty else { return [] }
        let answer = try await generate(instructions: OpenModelRecapProtocol.verifyInstructions,
                                        prompt: OpenModelRecapProtocol.verifyMessage(statements: statements, lines: lines),
                                        maxTokens: 30 + statements.count * 28)
        return OpenModelRecapProtocol.parseVerdicts(answer, count: statements.count)
    }

    // MARK: Generation

    private func generate(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        SummaryRequest.current?.record(.queue)
        return try await execution.perform {
            try await self.generateSerial(instructions: instructions, prompt: prompt, maxTokens: maxTokens)
        }
    }

    private func generateSerial(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        let container = try await ensureLoaded()
        try Task.checkCancellation()
        try SummaryRequest.current?.check()
        let started = Date()
        SummaryRequest.current?.record(.generation)
        var parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0)
        #if targetEnvironment(simulator)
        // Bound a CPU prefill forward so cancellation is checked between smaller chunks.
        parameters.prefill = PrefillParameters(stepSize: 64)
        #endif
        let session = ChatSession(
            container, instructions: instructions,
            generateParameters: parameters,
            additionalContext: ["enable_thinking": false])
        var text = ""
        var metrics = Metrics(loadSeconds: loadSeconds ?? 0)
        var firstOutput = true
        do {
            for try await event in session.streamDetails(to: prompt) {
                try Task.checkCancellation()
                switch event {
                case .chunk(let piece):
                    if firstOutput {
                        firstOutput = false
                        SummaryRequest.current?.record(.firstOutput, .completed, duration: Date().timeIntervalSince(started))
                    }
                    text += piece
                case .info(let info):
                    metrics.promptTokens = info.promptTokenCount
                    metrics.generatedTokens = info.generationTokenCount
                    metrics.promptSeconds = info.promptTime
                    metrics.generateSeconds = info.generateTime
                default: break
                }
            }
        } catch is CancellationError {
            await session.synchronize()
            SummaryRequest.current?.record(.cleanup, .completed)
            throw CancellationError()
        } catch {
            await session.synchronize()
            // The kind only: errors can quote the prompt, which holds the transcript.
            throw RecapError.modelFailure("qwen_generation_" + String(describing: type(of: error)))
        }
        await session.synchronize()
        try Task.checkCancellation()
        try SummaryRequest.current?.check()
        metrics.totalSeconds = Date().timeIntervalSince(started)
        SummaryRequest.current?.record(.generation, .completed, duration: metrics.totalSeconds)
        metrics.activeBytes = MLX.Memory.activeMemory
        metrics.peakBytes = MLX.Memory.peakMemory
        lastMetrics = metrics
        return text
    }
}

/// Reads the tokenizer (and its chat template) from the model directory with swift-transformers.
struct HubTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int]
    {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
