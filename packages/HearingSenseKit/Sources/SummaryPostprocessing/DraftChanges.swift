import Foundation

/// Window 10: the changes a recap states itself ("The time was changed from 7:30 to 8:15."), and
/// the statements of the same recap that still present the old value as current ("The system
/// confirmed the reservation for six people at 7:30."). Such a statement loses the old value when
/// it is a trailing "at 7:30" that can be cut cleanly (`removed_outdated_value`); otherwise it is
/// removed (`superseded_value`).
///
/// The transcript checks (`CorrectionResolver.supersededCorrection`) cannot always tell the old
/// slot from another matter; here the recap itself says which value is old. Narrow and fail closed:
/// - a change is one statement with both values (`CorrectionResolver.statedChanges`), both said in
///   the transcript; a change between two statements, or a range ("from two to five"), is none;
/// - another statement is affected only when it has a value of the old one and none of the new one,
///   is no question, has no history word of its own ("originally", "previously", "instead",
///   "changed" …), and does not frame the value ("from 7:30", "not 7:30", "instead of 7:30");
/// - and it is about the same matter: it shares a content word with the statement of the change, or
///   the change is a time, day, date, price or place that the speech also changed (a correction
///   from the old value to the new one), with the old value not said again after it. A plain number
///   needs the shared word: numbers recur for unrelated things.
///
/// Pure and in memory: nothing here is stored or logged.
struct DraftChanges: Sendable {
    struct Change: Sendable {
        let old: NormalizedValue
        let new: NormalizedValue
        /// Content stems of the statement of the change, without the words of the change itself.
        let topic: Set<String>
        /// The speech changed it too, and did not say the old value again afterwards.
        let isSpoken: Bool
        /// The statement of the change (tidied), to find its quote (`QuotedEvidenceCheck`).
        var statement = ""
    }

    let changes: [Change]

    init() {
        changes = []
    }

    /// - Parameter statements: the recap's statements (summary sentences and key points), tidied.
    init(statements: [String], grounder: ClaimGrounder) {
        let stated = AnalyzedTranscript(lines: statements, normalizer: grounder.normalizer)
        let resolver = grounder.resolver
        let spoken = grounder.corrections
        let lines = grounder.transcript.lines
        var changes: [Change] = []
        for correction in resolver.statedChanges(in: stated) {
            guard let old = correction.oldValue, grounder.transcript.contains(old), grounder.transcript.contains(correction.newValue)
            else { continue }
            let topic = stated.lines[correction.newLine].contentStemSet.subtracting(Self.genericStems)
            let isSpoken = spoken.contains { said in
                guard let saidOld = said.oldValue, saidOld.isCompatible(with: old),
                      resolver.finalValue(of: said, in: spoken).isCompatible(with: correction.newValue)
                else { return false }
                let correctionLines = Set(spoken.flatMap { [$0.newLine] + ($0.oldLine.map { [$0] } ?? []) })
                let saidAgain = lines.indices.contains { index in
                    index > said.newLine && !correctionLines.contains(index) && lines[index].values.contains { $0.isCompatible(with: old) }
                }
                return !saidAgain
            }
            changes.append(Change(old: old, new: correction.newValue, topic: topic, isSpoken: isSpoken,
                                  statement: stated.lines[correction.newLine].text))
        }
        self.changes = changes
    }

    /// Words that name a change or a slot in general, not a matter: they tie nothing together.
    static let genericStems: Set<String> = Set([
        "time", "day", "date", "number", "new", "old", "current", "now", "change", "move", "reschedule", "postpone", "push",
        "shift", "switch", "update", "reduce", "increase", "raise", "lower", "extend", "bump", "correct", "replace", "cut",
        "instead", "original", "initial", "previous",
    ].map(Lexicon.canonicalStem))
    /// Words with which a statement frames a value as earlier, or as what changed.
    static let historyWords: Set<String> = [
        "originally", "original", "initially", "initial", "previously", "previous", "formerly", "earlier", "old", "instead",
        "changed", "moved", "rescheduled", "postponed", "replaced", "updated", "shifted", "switched", "longer",
    ]
    /// Kinds whose values are specific enough to be tied by the speech alone.
    static let typedKinds: Set<ValueKind> = [.time, .date, .ordinal, .weekday, .month, .money, .relativeDay, .place]

    /// The value of `statement` that a change of the recap made outdated; nil when there is none.
    func outdatedValue(in statement: AnalyzedText) -> NormalizedValue? {
        outdated(in: statement)?.value
    }

    /// The same, with the change that made it outdated.
    func outdated(in statement: AnalyzedText) -> (value: NormalizedValue, change: Change)? {
        guard !changes.isEmpty, !statement.isQuestion, !statement.containsWord(in: Self.historyWords) else { return nil }
        let words = statement.tokens.map { $0.kind == .word ? $0.text : "" }
        for change in changes where !statement.values.contains(where: { $0.isCompatible(with: change.new) }) {
            for value in statement.values where value.isCompatible(with: change.old) {
                let start = value.tokenRange.lowerBound
                let before = (1 ... 3).compactMap { start - $0 >= 0 ? words[start - $0] : nil }
                if before.contains(where: { Lexicon.negators.contains($0) }) || before.prefix(2).contains("from")
                    || (before.first == "of" && before.dropFirst().first == "instead")
                {
                    continue
                }
                let sharesTopic = !statement.contentStemSet.isDisjoint(with: change.topic)
                // A number read as an hour as well ("from 6 to 8") is still a plain number.
                let isTyped = !change.old.kinds.contains(.number) && !change.old.kinds.isDisjoint(with: Self.typedKinds)
                if sharesTopic || (isTyped && change.isSpoken) { return (value, change) }
            }
        }
        return nil
    }

    /// `statement` without "at 7:30" (the value with the preposition before it), when that ends a
    /// clause and the rest is a sentence of at least three words that no longer has the value; nil
    /// otherwise (then the statement goes).
    static func withoutValue(_ value: NormalizedValue, in statement: AnalyzedText, normalizer: EnglishNormalizer) -> String? {
        let text = statement.text
        guard value.tokenRange.upperBound <= statement.tokens.count else { return nil }
        let surface = statement.tokens[value.tokenRange].map { NSRegularExpression.escapedPattern(for: $0.original) }
            .joined(separator: #"[\s\-]+"#)
        guard !surface.isEmpty,
              let expression = try? NSRegularExpression(
                  pattern: #"\s+(?:at|on|for|by|until|till|around|to)\s+(?:the\s+)?"# + surface + #"(?=\s*(?:[.,;!?]|$))"#,
                  options: [.caseInsensitive])
        else { return nil }
        let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1, let range = Range(matches[0].range, in: text) else { return nil }
        var result = text
        result.removeSubrange(range)
        for broken in [",,", ", ,", ",.", ", .", ",;", ";."] where result.contains(broken) { return nil }
        guard SummaryText.words(in: result).count >= 3, !SummaryQualityEditor.isIncompleteFragment(result),
              !normalizer.values(in: result).contains(where: { $0.isCompatible(with: value) })
        else { return nil }
        return result
    }
}
