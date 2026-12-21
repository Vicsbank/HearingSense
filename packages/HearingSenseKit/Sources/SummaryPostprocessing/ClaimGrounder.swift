import Foundation

public enum GroundingVerdict: String, Hashable, Sendable {
    case supported
    case unsupported
    case uncertain
}

public struct GroundingResult: Hashable, Sendable {
    public var verdict: GroundingVerdict
    public var reason: ReasonCode
    /// Transcript lines that support the statement (for "supported"), or the line that
    /// contradicts it (for some "unsupported" reasons).
    public var evidenceLines: [Int]

    public init(verdict: GroundingVerdict, reason: ReasonCode, evidenceLines: [Int] = []) {
        self.verdict = verdict
        self.reason = reason
        self.evidenceLines = evidenceLines
    }
}

/// Checks a statement of a recap against the transcript, claim by claim, with local evidence.
///
/// A statement is split into clauses; each clause's claims (typed values, names, negation,
/// content words) must be found together in one utterance or a short run of adjacent ones
/// (`evidenceWindowLines`). Words spread over the whole transcript are not evidence.
///
/// - unsupported (removed) only when a claim is clearly not what was said: a value or a name
///   that was never said, a value that belongs to another matter, a value that was later
///   corrected, a "not" added or dropped, a "no" answer turned into a "yes", a hedged value made
///   exact, words put in the mouth of someone named nowhere near them;
/// - uncertain (kept, listed) when the checks cannot decide: a paraphrase with little word
///   overlap, a claim that something was not said, a hedge dropped, a name far from its evidence;
/// - supported otherwise, with the lines that support it.
public struct ClaimGrounder: Sendable {
    public let transcript: AnalyzedTranscript
    public let corrections: [Correction]
    public let configuration: PostprocessingConfiguration
    public let normalizer: EnglishNormalizer
    /// Corrections said in lines before this one are not held against statements (merge: only
    /// what the new speech changed counts for the earlier recap).
    public var correctionsFromLine: Int

    struct EvidenceWindow: Sendable {
        let range: Range<Int>
        let stems: Set<String>
        let values: [NormalizedValue]
    }

    let windows: [EvidenceWindow]
    let resolver: CorrectionResolver
    /// Sound keys of the words said (for names the recognizer may have misspelt).
    let phoneticKeys: Set<String>
    /// Values said that a summary could compute with (numbers, money, percentages, durations).
    let numericValueCount: Int

    public init(lines: [String], configuration: PostprocessingConfiguration = .standard, normalizer: EnglishNormalizer = EnglishNormalizer()) {
        self.init(transcript: AnalyzedTranscript(lines: lines, normalizer: normalizer), configuration: configuration, normalizer: normalizer)
    }

    public init(transcript: AnalyzedTranscript, configuration: PostprocessingConfiguration = .standard,
                normalizer: EnglishNormalizer = EnglishNormalizer(), correctionsFromLine: Int = 0)
    {
        self.transcript = transcript
        self.configuration = configuration
        self.normalizer = normalizer
        self.correctionsFromLine = correctionsFromLine
        let resolver = CorrectionResolver(lookback: configuration.correctionLookback)
        self.resolver = resolver
        corrections = resolver.corrections(in: transcript)
        var windows: [EvidenceWindow] = []
        let count = transcript.lines.count
        for length in 1 ... max(1, configuration.evidenceWindowLines) {
            for start in 0 ..< count where start + length <= count {
                var stems: Set<String> = []
                var values: [NormalizedValue] = []
                for index in start ..< start + length {
                    stems.formUnion(transcript.lines[index].contentStemSet)
                    values += transcript.lines[index].values
                }
                windows.append(EvidenceWindow(range: start ..< start + length, stems: stems, values: values))
            }
        }
        self.windows = windows
        var keys: Set<String> = []
        var numeric = 0
        for line in transcript.lines {
            for token in line.tokens where token.kind == .word && token.original.count >= 3 {
                let key = Lexicon.phoneticKey(token.original)
                if key.count >= 3 { keys.insert(key) }
            }
            numeric += line.values.count { value in value.kinds.isSubset(of: Self.derivableKinds) }
        }
        phoneticKeys = keys
        numericValueCount = numeric
    }

    static let derivableKinds: Set<ValueKind> = [.number, .money, .percent, .duration]
    static let derivationWords: Set<String> = [
        "calculated", "calculation", "computed", "density", "total", "totals", "totaling", "totalling", "sum", "average",
        "averages", "combined", "altogether", "overall", "resulting", "result", "results", "remaining", "leaving",
        "difference", "ratio", "net",
    ]
    static let arithmeticWords: Set<String> = ["by", "times", "x", "plus", "minus"]

    /// A value of a kind a summary can compute.
    private func isDerivable(_ value: NormalizedValue) -> Bool {
        value.kinds.isSubset(of: Self.derivableKinds)
    }

    /// The statement says it computed something ("calculated", "a total of") or puts two values
    /// together ("12 by 14").
    private func mentionsDerivation(_ statement: AnalyzedText) -> Bool {
        if statement.tokens.contains(where: { $0.kind == .word && Self.derivationWords.contains($0.text) }) { return true }
        for value in statement.values {
            let next = value.tokenRange.upperBound
            guard next < statement.tokens.count, Self.arithmeticWords.contains(statement.tokens[next].text) else { continue }
            if statement.values.contains(where: { $0.tokenRange.lowerBound == next + 1 }) { return true }
        }
        return false
    }

    // MARK: Statement

    public func ground(_ statement: String, draftNames: Set<String> = []) -> GroundingResult {
        ground(AnalyzedText(statement, normalizer: normalizer), draftNames: draftNames)
    }

    /// - Parameter draftNames: words the draft uses as names elsewhere (capitalized inside a
    ///   sentence); a sentence that starts with one of them is checked for it too.
    public func ground(_ statement: AnalyzedText, draftNames: Set<String> = []) -> GroundingResult {
        ground(statement, draftNames: draftNames, quote: nil)
    }

    /// - Parameter quote: the statement's quote, found in this transcript (`QuotedEvidenceCheck`);
    ///   nil: the statement has none, and every check is as it always was.
    func ground(_ statement: AnalyzedText, draftNames: Set<String>, quote: QuoteContext?) -> GroundingResult {
        let lines = transcript.lines
        let isMeta = statement.containsWord(in: Lexicon.metaWords) || containsPhrase(statement, ["could", "not", "hear"])
            || containsPhrase(statement, ["hard", "of", "hearing"])
        // A statement about speech that could not be transcribed is about the recording (its
        // length comes from the app's own note, not from the words): never removed.
        if isMeta, mentionsMissingSpeech(statement) {
            if transcript.hasMissingSpeechMarker, statement.values.allSatisfy({ transcript.contains($0) }) {
                return GroundingResult(verdict: .supported, reason: .missingSpeechMarker,
                                       evidenceLines: lines.indices.filter { lines[$0].isMissingSpeechMarker })
            }
            return GroundingResult(verdict: .uncertain, reason: .metaStatement)
        }
        if configuration.trustsQuote, let quote {
            return GroundingResult(verdict: .supported, reason: .locallySupported,
                                   evidenceLines: quote.lines.filter(lines.indices.contains).sorted())
        }
        var uncertain: ReasonCode?
        // Values that were never said. A number worked out from numbers that were said ("a
        // density of 4.04", "168 square feet" for twelve by fourteen) cannot be checked by words:
        // kept as uncertain. Any other unsaid value is removed.
        let unsaid = statement.values.filter { value in
            !transcript.contains(value) && !(quote.map { QuotedEvidenceCheck.saysTime(value, quote: $0, transcript: transcript) } ?? false)
        }
        if !unsaid.isEmpty {
            guard unsaid.allSatisfy(isDerivable), mentionsDerivation(statement), numericValueCount >= 2 else {
                return GroundingResult(verdict: .unsupported, reason: .inventedValue)
            }
            uncertain = .derivedValue
        }
        // Names that were never said. Known as written ("Street") or as normalized ("st"); a
        // common abbreviation is no name; a name said with nearly the same sound ("Krebs" for the
        // recognizer's "crabs") is kept as uncertain.
        let names = nameTokens(in: statement, draftNames: draftNames)
        for name in names where !isKnownName(name.name) && !isKnownName(statement.tokens[name.index].text) {
            if Lexicon.knownAbbreviations.contains(name.name) { continue }
            let key = Lexicon.phoneticKey(name.name)
            if name.name.count >= 4, key.count >= 3, phoneticKeys.contains(key) {
                if uncertain == nil { uncertain = .nameSpellingDiffers }
                continue
            }
            return GroundingResult(verdict: .unsupported, reason: .inventedName)
        }
        // A value that a later correction replaced, presented as current.
        if let correction = resolver.supersededCorrection(for: statement, corrections: corrections, transcript: transcript,
                                                          fromLine: correctionsFromLine),
           quote.map({ QuotedEvidenceCheck.isAbout(correction, quote: $0, transcript: transcript) }) ?? true
        {
            return GroundingResult(verdict: .unsupported, reason: .supersededValue, evidenceLines: [correction.newLine])
        }
        // A quoted statement that the line after its quote turned down or replaced.
        if configuration.readsReplyToQuote, let quote, let line = QuotedEvidenceCheck.contestingLine(for: statement, quote: quote, transcript: transcript) {
            return GroundingResult(verdict: .unsupported, reason: .supersededValue, evidenceLines: [line])
        }
        // Claims about the recording or about what was not said need reading.
        if isMeta || isAbsenceClaim(statement) {
            return GroundingResult(verdict: .uncertain, reason: isMeta ? .metaStatement : .absenceClaim)
        }
        guard !lines.isEmpty else { return GroundingResult(verdict: .uncertain, reason: .noTranscript) }

        var evidence: Set<Int> = []
        var claims = 0
        for clause in clauses(of: statement) {
            guard let result = groundClause(clause, of: statement, names: names, quote: quote) else { continue }
            claims += 1
            switch result.verdict {
            case .unsupported:
                return result
            case .uncertain:
                if uncertain == nil { uncertain = result.reason }
                evidence.formUnion(result.evidenceLines)
            case .supported:
                evidence.formUnion(result.evidenceLines)
            }
        }
        // A quoted statement rests on its quote's lines: they are its evidence (who said it).
        if let quote { evidence = Set(quote.lines.filter(lines.indices.contains)) }
        if claims == 0 { return GroundingResult(verdict: .uncertain, reason: .weakLocalSupport) }
        if let uncertain { return GroundingResult(verdict: .uncertain, reason: uncertain, evidenceLines: evidence.sorted()) }
        return GroundingResult(verdict: .supported, reason: .locallySupported, evidenceLines: evidence.sorted())
    }

    // MARK: Clause

    /// nil: the clause makes no claim of its own (no content word, no value).
    private func groundClause(_ clause: Range<Int>, of statement: AnalyzedText, names: [(name: String, index: Int)],
                              quote: QuoteContext? = nil) -> GroundingResult? {
        let lines = transcript.lines
        let content = statement.contentStems(in: clause)
        let values = statement.values.filter { clause.contains($0.tokenRange.lowerBound) }
        guard !content.isEmpty || !values.isEmpty else { return nil }

        // The best local evidence: most content words and values together; the shortest and
        // earliest window on a tie.
        var bestWindow = windows[0]
        var bestScore = -1.0
        for window in windows {
            let covered = content.count(where: window.stems.contains)
            let matched = values.count { value in window.values.contains { $0.isCompatible(with: value) } }
            let score = Double(covered + matched) / Double(content.count + values.count)
            if score > bestScore + 1e-9 {
                bestScore = score
                bestWindow = window
            }
        }
        let coverage = content.isEmpty ? 1.0 : Double(content.count(where: bestWindow.stems.contains)) / Double(content.count)
        let evidence = Array(bestWindow.range)
        var uncertain: ReasonCode?

        let clauseWords = statement.tokens[clause].filter { $0.kind == .word }.map(\.text)
        let hasExplicitNegation = clauseWords.contains { Lexicon.negators.contains($0) }
        let impliesNegative = clauseWords.contains { Lexicon.isNegativeImplying($0) }
        let hasNegation = hasExplicitNegation || impliesNegative
        let hasHedge = clauseWords.contains { Lexicon.hedgeWords.contains($0) }
        let reportsQuestion = clauseWords.contains { Lexicon.questionReportingWords.contains($0) }

        // A value whose own words point to another utterance, which holds a different value of
        // the same type: the value belongs to another matter ("the soccer game is on Tuesday"
        // when Tuesday was the dentist). Not for a value in a list ("on the 5th, 6th and 7th
        // respectively"): its own words are shared with the others.
        for value in values {
            let inList = values.contains { other in
                other != value && other.sharesKind(with: value) && abs(other.tokenRange.lowerBound - value.tokenRange.lowerBound) <= 3
            }
            if inList { continue }
            let context = segmentStems(around: value, in: clause, of: statement)
            guard context.count >= 2 else { continue }
            var bestLine = -1
            var bestCoverage = 0.0
            for (index, line) in lines.enumerated() where !line.isMissingSpeechMarker {
                let lineCoverage = Double(context.count(where: line.contentStemSet.contains)) / Double(context.count)
                if lineCoverage > bestCoverage + 1e-9 {
                    bestCoverage = lineCoverage
                    bestLine = index
                }
            }
            // The value's own utterance, with the one before it when it leans on it ("it's at
            // nine") and the one after it when that one comments on it ("that's the beta").
            var own = 0.0
            for index in transcript.lineIndices(with: value) {
                var stems = lines[index].contentStemSet
                if index > 0, isReferential(lines[index], previous: lines[index - 1]) { stems.formUnion(lines[index - 1].contentStemSet) }
                if index + 1 < lines.count, isReferential(lines[index + 1], previous: lines[index]) {
                    stems.formUnion(lines[index + 1].contentStemSet)
                }
                own = max(own, Double(context.count(where: stems.contains)) / Double(context.count))
            }
            guard bestLine >= 0, bestCoverage >= 0.67, own < 0.5, own <= bestCoverage - 0.34 else { continue }
            let conflicting = lines[bestLine].values.contains { $0.sharesKind(with: value) && !$0.isCompatible(with: value) }
            // The value is what that utterance's value was later changed to: the same slot.
            let correctedToIt = corrections.contains { correction in
                guard resolver.finalValue(of: correction, in: corrections).isCompatible(with: value) else { return false }
                if correction.oldLine == bestLine { return true }
                // Window 10 (2026-12-16): a later utterance that rejects the value that utterance
                // said ("the bus leaves at nine thirty, not nine fifteen") changed it too, although
                // the correction names its own line as the old one. Only for the same matter: every
                // content word of the correction (its topic) was said in that utterance, and every
                // value of the kind that utterance said is the rejected one. A correction with a word
                // of its own ("the museum shop opens at nine thirty, not nine fifteen") is about
                // something else and changes nothing.
                guard let old = correction.oldValue, correction.newLine > bestLine,
                      correction.newLine - bestLine <= configuration.correctionLookback,
                      !correction.topic.isEmpty, correction.topic.isSubset(of: lines[bestLine].contentStemSet)
                else { return false }
                let said = lines[bestLine].values.filter { $0.sharesKind(with: value) && !$0.isCompatible(with: value) }
                return !said.isEmpty && said.allSatisfy { $0.isCompatible(with: old) }
            }
            if correctedToIt { continue }
            // The quote's own line says the value (a clock time said or written in another form).
            if let quote, QuotedEvidenceCheck.saysTime(value, quote: quote, transcript: transcript) { continue }
            if conflicting {
                return GroundingResult(verdict: .unsupported, reason: .valueMismatch, evidenceLines: [bestLine])
            }
            if uncertain == nil { uncertain = .valueNotLocal }
        }

        // Negation.
        if !hasNegation {
            for stem in content {
                let occurrences = lines.indices.filter { lines[$0].contentStemSet.contains(stem) }
                guard !occurrences.isEmpty else { continue }
                // Every time it was said, it was denied ("no cafeteria"), and the utterance that
                // denied it is about what the clause is about; the clause asserts it. A "not" in a
                // condition denies nothing ("if Oscar does not reply by Friday, he moves").
                let alwaysNegated = occurrences.allSatisfy {
                    lines[$0].negatedStems.contains(stem) && !lines[$0].affirmedStems.contains(stem)
                        && !lines[$0].conditionallyNegatedStems.contains(stem)
                }
                guard alwaysNegated else { continue }
                let others = content.filter { $0 != stem }
                let aligned = occurrences.contains { line in
                    guard bestWindow.range.contains(line) else { return false }
                    guard !others.isEmpty else { return true }
                    var stems = lines[line].contentStemSet
                    if line > 0, isReferential(lines[line], previous: lines[line - 1]) { stems.formUnion(lines[line - 1].contentStemSet) }
                    return Double(others.count(where: stems.contains)) / Double(others.count) > 0.5
                }
                // The quote denies nothing, or the statement still carries its denial.
                if aligned, let quote, QuotedEvidenceCheck.keepsPolarity(statement, quote: quote) { continue }
                if aligned { return GroundingResult(verdict: .unsupported, reason: .negationFlip, evidenceLines: occurrences) }
            }
        }
        // It was only ever asked about, and the answer was no ("can we email it" — "no"), yet the
        // clause asserts it. Not when the clause itself reports the "no" (it denies something of
        // that question), and not for a "no" about what the listener heard or knows.
        if !reportsQuestion, !impliesNegative {
            for stem in content where !statement.negatedStems.contains(stem) {
                let occurrences = lines.indices.filter { lines[$0].contentStemSet.contains(stem) }
                guard !occurrences.isEmpty, occurrences.allSatisfy({ isDeniedQuestion($0) }) else { continue }
                let reportsDenial = occurrences.contains { !lines[$0].contentStemSet.isDisjoint(with: statement.negatedStems) }
                if reportsDenial { continue }
                // Window 10: a question outside the clause's evidence says nothing about it (a
                // "requiring" far from "do we still need twelve sources?"); and a clause that reports
                // what the answer gave instead ("no, ten sources are enough now") agrees with the "no".
                guard occurrences.contains(where: bestWindow.range.contains) else { continue }
                if occurrences.contains(where: { reportsAnswer(to: $0, content: content, values: values) }) { continue }
                return GroundingResult(verdict: .unsupported, reason: .deniedQuestion, evidenceLines: occurrences)
            }
        }
        if hasExplicitNegation {
            // The clause denies something the evidence requires or allows only ("paper copies only").
            // Window 10: not what a question asked and the answer denied ("Will there be a written
            // test?" — "Not in this round."): the clause reports that "no".
            for stem in content where statement.negatedStems.contains(stem) && !wasAskedAndDenied(stem) {
                let nearby = max(0, bestWindow.range.lowerBound - 1) ..< min(lines.count, bestWindow.range.upperBound + 1)
                // Window 10 (2026-12-16): when an utterance of the evidence itself denies the word,
                // plainly and with every other content word of the clause ("do not take it together
                // with grapefruit juice"), only a requirement of that same matter (an utterance with
                // those words too) contradicts the clause; "How long do I need to take it?" next to
                // it is about taking it at all.
                let others = content.filter { $0 != stem }
                let saidSo = !others.isEmpty && bestWindow.range.contains(where: { line in
                    lines[line].negatedStems.contains(stem) && !lines[line].affirmedStems.contains(stem)
                        && !lines[line].conditionallyNegatedStems.contains(stem) && others.allSatisfy(lines[line].contentStemSet.contains)
                })
                let required = nearby.contains(where: { line in
                    lines[line].markedStems.contains(stem) && !lines[line].negatedStems.contains(stem)
                        && (!saidSo || others.allSatisfy(lines[line].contentStemSet.contains))
                })
                // The quote itself denies the word: the statement reports that denial.
                if required, let quote, quote.text.negatedStems.contains(stem) { continue }
                if required {
                    return GroundingResult(verdict: .unsupported, reason: .negationFlip, evidenceLines: Array(nearby))
                }
            }
        }
        // Window 10: a "not" added to, or dropped from, what one plain utterance says
        // (`hasPolarityConflict`; after the checks above, which keep their verdicts). Never removed:
        // kept and listed, when nothing else has decided.
        if uncertain == nil,
           hasPolarityConflict(clause, of: statement, clauseWords: clauseWords, content: content, values: values, window: bestWindow)
        {
            uncertain = .weakLocalSupport
        }

        // Compatibility deliberately accepts a spoken clock time without AM/PM. Claim support
        // is narrower: adding the half of the day needs a matching qualified time in the local
        // evidence, otherwise keep the hour/minute fact explicitly unverified. (The postprocessor
        // first deletes a half of the day it can tie to an unqualified spoken time,
        // `UnsaidMeridiemRepair`; what reaches this check is what it could not.)
        for value in values {
            for reading in value.readings {
                guard case let .time(hour, minute, meridiem?) = reading else { continue }
                let established = bestWindow.values.contains { source in
                    source.readings.contains { evidenceReading in
                        guard case let .time(sourceHour, sourceMinute, sourceMeridiem?) = evidenceReading else { return false }
                        return hour == sourceHour && minute == sourceMinute && meridiem == sourceMeridiem
                    }
                }
                if !established, uncertain == nil { uncertain = .timeQualifierAdded }
            }
        }

        // Hedges: a value said only with "around" / "maybe" must not become exact.
        for value in values {
            let occurrences = lines.flatMap { line in line.values.filter { $0.isCompatible(with: value) } }
            guard !occurrences.isEmpty, occurrences.allSatisfy(\.isHedged), !value.isHedged, !hasHedge else { continue }
            if value.isCertain || clauseWords.contains(where: { Lexicon.strongCertaintyWords.contains($0) }) {
                return GroundingResult(verdict: .unsupported, reason: .certaintyAdded, evidenceLines: evidence)
            }
            if uncertain == nil { uncertain = .hedgeDropped }
        }
        // An utterance that only said "maybe" / "could" / "I think" / "I'm not sure", reported as settled.
        if !hasHedge, let line = bestEvidenceLine(for: content, in: bestWindow),
           lines[line].containsWord(in: Lexicon.modalHedgeWords) || lines[line].hasEpistemicHedge
        {
            if clauseWords.contains(where: { Lexicon.strongCertaintyWords.contains($0) && $0 != "sharp" }) {
                return GroundingResult(verdict: .unsupported, reason: .certaintyAdded, evidenceLines: [line])
            }
            if clauseWords.contains(where: { Lexicon.settledWords.contains($0) }), uncertain == nil { uncertain = .certaintyUnclear }
        }

        // Names: words attributed to someone should have that name where the words were said. The
        // app has no speaker labels and people are often named elsewhere in the conversation
        // ("see you at one thirty, Mr. Mehta"), so a name said, but not there, is uncertain, not
        // removed (a name never said was removed above).
        for name in names where clause.contains(name.index) {
            let nameLines = lines.indices.filter { lines[$0].vocabulary.contains(name.name) }
            if nameLines.contains(where: bestWindow.range.contains) { continue }
            let distance = nameLines.map { line in
                line < bestWindow.range.lowerBound ? bestWindow.range.lowerBound - line : line - (bestWindow.range.upperBound - 1)
            }.min() ?? Int.max
            if isAttribution(at: name.index, in: statement) {
                if uncertain == nil { uncertain = .attributionUnclear }
            } else if distance > 3, uncertain == nil {
                uncertain = .nameNotLocal
            }
        }

        if !content.isEmpty, coverage < configuration.minimumLocalSupport, uncertain == nil { uncertain = .weakLocalSupport }

        // Supported only by a question that nobody answered with a yes. Window 10 (2026-12-16): not
        // by an utterance that states it before an open question about something else
        // (`statesBeforeOpenQuestion`).
        if uncertain == nil, !reportsQuestion, !content.isEmpty {
            let supporting = bestWindow.range.filter { !lines[$0].contentStemSet.isDisjoint(with: content) }
            if !supporting.isEmpty, supporting.allSatisfy({
                lines[$0].isYesNoQuestion && !isAnsweredYes($0) && !statesBeforeOpenQuestion(lines[$0], content: content, values: values)
            }) {
                uncertain = .questionOnly
            }
        }

        if let uncertain { return GroundingResult(verdict: .uncertain, reason: uncertain, evidenceLines: evidence) }
        return GroundingResult(verdict: .supported, reason: .locallySupported, evidenceLines: evidence)
    }

    // MARK: Polarity against one utterance (Window 10)

    /// Window 10: a "not" added to, or dropped from, what one plain utterance says. The utterance
    /// with most of the clause's content words (`bestEvidenceLine`) holds every value and every other
    /// content word of the clause (at least two) and says the remaining word the other way:
    /// - rule A, a "not" added: the clause denies the word with one plain "not"/"never" ("the kiln
    ///   room is not locked on weekends"); the utterance has no negation and affirms it;
    /// - rule B, a "not" dropped: the clause has no negation and affirms the word; the utterance
    ///   denies it with one plain "not"/"never". (When every mention denies it, the dropped-"not"
    ///   check of `groundClause`, which runs first, has removed the statement already.)
    ///
    /// true only flags the clause (kept, listed as uncertain); it never removes. Words this check
    /// does not read can make the clause faithful ("everyone other than the seniors takes the bus"
    /// for "the seniors do not take the bus", a reply "incorrect" right after, a later change in
    /// other words), and a faithful sentence lost is worse than a doubtful one kept (the student's
    /// priority).
    ///
    /// false (the other checks decide) unless every guard holds: neither is a question, and the
    /// utterance answers nothing and follows no question; neither has a hedge, a condition, a
    /// contrast, an exception, a change of state, an intent or a negative word
    /// (`isPlainForPolarity`: "except", "no longer", "not only", "until", "stopped", "wanted"); both
    /// have the same modal force ("will", "can", "must"); and no later utterance about the same
    /// matter says it the clause's way (the clause follows the last word).
    private func hasPolarityConflict(_ clause: Range<Int>, of statement: AnalyzedText, clauseWords: [String],
                                     content: [String], values: [NormalizedValue], window: EvidenceWindow) -> Bool
    {
        let lines = transcript.lines
        guard content.count >= 3, !statement.isQuestion, let line = bestEvidenceLine(for: content, in: window) else { return false }
        let evidence = lines[line]
        let evidenceWords = evidence.tokens.filter(\.isWord).map(\.text)
        guard Self.isPlainForPolarity(clauseWords), Self.isPlainForPolarity(evidenceWords), !evidence.isQuestion,
              !evidence.startsWithDenial, !evidence.startsWithAffirmation, !evidence.hasEpistemicHedge,
              Self.modality(of: clauseWords) == Self.modality(of: evidenceWords),
              values.allSatisfy({ value in evidence.values.contains { $0.isCompatible(with: value) } })
        else { return false }
        // No answer: the utterance before it is no question.
        if let previous = lines[..<line].lastIndex(where: { !$0.isMissingSpeechMarker }), lines[previous].isQuestion { return false }

        let clauseNegators = clause.filter { statement.tokens[$0].isWord && Lexicon.negators.contains(statement.tokens[$0].text) }
        let evidenceNegators = evidence.tokens.indices.filter { evidence.tokens[$0].isWord && Lexicon.negators.contains(evidence.tokens[$0].text) }
        let added = !clauseNegators.isEmpty
        let found: String?
        if added {
            found = clauseNegators.count == 1 && evidenceNegators.isEmpty
                ? Self.plainlyNegatedStem(at: clauseNegators[0], in: statement, within: clause) : nil
        } else {
            found = evidenceNegators.count == 1
                ? Self.plainlyNegatedStem(at: evidenceNegators[0], in: evidence, within: evidence.tokens.indices) : nil
        }
        guard let stem = found else { return false }
        if added {
            guard !statement.affirmedStems.contains(stem), evidence.affirmedStems.contains(stem), !evidence.negatedStems.contains(stem)
            else { return false }
        } else {
            guard content.contains(stem), !statement.negatedStems.contains(stem), evidence.negatedStems.contains(stem),
                  !evidence.affirmedStems.contains(stem), !evidence.conditionallyNegatedStems.contains(stem)
            else { return false }
        }
        let others = content.filter { $0 != stem }
        guard others.count >= 2, others.allSatisfy(evidence.contentStemSet.contains), !wasAskedAndDenied(stem) else { return false }

        // A later utterance about the same matter (most of the other words, or a reply right after
        // that points back with "it" / "that") says it the clause's way: the clause follows it.
        for index in lines.indices where index > line {
            let later = lines[index]
            let saysItSo = added
                ? later.negatedStems.contains(stem) && !later.conditionallyNegatedStems.contains(stem)
                : later.affirmedStems.contains(stem) && !later.isQuestion
            guard saysItSo else { continue }
            let pointsBack = index <= line + 2 && later.containsWord(in: Self.referringWords)
            if pointsBack || others.count(where: later.contentStemSet.contains) * 2 > others.count { return false }
        }
        return true
    }

    /// Window 10: the word a plain "not" or "never" at `negator` denies: "not" right after a form of
    /// "be", "do" or "have" or a modal ("is not locked", "won't open"), "never" after any word, with
    /// only "be", "been", "get" or an article between it and the word. nil for any other shape ("not
    /// only", "not until", "not all", ", not email", "agreed not to").
    static func plainlyNegatedStem(at negator: Int, in text: AnalyzedText, within range: Range<Int>) -> String? {
        let tokens = text.tokens
        let word = tokens[negator].text
        guard word == "not" || word == "never", negator > range.lowerBound, tokens[negator - 1].isWord else { return nil }
        if word == "not", !negationAuxiliaries.contains(tokens[negator - 1].text) { return nil }
        var position = negator + 1
        while position < range.upperBound, tokens[position].isWord {
            let stem = text.contentStemAt[position]
            if !stem.isEmpty { return stem }
            guard negationGapWords.contains(tokens[position].text) else { return nil }
            position += 1
        }
        return nil
    }

    /// Window 10: a clause or an utterance that is more than a plain statement of fact, so that one
    /// "not" more or less does not simply reverse it: a hedge, a condition or a time clause, a
    /// contrast or an exception, a change of state, an intent, a part or a frequency, a repair, a
    /// reported question, a negative word ("unsuitable", "closed", "free").
    static func isPlainForPolarity(_ words: [String]) -> Bool {
        for (index, word) in words.enumerated() {
            if polarityBlockers.contains(word) || Lexicon.hedgeWords.contains(word) || Lexicon.modalHedgeWords.contains(word)
                || Lexicon.changeFramingWords.contains(word) || Lexicon.questionReportingWords.contains(word)
                || Lexicon.isNegativeImplying(word)
            {
                return false
            }
            if index + 1 < words.count, polarityPhrases.contains([word, words[index + 1]]) { return false }
        }
        return true
    }

    /// Window 10: the modal force of a text's words, which a clause and its evidence must share
    /// before a "not" between them counts as a reversal ("the kiln room will stay locked" says
    /// nothing of whether it is locked now).
    static func modality(of words: [String]) -> Set<String> {
        var forces: Set<String> = []
        for (index, word) in words.enumerated() {
            let next = index + 1 < words.count ? words[index + 1] : ""
            if ["will", "shall", "gonna"].contains(word) || word.hasSuffix("'ll") || (word == "going" && next == "to") {
                forces.insert("will")
            } else if ["can", "able"].contains(word) {
                forces.insert("can")
            } else if ["must", "need", "needs", "needed", "require", "requires", "required", "gotta"].contains(word)
                || (["have", "has", "had"].contains(word) && next == "to")
            {
                forces.insert("must")
            } else if word == "would" || word.hasSuffix("'d") {
                forces.insert("would")
            }
        }
        return forces
    }

    /// Window 10: see `isPlainForPolarity`. Hedges, change framing, reported questions and negative
    /// words come from `Lexicon`.
    static let polarityBlockers: Set<String> = [
        // a condition or a time clause
        "if", "unless", "whether", "when", "whenever", "once", "until", "till", "til", "before", "after", "while", "since",
        // a contrast, an exception, two sides
        "but", "though", "although", "however", "except", "otherwise", "instead", "rather", "unlike", "besides", "whereas",
        "yet", "or", "either",
        // a change of state
        "anymore", "longer", "stop", "stops", "stopped", "stopping", "quit", "quits", "start", "starts", "started", "starting",
        "soon", "later",
        // an intent, an attempt, a memory, a belief, a rumour, a request
        "want", "wants", "wanted", "wish", "wished", "hope", "hopes", "hoped", "hoping", "plan", "plans", "planned", "planning",
        "try", "tries", "tried", "trying", "supposed", "meant", "intend", "intends", "intended", "forgot", "forget", "forgets",
        "remember", "remembered", "pretend", "pretended", "deny", "denied", "doubt", "thinks", "believe", "believes", "suspect",
        "suspects", "seem", "seems", "seemed", "appear", "appears", "appeared", "feel", "feels", "apparently", "rumor", "rumour",
        "please", "let's",
        // a part or a frequency
        "sometimes", "usually", "often", "occasionally", "mostly", "normally", "generally", "typically", "partly", "half",
        "some", "most", "few", "several", "almost", "nearly",
        // a repair
        "actually", "wait", "sorry", "wrong", "mistake", "correction", "scratch",
    ]

    /// Window 10: two-word shapes that are no plain "not" ("not only on weekends") or a change ("no
    /// longer", "used to").
    static let polarityPhrases: Set<[String]> = [
        ["no", "longer"], ["not", "only"], ["not", "just"], ["not", "merely"], ["not", "until"], ["not", "yet"], ["not", "even"],
        ["any", "more"], ["used", "to"], ["i", "mean"],
    ]

    /// Window 10: words right before a "not" that make it deny what follows ("is not", "won't").
    static let negationAuxiliaries: Set<String> = [
        "is", "are", "am", "do", "does", "did", "has", "have", "can", "will", "would", "must",
        "it's", "that's", "there's", "he's", "she's", "they're", "we're", "you're", "i'm",
    ]

    /// Window 10: words that may stand between a plain "not"/"never" and the word it denies.
    static let negationGapWords: Set<String> = ["be", "been", "being", "get", "gets", "got", "getting", "a", "an", "the"]

    /// Window 10: words of a reply that point back at what was just said.
    static let referringWords: Set<String> = ["it", "it's", "that", "that's", "they", "they're", "this", "there", "there's"]

    // MARK: Helpers

    /// Clauses: split at sentence ends, semicolons, colons, brackets and dashes, at a comma
    /// before a conjunction or relative word, and before "but". A part with fewer than two
    /// content words and no value joins the clause before it.
    func clauses(of statement: AnalyzedText) -> [Range<Int>] {
        let tokens = statement.tokens
        guard !tokens.isEmpty else { return [] }
        var starts: [Int] = [0]
        for (index, token) in tokens.enumerated() {
            if token.kind == .punctuation {
                if isAbbreviationPeriod(at: index, in: tokens) { continue }
                if ".!?;:()".contains(token.text) {
                    starts.append(index + 1)
                } else if token.text == ",", index + 1 < tokens.count, Self.clauseOpeners.contains(tokens[index + 1].text) {
                    starts.append(index + 1)
                }
            } else if token.kind == .word, token.text == "but", index > 0 {
                starts.append(index)
            }
        }
        var ranges: [Range<Int>] = []
        let ordered = Array(Set(starts)).sorted()
        for (position, start) in ordered.enumerated() {
            let end = position + 1 < ordered.count ? ordered[position + 1] : tokens.count
            if start < end { ranges.append(start ..< end) }
        }
        var merged: [Range<Int>] = []
        for range in ranges {
            let stems = statement.contentStems(in: range)
            let hasValue = statement.values.contains { range.contains($0.tokenRange.lowerBound) }
            if stems.count < 2, !hasValue, let last = merged.last {
                merged[merged.count - 1] = last.lowerBound ..< range.upperBound
            } else {
                merged.append(range)
            }
        }
        // A first part too small to stand alone joins the next one.
        if merged.count >= 2 {
            let first = merged[0]
            if statement.contentStems(in: first).count < 2, !statement.values.contains(where: { first.contains($0.tokenRange.lowerBound) }) {
                merged[1] = first.lowerBound ..< merged[1].upperBound
                merged.removeFirst()
            }
        }
        return merged
    }

    static let clauseOpeners: Set<String> = [
        "and", "but", "while", "with", "which", "though", "although", "so", "whereas", "as", "because", "since", "plus",
        "then", "where", "including", "who", "whose", "meaning", "after", "before", "until", "if", "or", "giving",
        "leaving", "making", "bringing", "when", "noting", "adding",
    ]
    static let segmentBreakers: Set<String> = ["and", "with", "while", "but", "or", "plus", "so", "because", "as", "since", "though", "although", "when", "where", "which", "who"]

    /// The content words of the part of the clause the value stands in (between commas and
    /// conjunctions): what the value is said about.
    func segmentStems(around value: NormalizedValue, in clause: Range<Int>, of statement: AnalyzedText) -> [String] {
        let tokens = statement.tokens
        let position = value.tokenRange.lowerBound
        var start = position
        while start > clause.lowerBound {
            let previous = tokens[start - 1]
            let isBoundary = (previous.kind == .punctuation && !isAbbreviationPeriod(at: start - 1, in: tokens))
                || (previous.kind == .word && Self.segmentBreakers.contains(previous.text))
            if isBoundary { break }
            start -= 1
        }
        var end = value.tokenRange.upperBound
        while end < clause.upperBound {
            let next = tokens[end]
            let isBoundary = (next.kind == .punctuation && !isAbbreviationPeriod(at: end, in: tokens))
                || (next.kind == .word && Self.segmentBreakers.contains(next.text))
            if isBoundary { break }
            end += 1
        }
        return statement.contentStems(in: start ..< end)
    }

    /// The period of "Ms." or of an initial, which ends no clause.
    private func isAbbreviationPeriod(at index: Int, in tokens: [NormalizedToken]) -> Bool {
        guard tokens[index].kind == .punctuation, tokens[index].text == ".", index > 0, index + 1 < tokens.count else { return false }
        let previous = tokens[index - 1]
        return previous.kind == .word && (Lexicon.titles.contains(previous.text) || previous.text.count == 1)
    }

    /// An utterance that leans on the one before it: a pronoun, a short reply, or an answer.
    private func isReferential(_ line: AnalyzedText, previous: AnalyzedText) -> Bool {
        let pronouns: Set<String> = ["it", "that", "this", "he", "she", "they", "them", "him", "her", "there", "then", "those", "these", "it's", "that's", "he's", "she's", "they're"]
        let words = line.tokens.filter { $0.kind == .word }
        return previous.isQuestion || words.count < 6 || words.contains { pronouns.contains($0.text) }
    }

    private func isDeniedQuestion(_ index: Int) -> Bool {
        let lines = transcript.lines
        guard lines[index].isYesNoQuestion, index + 1 < lines.count else { return false }
        // "Did you hear about the elevator?" — "no": the listener did not hear; nothing is denied.
        if lines[index].containsWord(in: Lexicon.perceptionVerbs) { return false }
        return lines[index + 1].startsWithDenial
    }

    /// Window 10: the clause reports the answer to the denied question at `question`: it has a value
    /// the answer gives (not one the answer rejects: "five instead of four thirty"), or the answer
    /// holds at least half of the clause's content words that the question does not. The answer is
    /// the next utterance, and the one after it when the first is short ("No." — "Ten are enough.").
    private func reportsAnswer(to question: Int, content: [String], values: [NormalizedValue]) -> Bool {
        let lines = transcript.lines
        guard question + 1 < lines.count else { return false }
        var answer = [question + 1]
        if question + 2 < lines.count, lines[question + 1].tokens.count(where: { $0.kind == .word }) < 6, !lines[question + 2].isQuestion {
            answer.append(question + 2)
        }
        let rejected = corrections.compactMap { correction -> (line: Int, range: Range<Int>)? in
            guard let line = correction.oldLine, answer.contains(line), let old = correction.oldValue else { return nil }
            return (line, old.tokenRange)
        }
        for line in answer {
            for given in lines[line].values where !rejected.contains(where: { $0.line == line && $0.range == given.tokenRange }) {
                if values.contains(where: { $0.isCompatible(with: given) }) { return true }
            }
        }
        let own = content.filter { !lines[question].contentStemSet.contains($0) }
        guard !own.isEmpty else { return false }
        let covered = own.count { stem in answer.contains { lines[$0].contentStemSet.contains(stem) } }
        return covered * 2 >= own.count
    }

    /// Window 10: some yes/no question with `stem` was answered with a "no" ("no", "nope", "nah",
    /// "not …", "never").
    private func wasAskedAndDenied(_ stem: String) -> Bool {
        let lines = transcript.lines
        let denials: Set<String> = Lexicon.denialAnswers.union(["not", "never"])
        return lines.indices.contains { index in
            guard index + 1 < lines.count, lines[index].isYesNoQuestion, lines[index].contentStemSet.contains(stem) else { return false }
            let first = lines[index + 1].tokens.first { $0.kind == .word && !Lexicon.leadingFillers.contains($0.text) }
            return first.map { denials.contains($0.text) } ?? false
        }
    }

    private func isAnsweredYes(_ index: Int) -> Bool {
        let lines = transcript.lines
        guard index + 1 < lines.count else { return false }
        return lines[index + 1].startsWithAffirmation
    }

    /// Window 10 (2026-12-16): `line` states the clause in a sentence of its own and then asks an
    /// open question about something else ("Okay, the hall on Monday at nine. Who is bringing the
    /// chairs?"). A sentence that is no question holds a content word or a value of the clause, and
    /// every question sentence opens with an open question word ("who", "when" …, not "what about")
    /// and holds none of them. A yes/no question ("… Monday at nine. Is that okay?") or a question
    /// about the clause itself still leaves the clause open.
    private func statesBeforeOpenQuestion(_ line: AnalyzedText, content: [String], values: [NormalizedValue]) -> Bool {
        let tokens = line.tokens
        var sentences: [Range<Int>] = []
        var start = 0
        for (index, token) in tokens.enumerated() where token.kind == .punctuation && ".!?".contains(token.text) {
            if isAbbreviationPeriod(at: index, in: tokens) { continue }
            if start < index { sentences.append(start ..< index + 1) }
            start = index + 1
        }
        if start < tokens.count { sentences.append(start ..< tokens.count) }
        guard sentences.count >= 2 else { return false }
        let stems = Set(content)
        let openers: Set<String> = ["what", "when", "where", "who", "whom", "whose", "why", "how", "which"]
        var states = false
        for sentence in sentences {
            let words = sentence.filter { tokens[$0].kind == .word }.map { tokens[$0].text }
            let asks = tokens[sentence.upperBound - 1].kind == .punctuation && tokens[sentence.upperBound - 1].text == "?"
            guard let first = words.firstIndex(where: { !Lexicon.leadingFillers.contains($0) }) else {
                // No word ("204?"): a question about a value cannot be told apart.
                if asks { return false }
                continue
            }
            let opener = words[first]
            let proposes = (opener == "what" || opener == "how") && first + 1 < words.count && words[first + 1] == "about"
            let holds = !Set(line.contentStems(in: sentence)).isDisjoint(with: stems)
                || line.values.contains { said in
                    sentence.contains(said.tokenRange.lowerBound) && values.contains { $0.isCompatible(with: said) }
                }
            if asks || Lexicon.questionOpeners.contains(opener) || openers.contains(opener) || proposes {
                // A question: open, and about something else.
                guard openers.contains(opener), !proposes, !holds else { return false }
            } else if holds {
                states = true
            }
        }
        return states
    }

    private func bestEvidenceLine(for content: [String], in window: EvidenceWindow) -> Int? {
        guard !content.isEmpty else { return nil }
        var best: Int?
        var bestCount = 0
        for index in window.range {
            let count = content.count(where: transcript.lines[index].contentStemSet.contains)
            if count > bestCount {
                bestCount = count
                best = index
            }
        }
        return best
    }

    /// Capitalized words used as names: not the first word of a sentence (unless the draft uses
    /// it as a name elsewhere), not a stop word, title, month, weekday, number or "AM"/"PM".
    func nameTokens(in statement: AnalyzedText, draftNames: Set<String>) -> [(name: String, index: Int)] {
        var valueToken = Set<Int>()
        for value in statement.values { valueToken.formUnion(value.tokenRange) }
        var names: [(name: String, index: Int)] = []
        for (index, token) in statement.tokens.enumerated() where token.kind == .word && token.isCapitalized && token.original.count > 1 {
            let lowered = token.original.lowercased()
            let plain = lowered.hasSuffix("'s") ? String(lowered.dropLast(2)) : lowered
            if valueToken.contains(index) || Lexicon.stopWords.contains(lowered) || Lexicon.stopWords.contains(plain) { continue }
            if Lexicon.titles.contains(plain) || plain == "am" || plain == "pm" || plain == "i" || lowered.hasPrefix("i'") { continue }
            if EnglishNormalizer.weekdays[plain] != nil || EnglishNormalizer.months[plain] != nil { continue }
            if token.startsSentence, !draftNames.contains(plain) { continue }
            names.append((plain, index))
        }
        return names
    }

    /// Words of a draft that it uses as names (capitalized inside a sentence), lower-cased.
    public static func draftNames(in statements: [AnalyzedText]) -> Set<String> {
        var names: Set<String> = []
        for statement in statements {
            for token in statement.tokens where token.kind == .word && token.isCapitalized && !token.startsSentence && token.original.count > 1 {
                let lowered = token.original.lowercased()
                names.insert(lowered.hasSuffix("'s") ? String(lowered.dropLast(2)) : lowered)
            }
        }
        return names
    }

    private func isKnownName(_ name: String) -> Bool {
        transcript.vocabulary.contains(name) || transcript.vocabulary.contains(Lexicon.stem(name))
    }

    private func isAttribution(at index: Int, in statement: AnalyzedText) -> Bool {
        var position = index + 1
        let skippable: Set<String> = ["also", "then", "later", "first", "had", "has", "have", "already", "again", "just"]
        while position < statement.tokens.count, statement.tokens[position].kind == .word, skippable.contains(statement.tokens[position].text) {
            position += 1
        }
        guard position < statement.tokens.count, statement.tokens[position].kind == .word else { return false }
        return Lexicon.speechVerbs.contains(statement.tokens[position].text)
    }

    private func isAbsenceClaim(_ statement: AnalyzedText) -> Bool {
        if statement.containsWord(in: Lexicon.absenceWords) { return true }
        let words = statement.tokens.filter { $0.kind == .word }.map(\.text)
        for (index, word) in words.enumerated() where Lexicon.negators.contains(word) {
            let reach = words[(index + 1) ..< min(words.count, index + 5)]
            if reach.contains(where: { Lexicon.absenceParticiples.contains($0) }) { return true }
        }
        return false
    }

    private func mentionsMissingSpeech(_ statement: AnalyzedText) -> Bool {
        let gap: Set<String> = ["transcribed", "transcription", "inaudible", "garbled", "missing", "unintelligible", "heard", "unclear"]
        let speech: Set<String> = ["speech", "part", "parts", "portion", "section", "conversation", "words", "some", "recording", "transcript", "said"]
        return statement.containsWord(in: gap) && statement.containsWord(in: speech)
    }

    private func containsPhrase(_ statement: AnalyzedText, _ phrase: [String]) -> Bool {
        let words = statement.tokens.filter { $0.kind == .word }.map(\.text)
        guard words.count >= phrase.count, !phrase.isEmpty else { return false }
        return (0 ... (words.count - phrase.count)).contains { Array(words[$0 ..< $0 + phrase.count]) == phrase }
    }
}
