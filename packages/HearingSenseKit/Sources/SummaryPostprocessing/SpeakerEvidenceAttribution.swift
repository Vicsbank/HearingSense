import Foundation

/// A kept statement and the speakers who said the lines that support it.
///
/// `statement` is recap text (speech-derived): shown and saved only where the recap itself is,
/// never logged, printed or exported as diagnostics.
public struct AttributedStatement: Hashable, Sendable, Codable {
    /// Exactly the kept text as it appears in the output.
    public var statement: String
    public var isKeyPoint: Bool
    /// Acoustic speaker numbers (1, 2, …) of one diarization run: ascending, unique, never empty.
    public var speakers: [Int]

    public init(statement: String, isKeyPoint: Bool, speakers: [Int]) {
        self.statement = statement
        self.isKeyPoint = isKeyPoint
        self.speakers = speakers
    }
}

/// Speaker diarization joined to a checked recap: for each statement the postprocessor kept, the
/// speakers who said the transcript lines that support it. "Who said what" is taken from the
/// evidence lines of the deterministic grounding (`ClaimGrounder`, `StatementReport.evidenceLines`),
/// never from the model, which still reads the transcript without speaker labels; a statement itself
/// still never says which participant did something (`SpeakerAttributionGuard`). Pure and in memory:
/// it reads a finished `PostprocessingOutput` and changes no statement, verdict, count or correction.
/// Nothing is logged or stored here.
///
/// Fail closed (say less rather than say it wrong). A statement of the output is attributed only
/// when all of these hold:
/// - it is in the final `summaryStatements` / `keyPoints`, once in its list, and is not listed as
///   uncertain, unverified or needing a restatement;
/// - exactly one statement the checks kept has its text in that list
///   (`PostprocessingOutput.keptEvidence`), and exactly one report that keeps a statement has that
///   text in that list, with the same evidence lines and a verdict other than `uncertain`;
/// - the deterministic grounding found it `supported`. A statement it left uncertain is not, also
///   after a model verifier confirmed it: its evidence lines are those of a grounding that could not
///   decide, and the verifier's lines are not kept;
/// - it has at least one evidence line, and every one is an utterance (not the missing-speech
///   marker; in an update, not a statement of the earlier recap), lies inside `lineSpeakers` and has
///   a known speaker there (a number of at least 1);
/// - its evidence lines have at most `maximumSpeakers` distinct speakers.
///
/// `lineSpeakers` empty, or without one known speaker: nothing is attributed (also in an update).
///
/// The evidence lines are the whole local window the grounding chose (`evidenceWindowLines`), so the
/// speakers named are everyone who said a line the statement rests on, including a short reply in
/// between; with the default maximum of two, a third voice in that window leaves the statement
/// unattributed. Results are in the output's order: summary statements, then key points. A key point
/// stays a key point here; the engine's later promotion of the first key point to the summary
/// (`ConversationRecapEngine.checked`) is the caller's to carry over.
public enum SpeakerEvidenceAttribution {
    /// For a first recap (`SummaryPostprocessor.process`): evidence lines index `transcriptLines`,
    /// and `lineSpeakers[i]` is the speaker of `transcriptLines[i]` (nil: unknown).
    public static func attribute(_ output: PostprocessingOutput, lineSpeakers: [Int?], maximumSpeakers: Int = 2) -> [AttributedStatement] {
        attributed(output, earlier: nil, lineSpeakers: lineSpeakers, maximumSpeakers: maximumSpeakers)
    }

    /// For an update (`SummaryPostprocessor.merge`): evidence lines index `earlierLines + newLines`,
    /// and `lineSpeakers` is parallel to that.
    ///
    /// An earlier statement that stands in the merged recap exactly as it was saved
    /// (`PostprocessingOutput.unchangedEarlier`: not marked as superseded, replaced, restated or held
    /// as a copy) keeps its attribution from `earlier`, matched by exact text and list. Only a well
    /// formed entry counts (speakers ascending, unique, known, at most `maximumSpeakers`); entries for
    /// the same statement that disagree give none. Every other earlier statement loses its
    /// attribution. Statements the addition added (and earlier statements restated for the copy
    /// limit) are attributed from their own reports, under the rules of `attribute`.
    ///
    /// The numbers in `earlier` must be of the same numbering as `lineSpeakers`: a new diarization
    /// run may number the same voices differently, and only the caller can know.
    public static func attributeMerge(_ output: PostprocessingOutput, earlier: [AttributedStatement], lineSpeakers: [Int?],
                                      maximumSpeakers: Int = 2) -> [AttributedStatement]
    {
        attributed(output, earlier: earlier, lineSpeakers: lineSpeakers, maximumSpeakers: maximumSpeakers)
    }

    /// `earlier`: nil for a first recap, where no statement is an earlier one.
    private static func attributed(_ output: PostprocessingOutput, earlier: [AttributedStatement]?, lineSpeakers: [Int?],
                                   maximumSpeakers: Int) -> [AttributedStatement]
    {
        guard maximumSpeakers > 0, lineSpeakers.contains(where: { ($0 ?? 0) >= 1 }) else { return [] }
        // Kept, but not settled: the checks could not decide it, or it still repeats speech.
        let pending = Set(output.uncertainStatements + output.unverifiedStatements + output.copiedNeedingRestatement)
        let unchanged: Set<StatementKey> = earlier == nil ? [] : Set(output.unchangedEarlier)
        var result: [AttributedStatement] = []
        for (statements, isKeyPoint) in [(output.summaryStatements, false), (output.keyPoints, true)] {
            // The same text twice in one list: which one a record or a saved entry belongs to cannot be told.
            for statement in statements where statements.count(where: { $0 == statement }) == 1 && !pending.contains(statement) {
                let key = StatementKey(text: statement, isKeyPoint: isKeyPoint)
                let kept = output.keptEvidence.filter { $0.key == key }
                var speakers: [Int]?
                if unchanged.contains(key) {
                    // An earlier statement as it was saved: what was found when it was written.
                    if kept.isEmpty, let earlier { speakers = earlierSpeakers(of: key, in: earlier, maximum: maximumSpeakers) }
                } else if kept.count == 1, let lines = kept[0].spokenEvidence,
                          hasOneKeepingReport(key, evidence: lines, in: output.reports)
                {
                    speakers = Self.speakers(of: lines, lineSpeakers: lineSpeakers, maximum: maximumSpeakers)
                }
                if let speakers { result.append(AttributedStatement(statement: statement, isKeyPoint: isKeyPoint, speakers: speakers)) }
            }
        }
        return result
    }

    /// Exactly one report keeps a statement with `key`'s text in its list, and it is the one the
    /// bookkeeping describes: not uncertain, not confirmed only by a verifier, with `evidence` as its
    /// evidence lines.
    private static func hasOneKeepingReport(_ key: StatementKey, evidence: [Int], in reports: [StatementReport]) -> Bool {
        let keeping = reports.filter { $0.text == key.text && $0.isKeyPoint == key.isKeyPoint && !$0.verdict.removesStatement }
        guard keeping.count == 1, let report = keeping.first else { return false }
        return report.verdict != .uncertain && report.reason != ReasonCode.verifierConfirmed.rawValue && report.evidenceLines == evidence
    }

    /// The distinct speakers of `lines`, ascending; nil when one line lies outside `lineSpeakers` or
    /// has no known speaker there, or when there are more than `maximum`.
    private static func speakers(of lines: [Int], lineSpeakers: [Int?], maximum: Int) -> [Int]? {
        guard !lines.isEmpty else { return nil }
        var found: Set<Int> = []
        for line in lines {
            guard lineSpeakers.indices.contains(line), let speaker = lineSpeakers[line], isSpeaker(speaker) else { return nil }
            found.insert(speaker)
        }
        return found.count <= maximum ? found.sorted() : nil
    }

    /// The attribution `earlier` holds for `key`; nil when it holds none, holds entries that disagree,
    /// or holds one that is not well formed.
    private static func earlierSpeakers(of key: StatementKey, in earlier: [AttributedStatement], maximum: Int) -> [Int]? {
        let entries = earlier.filter { $0.statement == key.text && $0.isKeyPoint == key.isKeyPoint }
        guard let speakers = entries.first?.speakers, entries.allSatisfy({ $0.speakers == speakers }),
              !speakers.isEmpty, speakers.count <= maximum, speakers.allSatisfy({ isSpeaker($0) }),
              zip(speakers, speakers.dropFirst()).allSatisfy({ pair in pair.0 < pair.1 })
        else { return nil }
        return speakers
    }

    /// A known speaker: diarization numbers speakers from 1.
    private static func isSpeaker(_ number: Int) -> Bool {
        number >= 1
    }
}

/// A statement of a recap and the list it stands in (summary or key points). Speech-derived text:
/// in memory only, never logged.
struct StatementKey: Hashable, Sendable {
    var text: String
    var isKeyPoint: Bool
}

/// Bookkeeping of `SummaryPostprocessor` for `SpeakerEvidenceAttribution` (no check reads it): a
/// statement the checks kept, and the utterances that support it. Speech-derived text: in memory
/// only, never logged or stored.
struct KeptStatementEvidence: Hashable, Sendable {
    var key: StatementKey
    /// The caller's line indices (what `StatementReport.evidenceLines` index) of the utterances that
    /// support the statement, ascending. nil when it cannot be traced to speech with certainty: the
    /// deterministic grounding did not find it `supported` (uncertain, or a restated earlier statement
    /// marked as superseded), it has no evidence line, or one of its evidence lines is the
    /// missing-speech marker or (`merge`) a statement of the earlier recap.
    var spokenEvidence: [Int]?
}
