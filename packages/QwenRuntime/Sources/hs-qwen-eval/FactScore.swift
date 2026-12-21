// Summary fact score (diarization v2): how many facts of a scripted test recording the final
// summary states, how many statements are wrong, negations on their own, and whether the
// speakers named for a statement are the ones who said it. Deterministic word matching against
// a hand-written fact list (`tools/summary_facts/*.facts.json`); synthetic dialogues only.
import ConversationUnderstanding
import Foundation
import QwenRuntime
import SpeakerDiarization
import SummaryPostprocessing

struct GoldFact: Codable {
    var id: String
    var text: String
    /// Every group needs one alternative inside one sentence of the summary.
    var all: [[String]]
    /// Script speakers who said or confirmed it.
    var said_by: [Int]?
    /// The point of the fact is a "not", "no", "only" or "nobody" that must survive.
    var negation: Bool?
}

struct GoldMustNot: Codable {
    var text: String
    var all: [[String]]
    var unless: [String]?
    /// The wrong statement is a dropped or reversed negation.
    var negation: Bool?
    /// Facts that a sentence breaking this rule does not state, although their words are in it.
    var voids: [String]?
}

struct GoldFile: Codable {
    var dialog: String
    var facts: [GoldFact]
    var must_not: [GoldMustNot]
}

struct FactScoreItem: Codable {
    var name: String
    /// `<name>.script.json`: [{"speaker", "start", "end", "text"}].
    var script: String
    var facts: String
    /// `hs-diarize --json` output for the recording; nil: no speakers (text only).
    var diarization: String?
    /// The script speaker who is the listener (their voice was enrolled), if any.
    var me: Int?
}

struct ScriptEntry: Codable {
    var speaker: Int
    var start: Double
    var end: Double
    var text: String
}

/// What `hs-diarize --json` reported for one recording.
struct DiarizationRun {
    var turns: [SpeakerTurn] = []
    /// Hypothesis voice → script speaker (by shared talking time; 0: none).
    var reference: [Int: Int] = [:]
    var background: Set<Int> = []
    var listener: Int?
    /// `--voiceprint` runs: likeness of each voice and of each script line to the listener's voice print.
    var voiceSimilarity: [Int: Double] = [:]
    var lineSimilarity: [Double] = []

    init?(path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for turn in object["turns"] as? [[String: Any]] ?? [] {
            guard let speaker = turn["speaker"] as? Int, let start = turn["start"] as? Double, let end = turn["end"] as? Double else { continue }
            turns.append(SpeakerTurn(speaker: speaker, start: start, end: end))
        }
        for voice in object["voices"] as? [[String: Any]] ?? [] {
            guard let number = voice["voice"] as? Int else { continue }
            reference[number] = voice["reference"] as? Int ?? 0
            if voice["background"] as? Bool == true { background.insert(number) }
        }
        if let listener = object["listener"] as? Int, listener > 0 { self.listener = listener }
        for (voice, value) in object["voiceprint_voices"] as? [String: Double] ?? [:] { if let number = Int(voice) { voiceSimilarity[number] = value } }
        lineSimilarity = object["voiceprint_lines"] as? [Double] ?? []
    }
}

enum FactMatch {
    /// Lower case, punctuation to spaces, padded with one space on each side.
    static func padded(_ text: String) -> String { " " + normalize(text) + " " }

    /// An alternative keeps a leading or trailing space as a word boundary ("not " does not match "nothing").
    static func alternative(_ text: String) -> String {
        (text.hasPrefix(" ") ? " " : "") + normalize(text) + (text.hasSuffix(" ") ? " " : "")
    }

    static func holds(_ groups: [[String]], in sentence: String) -> Bool {
        groups.allSatisfy { group in group.contains { sentence.contains(alternative($0)) } }
    }

    /// A sentence that reports a question or a suggestion as such asserts nothing about its content
    /// ("Someone asked if the forms were printed", "Someone suggested room 204").
    static let reported = [" asked if ", " asking if ", " asked whether ", " asking whether ", " asks if ", " asks whether ", " suggested ", " suggests ",
                           " offered to ", " proposed ", " was suggested ", " was proposed "]

    static func violates(_ item: GoldMustNot, _ sentence: String) -> Bool {
        holds(item.all, in: sentence) && !(item.unless ?? []).contains { sentence.contains(alternative($0)) }
            && !reported.contains { sentence.contains($0) }
    }
}

struct FactScoreResult: Codable {
    var name: String
    var isSummary: Bool
    var factsRight: [String] = []
    var factsMissed: [String] = []
    var wrong: [String] = []
    var negationsKept = 0
    var negationsTotal = 0
    /// Wrong statements that are a dropped or reversed negation.
    var negationsWrong = 0
    /// Sentences that state no listed fact and break no rule: read by hand.
    var unmatched: [String] = []
    var statements = 0
    /// Statements with speakers named: the named ones said it / someone else did / no listed fact.
    var whoRight = 0
    var whoWrong = 0
    var whoUnscored = 0
    var whoDetail: [String] = []
    var who: [AttributedStatement] = []
    var seconds = 0.0
    var title = ""
    var summary = ""
    var keyPoints: [String] = []
    var corrections: [String] = []
    var speakersFound = 0
    var utterancesWithSpeaker = 0
    var utterances = 0
    /// Utterances against the script: speaker right / wrong / none, as the summary engine got them.
    var linesRight = 0
    var linesWrong = 0
    var linesNone = 0
    /// Speaker resolution by the model: utterances it gave a speaker, and seconds it took.
    var resolved = 0
    var resolveSeconds = 0.0
    var requests = 0
    var generatedTokens = 0
    var wallSeconds = 0.0
    var note = ""
}

enum FactScorer {
    static let origin = Date(timeIntervalSince1970: 1_780_000_000)

    /// How the speakers of the utterances are decided.
    enum Who: String {
        /// The diarizer's voices, numbered (the app as it is).
        case numbered
        /// Listener or someone else, the listener being the voice of the enrollment recording put
        /// in front of the audio (`EnrolledVoice`; the diarization file is a `--enroll` run).
        case enrolled
        /// Listener or someone else, the listener being the diarized voice most like the voice print.
        case voiceprint
        /// Listener or someone else, each line on its own by its likeness to the voice print; no diarizer.
        case lines

        var isBinary: Bool { self != .numbered }
    }

    struct Labelled {
        var excerpt: ConversationExcerpt
        /// Per script line: the speaker given (after any relabelling), before the model resolves any.
        var speakers: [Int?]
    }

    /// Voice print thresholds, chosen on the development dialogues (science_fair, clinic).
    static let voiceThreshold = 0.75
    static let lineMine = 0.70
    static let lineOther = 0.50

    /// The script as the app would hold it, with the speakers the diarization run gives.
    /// Binary modes: the listener is speaker 1, everyone else speaker 2.
    static func labelled(script: [ScriptEntry], run: DiarizationRun?, who: Who = .numbered) -> Labelled {
        let policy = ConversationBufferPolicy(lookBack: 300, maximumUtterances: 120, maximumCharacters: 12000)
        var rolling = RollingConversationBuffer(policy: policy)
        rolling.begin(at: origin)
        let lines = script.map { AlignmentEvaluation.ScriptLine(speaker: $0.speaker, start: $0.start, end: $0.end, text: $0.text) }
        let words = lines.map(AlignmentEvaluation.spreadWords)
        for (line, spans) in zip(script, words) {
            let end = origin.addingTimeInterval(line.end)
            rolling.append(BufferedUtterance(text: line.text, start: origin.addingTimeInterval(line.start), end: end,
                                             wordSpans: spans.map { DateInterval(start: origin.addingTimeInterval($0.start),
                                                                                 end: origin.addingTimeInterval(max($0.end, $0.start))) }),
                           now: end)
        }
        let whole = rolling.excerpt(now: origin.addingTimeInterval((script.map(\.end).max() ?? 0) + 1))
        guard let run, whole.utterances.count == script.count else { return Labelled(excerpt: whole, speakers: script.map { _ in nil }) }
        if who == .lines {
            guard run.lineSimilarity.count == script.count else { return Labelled(excerpt: whole, speakers: script.map { _ in nil }) }
            let speakers: [Int?] = run.lineSimilarity.map { $0 >= lineMine ? 1 : ($0 <= lineOther ? 2 : nil) }
            return Labelled(excerpt: whole.labelled(speakers: speakers), speakers: speakers)
        }
        let aligned = SpeakerLabeler.align(utterances: script.map { (start: $0.start, end: $0.end) }, words: words, turns: run.turns,
                                           background: run.background)
        var background = run.background
        var rename: (Int) -> Int = { $0 }
        if who.isBinary {
            let listener = who == .enrolled ? run.listener : VoicePrint.listener(similarities: run.voiceSimilarity, threshold: voiceThreshold)
            rename = { $0 == listener ? 1 : 2 }
            // Everyone else is one "speaker": background voices stay out by keeping their own number.
            background = Set(run.background.filter { $0 != listener }.map { $0 + 100 })
            let plain = rename
            rename = { run.background.contains($0) && $0 != listener ? $0 + 100 : plain($0) }
        }
        let speakers = aligned.assignments.map { $0.speaker.map(rename) }
        let labelled = whole.labelled(speakers: speakers,
                                      pieces: aligned.pieces.map { $0.map { (words: $0.words, speaker: rename($0.speaker)) } },
                                      background: background)
        return Labelled(excerpt: labelled, speakers: speakers)
    }

    /// The excerpt with the speakers the model read from the context for utterances without one.
    static func filling(_ excerpt: ConversationExcerpt, with resolved: [Int: Int]) -> ConversationExcerpt {
        var copy = excerpt
        for (index, speaker) in resolved where copy.utterances.indices.contains(index) && copy.utterances[index].speaker == nil {
            copy.utterances[index].speaker = speaker
        }
        return copy
    }

    /// Utterances of the excerpt against the script's speakers: (right, wrong, without a speaker).
    /// A cut utterance is judged by the script line it lies in. Binary: 1 is the listener `me`.
    static func lineTally(_ excerpt: ConversationExcerpt, script: [ScriptEntry], run: DiarizationRun?, who: Who, me: Int?) -> (Int, Int, Int) {
        var right = 0, wrong = 0, none = 0
        for utterance in excerpt.utterances {
            let middle = (utterance.start.timeIntervalSince(origin) + utterance.end.timeIntervalSince(origin)) / 2
            guard let line = script.first(where: { $0.start <= middle && middle <= $0.end && $0.text.contains(utterance.text.prefix(12)) })
                ?? script.first(where: { $0.start <= middle && middle <= $0.end }) else { continue }
            guard let speaker = utterance.speaker else { none += 1; continue }
            let isRight = who.isBinary ? (speaker == 1) == (line.speaker == me) : run?.reference[speaker] == line.speaker
            if isRight { right += 1 } else { wrong += 1 }
        }
        return (right, wrong, none)
    }

    /// The sentences of a summary; a piece that ends with a title ("Mrs.", "Dr.") belongs to the next.
    static func statements(of text: String) -> [String] {
        var result: [String] = []
        var carried = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { substring, _, _, _ in
            guard let piece = substring?.trimmingCharacters(in: .whitespacesAndNewlines), !piece.isEmpty else { return }
            let whole = carried.isEmpty ? piece : carried + " " + piece
            let last = whole.lowercased().split(separator: " ").last ?? ""
            if ["mr.", "mrs.", "ms.", "dr.", "st."].contains(last) { carried = whole } else { result.append(whole); carried = "" }
        }
        if !carried.isEmpty { result.append(carried) }
        return result
    }

    /// A saved result as a recap again, for scoring it anew after the fact list changed.
    static func recap(from saved: FactScoreResult) -> ConversationRecap {
        var recap = ConversationRecap(title: saved.title, summary: saved.summary, keyPoints: saved.keyPoints,
                                      source: saved.isSummary ? .languageModel : .unavailable, corrections: saved.corrections)
        recap.speakerStatements = saved.who
        recap.modelSeconds = saved.seconds
        return recap
    }

    static func score(name: String, recap: ConversationRecap, gold: GoldFile, run: DiarizationRun?, me: Int?, who: Who = .numbered) -> FactScoreResult {
        var result = FactScoreResult(name: name, isSummary: recap.isSummary)
        result.title = recap.title
        result.summary = recap.summary
        result.keyPoints = recap.keyPoints
        result.corrections = recap.corrections
        result.who = recap.speakerStatements
        result.seconds = recap.modelSeconds
        let raw = recap.isSummary ? statements(of: recap.summary) + recap.keyPoints : []
        let padded = raw.map(FactMatch.padded)
        result.statements = padded.count
        var used = Set<Int>()
        for fact in gold.facts {
            let voiding = gold.must_not.filter { $0.voids?.contains(fact.id) == true }
            let hits = padded.indices.filter { index in
                FactMatch.holds(fact.all, in: padded[index]) && !voiding.contains { FactMatch.violates($0, padded[index]) }
            }
            if fact.negation == true { result.negationsTotal += 1 }
            if hits.isEmpty { result.factsMissed.append(fact.id) } else {
                result.factsRight.append(fact.id)
                used.formUnion(hits)
                if fact.negation == true { result.negationsKept += 1 }
            }
        }
        for item in gold.must_not {
            let hits = padded.indices.filter { FactMatch.violates(item, padded[$0]) }
            guard !hits.isEmpty else { continue }
            result.wrong.append(item.text)
            used.formUnion(hits)
            if item.negation == true { result.negationsWrong += 1 }
        }
        result.unmatched = padded.indices.filter { !used.contains($0) }.map { raw[$0] }
        // Who said it: the speakers the app names for a statement, against the script.
        for entry in recap.speakerStatements {
            let sentence = FactMatch.padded(entry.statement)
            let matched = gold.facts.filter { fact in
                fact.said_by != nil && FactMatch.holds(fact.all, in: sentence)
                    && !gold.must_not.contains { $0.voids?.contains(fact.id) == true && FactMatch.violates($0, sentence) }
            }
            guard !matched.isEmpty else { result.whoUnscored += 1; continue }
            var truth = Set(matched.flatMap { $0.said_by ?? [] })
            var named = Set(entry.speakers.map { run?.reference[$0] ?? 0 })
            if who.isBinary {
                // 1: the listener, 2: someone else.
                truth = Set(truth.map { $0 == me ? 1 : 2 })
                named = Set(entry.speakers)
            }
            let isRight = named.isSubset(of: truth)
            if isRight { result.whoRight += 1 } else { result.whoWrong += 1 }
            result.whoDetail.append("\(isRight ? "ok " : "BAD") named \(named.sorted()) said \(truth.sorted()) [\(matched.map(\.id).joined(separator: ","))]")
        }
        return result
    }

    static func report(_ results: [FactScoreResult], label: String) -> String {
        func sum(_ value: (FactScoreResult) -> Int) -> Int { results.reduce(0) { $0 + value($1) } }
        var lines = ["=== \(label) ===",
                     "recording                 facts right/total  wrong  negations kept/total (wrong)  who right/wrong/unnamed  model s"]
        for result in results {
            let total = result.factsRight.count + result.factsMissed.count
            let unnamed = result.statements - result.whoRight - result.whoWrong - result.whoUnscored
            lines.append(String(format: "%-25@ %5d/%-3d %12d %9d/%-3d (%d) %15d/%d/%d %12.1f%@", result.name as NSString,
                                result.factsRight.count, total, result.wrong.count, result.negationsKept, result.negationsTotal,
                                result.negationsWrong, result.whoRight, result.whoWrong, unnamed, result.seconds,
                                result.isSummary ? "" : "  NO SUMMARY"))
        }
        let statements = sum(\.statements)
        lines.append(String(format: "%-25@ %5d/%-3d %12d %9d/%-3d (%d) %15d/%d/%d", "total" as NSString, sum { $0.factsRight.count },
                            sum { $0.factsRight.count + $0.factsMissed.count }, sum { $0.wrong.count }, sum(\.negationsKept),
                            sum(\.negationsTotal), sum(\.negationsWrong), sum(\.whoRight), sum(\.whoWrong),
                            statements - sum(\.whoRight) - sum(\.whoWrong) - sum(\.whoUnscored)))
        lines.append("utterances given to the summary: speaker right \(sum(\.linesRight)), wrong \(sum(\.linesWrong)), none \(sum(\.linesNone))"
            + "; resolved by the model \(sum(\.resolved)); wall time per recording "
            + String(format: "%.1f s", results.reduce(0) { $0 + $1.wallSeconds } / Double(max(results.count, 1))))
        lines.append("statements \(statements); stating no listed fact (read by hand) \(sum { $0.unmatched.count }); "
            + "named but about no listed fact \(sum(\.whoUnscored)); no summary \(results.count { !$0.isSummary }) of \(results.count)")
        return lines.joined(separator: "\n")
    }
}

/// Remembers the model's answers within one run: recordings that give the model the same
/// transcript (the same recording with another listener) are not generated twice. The model is
/// greedy, so the answer would be the same.
actor CachingSummarizer: ConversationSummarizing {
    let base: any ConversationSummarizing
    private var recaps: [String: RecapDraft] = [:]
    private var restated: [String: String] = [:]
    private(set) var hits = 0
    /// The model's last recap as it came, before the app's checks (`--raw`).
    private(set) var lastDraft: RecapDraft?
    func forgetDraft() { lastDraft = nil }

    private let file: String?
    private struct Stored: Codable {
        struct Draft: Codable { var title: String; var summary: String; var statements: [String]; var quotes: [String] }
        var recaps: [String: Draft] = [:]
        var restated: [String: String] = [:]
    }

    init(base: any ConversationSummarizing, file: String? = nil) {
        self.base = base
        self.file = file
        if let file, let data = FileManager.default.contents(atPath: file), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            restated = stored.restated
            for (key, value) in stored.recaps {
                var draft = RecapDraft(title: value.title, summary: value.summary)
                draft.quotedEvidence = zip(value.statements, value.quotes).map { QuotedEvidence(statement: $0, quote: $1) }
                recaps[key] = draft
            }
        }
    }

    /// Synthetic test conversations only (the file holds transcript text).
    func save() {
        guard let file else { return }
        var stored = Stored(restated: restated)
        for (key, draft) in recaps {
            stored.recaps[key] = .init(title: draft.title, summary: draft.summary, statements: draft.quotedEvidence.map(\.statement),
                                       quotes: draft.quotedEvidence.map(\.quote))
        }
        try? JSONEncoder().encode(stored).write(to: URL(fileURLWithPath: file))
    }

    func isAvailable() async -> Bool { await base.isAvailable() }
    func prewarm() async {}
    func recap(transcript: String, notes: [String]) async throws -> RecapDraft {
        let key = transcript + "\u{1}" + notes.joined(separator: "\u{1}")
        if let known = recaps[key] { hits += 1; let judged = await self.judged(known, transcript: transcript); lastDraft = judged; return judged }
        let draft = try await base.recap(transcript: transcript, notes: notes)
        recaps[key] = draft
        let judged = await self.judged(draft, transcript: transcript)
        lastDraft = judged
        return judged
    }

    /// `--reply-judge`: the model's reading of the lines after each quote, applied to a stored draft
    /// (the same drafts as the other ways of checking). Verdicts are kept per statement and transcript.
    private var judge: (@Sendable ([String], [String], [String]) async -> [Int: QuotedEvidence?])?
    private var verdicts: [String: [Int: QuotedEvidence?]] = [:]
    private(set) var judgedAway = 0
    func setJudge(_ judge: @escaping @Sendable ([String], [String], [String]) async -> [Int: QuotedEvidence?]) { self.judge = judge }
    private func judged(_ draft: RecapDraft, transcript: String) async -> RecapDraft {
        guard let judge, !draft.quotedEvidence.isEmpty else { return draft }
        let statements = draft.quotedEvidence.map(\.statement), quotes = draft.quotedEvidence.map(\.quote)
        let gone: [Int: QuotedEvidence?]
        if let known = verdicts[transcript] { gone = known } else {
            gone = await judge(statements, quotes, transcript.split(whereSeparator: \.isNewline).map(String.init))
            verdicts[transcript] = gone
        }
        guard gone.count < statements.count else { return draft }
        judgedAway += gone.count
        let kept = QwenSummarizationEngine.applying(gone, to: draft.quotedEvidence)
        var out = RecapDraft(title: draft.title, summary: kept.map(\.statement).joined(separator: " "))
        out.quotedEvidence = kept
        return out
    }
    func update(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft { try await base.update(previous: previous, newTranscript: newTranscript) }
    func rewrite(previous: RecapDraft, newTranscript: String) async throws -> RecapDraft { try await base.rewrite(previous: previous, newTranscript: newTranscript) }
    func restate(_ statement: String) async throws -> String {
        if let known = restated[statement] { return known }
        let answer = try await base.restate(statement)
        restated[statement] = answer
        return answer
    }
    func complete(lines: [String], targets: [Int]) async throws -> [Int: String] { try await base.complete(lines: lines, targets: targets) }
    func evidence(for statements: [String], in lines: [String]) async throws -> [StatementEvidence]? { try await base.evidence(for: statements, in: lines) }
}
