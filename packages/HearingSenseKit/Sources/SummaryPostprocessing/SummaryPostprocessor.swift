import Foundation

/// The postprocessing of a model-written recap, from draft to what may be shown and saved.
///
/// Per statement, in order (summary sentences, then key points):
/// 1. cleanup (`SummaryQualityEditor`): narration and stutters out; filler and fragments dropped;
///    Window 10: what the recap added that nobody said is deleted from the statement (a last clause
///    about the conversation itself, a channel put on a message, a month put on a day, an AM/PM put
///    on a clock time; `Pass.withoutUnsaidDetails`), never when that would make it a copy of a
///    spoken sentence; a statement that only says a topic came up is filler; a value that another
///    statement of the draft says was changed is cut ("at 7:30") or takes its statement
///    (`DraftChanges`);
///    Window 10, rule of 2026-11-09: a statement that as written is only a remark on the recording,
///    in a fixed shape, is filler too (`SummaryQualityEditor.isTranscriptCommentary`);
///    Window 10, when the caller passes the participants: a statement that says which participant
///    said, does or owns something (`SpeakerAttributionGuard`) is restated without the person (the
///    engine's restatement, checked) or left out (`unverifiable_speaker`), unless the checks below
///    would remove it for what else it says; Window 10 (2026-12-16): before it is left out, its
///    parts that do not say who stand in its place when they form a sentence of their own
///    (`removed_speaker_part`), and go through the checks below;
/// 2. grounding (`ClaimGrounder`, with `CorrectionResolver`): supported / unsupported / uncertain;
/// 3. duplicates: a statement that adds nothing to a kept one is dropped;
/// 4. privacy (`PrivacyCopyFilter`): a copy of a spoken sentence is kept (short, within limits),
///    restated (the engine's restatement, checked) or left out.
///
/// Invariants: no text is produced that was not in the input (statements, or restatements the
/// caller passes in) apart from deletions, reserved history labels, checked cardinal digit
/// spellings, and the "; " and capital letter that join the parts kept of a statement that said
/// who; only clearly unsupported statements are removed;
/// equivalent spellings of a value are equal; reports and corrections hold reason codes and
/// counts, never transcript text; the result depends only on the input.
public struct SummaryPostprocessor: Sendable {
    public let configuration: PostprocessingConfiguration
    public let normalizer: EnglishNormalizer

    public init(configuration: PostprocessingConfiguration = .standard) {
        self.configuration = configuration
        normalizer = EnglishNormalizer()
    }

    public var copyFilter: PrivacyCopyFilter { PrivacyCopyFilter(configuration: configuration) }

    /// A first recap. `transcriptLines`: one utterance per line (may contain the marker line
    /// "[some speech here could not be transcribed]"). Evidence lines index `transcriptLines`.
    /// - Parameter participants: Window 10: the names the transcript used only to address someone
    ///   (`SpeakerAddressTerms`; `transcriptLines` are without them). Given (also empty), no
    ///   statement or title may say which participant said, does or owns something
    ///   (`SpeakerAttributionGuard`); nil: that guard is off (the Window 9 behaviour).
    /// - Parameter quotedEvidence: a "quote first" recap's statements with their quotes. A
    ///   statement whose quote is found in the transcript and agrees with it is judged against
    ///   its quote where a check asks what the quote answers (`QuotedEvidenceCheck`). Empty: no
    ///   statement is treated differently.
    public func process(_ draft: DraftText, transcriptLines: [String], restatements: [String: String] = [:],
                        participants: Set<String>? = nil, quotedEvidence: [QuotedEvidence] = []) -> PostprocessingOutput
    {
        let grounder = ClaimGrounder(lines: transcriptLines, configuration: configuration, normalizer: normalizer)
        let statements = SummaryText.statements(summary: draft.summary, keyPoints: draft.keyPoints)
        let speakers = participants.map { SpeakerAttributionGuard(participantNames: $0, transcriptLines: transcriptLines) }
        let changes = DraftChanges(statements: (statements.summary + statements.keyPoints).map(SummaryQualityEditor.tidied), grounder: grounder)
        var pass = Pass(configuration: configuration, normalizer: normalizer, grounder: grounder, spokenLines: transcriptLines,
                        restatements: restatements, evidenceMap: Array(transcriptLines.indices).map { Optional($0) }, speakers: speakers,
                        draftChanges: changes)
        pass.quotes = QuotedEvidenceCheck.contexts(for: quotedEvidence, lines: transcriptLines, normalizer: normalizer)
        let names = draftNames(statements.summary + statements.keyPoints)
        pass.run(summary: statements.summary, keyPoints: statements.keyPoints, draftNames: names)
        // A "quote first" recap is a list of short facts: two of them in a row can repeat more
        // source words in a row than a recap may hold, although neither does alone.
        if !pass.quotes.isEmpty { pass.breakJoinedSourceRuns() }
        var output = pass.output(summary: pass.keptSummary, keyPoints: pass.keptKeyPoints)
        var corrections = output.corrections
        let title = checkedTitle(draft.title, grounder: grounder, speakers: speakers, corrections: &corrections)
        output.corrections = corrections
        output.title = title
        return output
    }

    /// An update. `addition` is what the model wrote about `newLines` only (summary: the new
    /// sentences; key points: new ones); `earlier` is the saved recap; `earlierLines` the earlier
    /// transcript still held (may be empty). Returns the merged recap: the earlier statements,
    /// then what the addition adds. A new statement that repeats an earlier one is dropped; an
    /// earlier statement that the new speech explicitly changed is replaced in place by the new
    /// statement that states the change (only when nothing else of it is lost), kept and marked
    /// when that cannot be done — never removed silently.
    ///
    /// Evidence lines index `earlierLines + newLines`. Counts (`statementCount`, `removedCount`
    /// …) are about the addition's statements.
    /// - Parameter participants: as for `process`; the addition is checked, the earlier recap
    ///   (already checked when it was written) is not.
    public func merge(earlier: DraftText, addition: DraftText, newLines: [String], earlierLines: [String],
                      restatements: [String: String] = [:], participants: Set<String>? = nil) -> PostprocessingOutput
    {
        let savedSummary = SummaryText.sentences(in: earlier.summary)
        let savedPoints = earlier.keyPoints.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let isCommentary = { (text: String) in
            !SummaryText.isSuperseded(text) && SummaryQualityEditor.isSourceCommentary(AnalyzedText(text, normalizer: self.normalizer))
        }
        // Generic source status from an earlier recap becomes misleading after new speech.
        // Remove only that narrowly classified commentary before it can seed merge evidence.
        let earlierSummary = savedSummary.filter { !isCommentary($0) }
        let earlierPoints = savedPoints.filter { !isCommentary($0) }
        var earlierStatements: [String] = []
        for statement in earlierSummary + earlierPoints where !earlierStatements.contains(statement) { earlierStatements.append(statement) }

        // Only current earlier claims stand as recap evidence. Marked history stays visible in
        // the output, but cannot support a new assertion or become a current correction slot.
        let currentEarlierStatements = earlierStatements.filter { !SummaryText.isSuperseded($0) }
        let timeline = earlierLines + currentEarlierStatements + newLines
        let recapStart = earlierLines.count, newStart = earlierLines.count + currentEarlierStatements.count
        let transcript = AnalyzedTranscript(lines: timeline, normalizer: normalizer)
        let grounder = ClaimGrounder(transcript: transcript, configuration: configuration, normalizer: normalizer)
        let evidenceMap: [Int?] = timeline.indices.map { index in
            if index < recapStart { return index }
            if index >= newStart { return recapStart + (index - newStart) }
            return nil
        }
        let spokenLines = earlierLines + newLines
        let speakers = participants.map { SpeakerAttributionGuard(participantNames: $0, transcriptLines: spokenLines) }
        let added = SummaryText.statements(summary: addition.summary, keyPoints: addition.keyPoints)
        // Window 10: changes the addition states hold against the addition's other statements only.
        let changes = DraftChanges(statements: (added.summary + added.keyPoints).map(SummaryQualityEditor.tidied), grounder: grounder)
        var pass = Pass(configuration: configuration, normalizer: normalizer, grounder: grounder, spokenLines: spokenLines,
                        restatements: restatements, evidenceMap: evidenceMap, speakers: speakers, draftChanges: changes)
        for (statements, isKeyPoint) in [(savedSummary, false), (savedPoints, true)] {
            for statement in statements where isCommentary(statement) {
                pass.reports.append(StatementReport(text: statement, isKeyPoint: isKeyPoint, verdict: .filler, reason: .emptyFiller))
            }
        }
        for statement in earlierSummary { pass.seed(statement, isKeyPoint: false) }
        for statement in earlierPoints { pass.seed(statement, isKeyPoint: true) }
        let names = draftNames(currentEarlierStatements + added.summary + added.keyPoints)
        pass.run(summary: added.summary, keyPoints: added.keyPoints, draftNames: names)

        // Earlier statements the new speech made outdated.
        var mergedSummary = earlierSummary
        var mergedPoints = earlierPoints
        var newSummary = pass.keptSummary
        var newPoints = pass.keptKeyPoints
        var extraReports: [StatementReport] = []
        var extraUncertain: [String] = []
        var extraCorrections: [String] = []
        func markedSuperseded(_ statement: String) -> String {
            SummaryText.isSuperseded(statement) ? statement : SummaryText.supersededPrefix + statement
        }
        let resolver = CorrectionResolver(lookback: configuration.correctionLookback)
        for statement in currentEarlierStatements {
            let analyzed = AnalyzedText(statement, normalizer: normalizer)
            guard let correction = resolver.supersededCorrection(for: analyzed, corrections: grounder.corrections, transcript: transcript,
                                                                 fromLine: newStart),
                let old = correction.oldValue
            else { continue }
            let current = resolver.finalValue(of: correction, in: grounder.corrections)
            let states = { (text: String) -> Bool in
                let candidate = AnalyzedText(text, normalizer: self.normalizer)
                return candidate.values.contains { $0.isCompatible(with: current) }
                    && !candidate.contentStemSet.isDisjoint(with: correction.topic)
            }
            // Accepted replacements remain available after insertion into the summary: a
            // separate digest point about the same old slot must still see the corrected fact.
            let summaryReplacement = pass.keptSummary.first(where: states)
            let pointReplacement = pass.keptKeyPoints.first(where: states)
            let isInSummary = mergedSummary.contains(statement)
            let evidence = [correction.newLine].compactMap { evidenceMap[$0] }
            guard summaryReplacement != nil || pointReplacement != nil else {
                let marked = markedSuperseded(statement)
                mergedSummary = mergedSummary.map { $0 == statement ? marked : $0 }
                mergedPoints = mergedPoints.map { $0 == statement ? marked : $0 }
                extraUncertain.append(marked)
                extraReports.append(StatementReport(text: marked, isKeyPoint: !isInSummary, verdict: .uncertain,
                                                    reason: .outdatedByNewSpeech, evidenceLines: evidence))
                extraCorrections.append(ReasonCode.outdatedByNewSpeech.rawValue)
                continue
            }
            // Replaced only when every other value and content/relation word survives. A
            // corrected date alone must not silently delete a task or prohibition in its sentence.
            let others = analyzed.values.filter { !$0.isCompatible(with: old) }
            let rest = (mergedSummary + mergedPoints + newSummary + newPoints).filter { $0 != statement }
            let restValues = rest.flatMap { normalizer.values(in: $0) }
            let signature = SummaryQualityEditor.signature(of: analyzed)
            var retainedStems = signature.stems
            if old.kinds.contains(.place) {
                for value in analyzed.values where value.isCompatible(with: old) {
                    for reading in value.readings {
                        if case let .place(phrase) = reading {
                            retainedStems.subtract(phrase.split(separator: " ").map { Lexicon.canonicalStem(String($0)) })
                        }
                    }
                }
            }
            let zeroPrice = current.readings.contains { if case let .money(amount, _) = $0 { return amount == 0 }; return false }
            let isSimplePayment = old.kinds.contains(.money) && zeroPrice && others.isEmpty
                && !analyzed.tokens.contains { ["and", "but", ";"].contains($0.text) }
            if isSimplePayment {
                // A zero-price correction replaces the payment predicate itself. Only a simple
                // payment claim may omit it; other tasks in compound statements still survive.
                retainedStems.subtract(["request", "requested", "bring", "pay", "need", "price", "priced", "cost", "owed"]
                    .map(Lexicon.canonicalStem))
            }
            let restStems = rest.map { SummaryQualityEditor.signature(of: AnalyzedText($0, normalizer: normalizer)) }
                .filter { isSimplePayment || $0.isNegative == signature.isNegative }
                .reduce(into: Set<String>()) { $0.formUnion($1.stems) }
            guard others.allSatisfy({ value in restValues.contains { $0.isCompatible(with: value) } }),
                  retainedStems.isSubset(of: restStems)
            else {
                let marked = markedSuperseded(statement)
                mergedSummary = mergedSummary.map { $0 == statement ? marked : $0 }
                mergedPoints = mergedPoints.map { $0 == statement ? marked : $0 }
                extraUncertain.append(marked)
                extraReports.append(StatementReport(text: marked, isKeyPoint: !isInSummary, verdict: .uncertain,
                                                    reason: .earlierOutdatedKept, evidenceLines: evidence))
                extraCorrections.append(ReasonCode.earlierOutdatedKept.rawValue)
                continue
            }
            if let index = mergedSummary.firstIndex(of: statement) {
                if let replacement = summaryReplacement {
                    mergedSummary[index] = replacement
                    newSummary.removeAll { $0 == replacement }
                } else {
                    mergedSummary.remove(at: index)
                }
            }
            if let index = mergedPoints.firstIndex(of: statement) {
                if let replacement = pointReplacement {
                    mergedPoints[index] = replacement
                    newPoints.removeAll { $0 == replacement }
                } else {
                    mergedPoints.remove(at: index)
                }
            }
            extraReports.append(StatementReport(text: statement, isKeyPoint: !isInSummary, verdict: .unsupported,
                                                reason: .replacedOutdatedStatement, evidenceLines: evidence))
            extraCorrections.append(ReasonCode.replacedOutdatedStatement.rawValue)
        }

        // A shorter digest may omit the topic words that bound an implicit correction. Once
        // its containing sentence is visibly historical, use that sentence as the topic link
        // for the digest's corrected slot only. Shared values alone never establish this link.
        let historicalSources = earlierSummary.filter { mergedSummary.contains(markedSuperseded($0)) }
        // An accepted addition can explicitly pair venues even when the spoken change was
        // implicit. This is a history/uncertainty signal only, never replacement evidence.
        let explicitVenueUpdates = resolver.corrections(in: pass.keptSummary + pass.keptKeyPoints).filter {
            $0.cue == .fromTo && $0.oldLine == $0.newLine && $0.oldValue?.kinds.contains(.place) == true
        }
        for point in earlierPoints where mergedPoints.contains(point) && !SummaryText.isSuperseded(point) {
            let analyzed = AnalyzedText(point, normalizer: normalizer)
            guard let match = historicalSources.lazy.compactMap({ source in
                historicalDigestCorrection(for: analyzed, source: source, corrections: grounder.corrections,
                                           explicitVenueUpdates: explicitVenueUpdates, transcript: transcript,
                                           fromLine: newStart, resolver: resolver)
            }).first else { continue }
            let marked = markedSuperseded(point)
            mergedPoints = mergedPoints.map { $0 == point ? marked : $0 }
            extraUncertain.append(marked)
            extraReports.append(StatementReport(text: marked, isKeyPoint: true, verdict: .uncertain,
                                                reason: .earlierOutdatedKept,
                                                evidenceLines: match.isSpeech ? [match.correction.newLine].compactMap { evidenceMap[$0] } : []))
            extraCorrections.append(ReasonCode.earlierOutdatedKept.rawValue)
        }

        // Previously saved text is not exempt from the hard consecutive-copy limit. Keep an
        // unresolved earlier claim pending rather than silently lose its facts; the caller must
        // restate it or reject this output via exceedsPrivacyLimits.
        let reportsBeforePrivacy = pass.reports.count
        mergedSummary = mergedSummary.map { pass.privacyCheckedEarlier($0, isKeyPoint: false, draftNames: names) }
        mergedPoints = mergedPoints.map { pass.privacyCheckedEarlier($0, isKeyPoint: true, draftNames: names) }
        for statement in mergedSummary + mergedPoints { pass.countVerbatim(statement) }
        var output = pass.output(summary: mergedSummary + newSummary, keyPoints: mergedPoints + newPoints)
        // Bookkeeping for `SpeakerEvidenceAttribution` (no check reads it): the earlier statements
        // that stand as they were saved. A marked, replaced or restated one has another text (a
        // replacement or a restatement is a statement the checks kept); one held as a copy was
        // reported just above; a historical one is never current.
        let heldKeys = Set(pass.reports[reportsBeforePrivacy...].filter { $0.verdict == .copied }
            .map { StatementKey(text: $0.text, isKeyPoint: $0.isKeyPoint) })
        let keptKeys = Set(pass.keptEvidence.map(\.key))
        for (statements, saved, isKeyPoint) in [(mergedSummary, earlierSummary, false), (mergedPoints, earlierPoints, true)] {
            for statement in statements where saved.contains(statement) && !SummaryText.isSuperseded(statement) {
                let key = StatementKey(text: statement, isKeyPoint: isKeyPoint)
                guard !heldKeys.contains(key), !keptKeys.contains(key), !output.unchangedEarlier.contains(key) else { continue }
                output.unchangedEarlier.append(key)
            }
        }
        output.reports += extraReports
        output.corrections += extraCorrections
        for statement in extraUncertain where (output.summaryStatements + output.keyPoints).contains(statement)
            && !output.uncertainStatements.contains(statement) { output.uncertainStatements.append(statement) }
        output.unverifiedStatements = output.uncertainStatements
        let earlierTitle = earlier.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if earlierTitle.isEmpty {
            var corrections = output.corrections
            let title = checkedTitle(addition.title, grounder: grounder, speakers: speakers, corrections: &corrections)
            output.corrections = corrections
            output.title = title
        } else {
            output.title = earlierTitle
        }
        return output
    }

    private func historicalDigestCorrection(for point: AnalyzedText, source: String, corrections: [Correction],
                                            explicitVenueUpdates: [Correction], transcript: AnalyzedTranscript,
                                            fromLine: Int, resolver: CorrectionResolver) -> (correction: Correction, isSpeech: Bool)?
    {
        guard !SummaryText.isSuperseded(source) else { return nil }
        let original = AnalyzedText(source, normalizer: normalizer)
        let digest = SummaryQualityEditor.signature(of: point)
        let whole = SummaryQualityEditor.signature(of: original)
        guard digest.isNegative == whole.isNegative,
              digest.values.allSatisfy({ value in whole.values.contains { $0.isCompatible(with: value) } })
        else { return nil }
        let candidates = corrections.filter { $0.newLine >= fromLine } + explicitVenueUpdates
        for correction in candidates {
            guard let old = correction.oldValue,
                  original.values.contains(where: { $0.isCompatible(with: old) }),
                  point.values.contains(where: { $0.isCompatible(with: old) }) else { continue }
            var digestStems = digest.stems
            if old.kinds.contains(.place) {
                // Generic venue labels identify a role, not a new named event. Any specific
                // event word ("workshop", for example) still has to belong to this source.
                digestStems.subtract(["event", "location", "venue"].map(Lexicon.canonicalStem))
            }
            guard digestStems.isSubset(of: whole.stems) else { continue }
            var eventStems = digestStems
            for reading in old.readings {
                if case let .place(phrase) = reading {
                    eventStems.subtract(phrase.split(separator: " ").map { Lexicon.canonicalStem(String($0)) })
                }
            }
            let genericVenue = old.kinds.contains(.place) && eventStems.isEmpty
                && point.containsWord(in: ["at", "in", "location", "venue", "held", "scheduled"])
            let explicitUpdate = explicitVenueUpdates.contains(correction)
            if explicitUpdate || genericVenue {
                // A generic venue digest cannot distinguish this changed event from another
                // event still using the building. Keep its text as uncertain history.
                let current = explicitUpdate ? correction.newValue : resolver.finalValue(of: correction, in: corrections)
                guard !point.tokens.contains(where: { $0.kind == .word && Lexicon.changeFramingWords.contains($0.text) }),
                      !point.values.contains(where: { $0.isCompatible(with: current) }) else { continue }
                return (correction, !explicitUpdate)
            }
            var linked = correction
            linked.newValue = resolver.finalValue(of: correction, in: corrections)
            linked.topic.formUnion(original.contentStemSet)
            if resolver.supersededCorrection(for: point, corrections: [linked], transcript: transcript,
                                             fromLine: fromLine) != nil { return (correction, true) }
        }
        return nil
    }

    /// A title names the topic in words of its own, so only its values are checked (and its length),
    /// and, with the speaker guard, that it says nothing of who did something (a title is never
    /// restated: it is replaced by the default one).
    private func checkedTitle(_ title: String, grounder: ClaimGrounder, speakers: SpeakerAttributionGuard?,
                              corrections: inout [String]) -> String
    {
        let written = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return "" }
        // Window 10: an AM/PM nobody said goes from a title as from a statement.
        let trimmed = UnsaidMeridiemRepair.repaired(written, transcript: grounder.transcript, normalizer: normalizer)
        let tooLong = trimmed.split(separator: " ").count > configuration.titleMaximumWords
        let invented = normalizer.values(in: trimmed).contains { !grounder.transcript.contains($0) }
        let saysWho = speakers?.reference(in: trimmed, afterAttribution: true) != nil
        if tooLong || invented || saysWho {
            corrections.append(ReasonCode.titleReplaced.rawValue)
            return ""
        }
        if trimmed != written { corrections.append(ReasonCode.removedUnsaidMeridiem.rawValue) }
        return trimmed
    }

    private func draftNames(_ statements: [String]) -> Set<String> {
        ClaimGrounder.draftNames(in: statements.map { AnalyzedText(SummaryQualityEditor.tidied($0), normalizer: normalizer) })
    }
}

/// One pass over the statements of a draft (or of an addition).
struct Pass {
    struct Cover {
        let signature: SummaryQualityEditor.Signature
        let isStrong: Bool
        let isKeyPoint: Bool
    }

    let configuration: PostprocessingConfiguration
    let normalizer: EnglishNormalizer
    let grounder: ClaimGrounder
    let filter: PrivacyCopyFilter
    let spoken: Set<[String]>
    let runs: Set<[String]>
    let longRuns: Set<[String]>
    let restatements: [String: String]
    /// Grounder line index → index reported to the caller (nil: a line of the earlier recap).
    let evidenceMap: [Int?]
    /// Window 10: who said, does or owns what (nil: not checked).
    let speakers: SpeakerAttributionGuard?
    /// Window 10: the changes the draft itself states (`DraftChanges`).
    let draftChanges: DraftChanges

    /// Window 10, per list: whether the person the statements last referred to was a participant
    /// (true), a person talked about by name (false), or nobody yet (nil). A "he"/"she" with no
    /// named person before it is a reference to a participant unless that last person was named.
    var summaryPerson: Bool?
    var keyPointPerson: Bool?
    var speakerRequests: [SpeakerRestatementRequest] = []
    var speakerRemoved = 0
    /// Statements of a "quote first" recap (as written) with their quote, found in the transcript.
    var quotes: [String: QuoteContext] = [:]

    var covers: [Cover] = []
    var ledger = KeptCopyLedger()
    var keptSummary: [String] = []
    var keptKeyPoints: [String] = []
    var lastSummaryIsCopy = false
    var lastKeyPointIsCopy = false
    var reports: [StatementReport] = []
    var copied: [String] = []
    var uncertain: [String] = []
    var corrections: [String] = []
    var statementCount = 0
    var removed = 0
    var restated = 0
    var duplicates = 0
    var fillers = 0
    var verbatimCounts: [String: VerbatimCount] = [:]
    /// Bookkeeping for `SpeakerEvidenceAttribution` (no check reads it): each statement kept, in order.
    var keptEvidence: [KeptStatementEvidence] = []

    init(configuration: PostprocessingConfiguration, normalizer: EnglishNormalizer, grounder: ClaimGrounder, spokenLines: [String],
         restatements: [String: String], evidenceMap: [Int?], speakers: SpeakerAttributionGuard? = nil,
         draftChanges: DraftChanges = DraftChanges())
    {
        self.configuration = configuration
        self.normalizer = normalizer
        self.grounder = grounder
        self.draftChanges = draftChanges
        filter = PrivacyCopyFilter(configuration: configuration)
        spoken = PrivacyCopyFilter.spokenSentences(lines: spokenLines)
        runs = PrivacyCopyFilter.spokenRuns(lines: spokenLines, run: max(configuration.verbatimRun, 2))
        longRuns = PrivacyCopyFilter.spokenRuns(lines: spokenLines, run: PrivacyCopyFilter.maximumConsecutiveSourceWords + 1)
        self.restatements = restatements
        self.evidenceMap = evidenceMap
        self.speakers = speakers
    }

    /// An earlier statement (merge): it covers what repeats it, counts toward the kept copies and
    /// decides whether the next kept copy would stand next to a copy.
    mutating func seed(_ statement: String, isKeyPoint: Bool) {
        let analyzed = AnalyzedText(statement, normalizer: normalizer)
        if !SummaryText.isSuperseded(statement) {
            covers.append(Cover(signature: SummaryQualityEditor.signature(of: analyzed), isStrong: true, isKeyPoint: isKeyPoint))
            // What its pronouns would refer to, for the first statement of the addition.
            if let speakers { _ = notedSpeaker(in: statement, isKeyPoint: isKeyPoint, speakers: speakers) }
        }
        let isCopy = filter.isCopy(statement, spoken: spoken)
        if isCopy, filter.isShortCopy(statement) { _ = ledger.record(statement) }
        if isKeyPoint { lastKeyPointIsCopy = isCopy } else { lastSummaryIsCopy = isCopy }
    }

    mutating func run(summary: [String], keyPoints: [String], draftNames: Set<String>) {
        for statement in summary { handle(statement, isKeyPoint: false, draftNames: draftNames) }
        for statement in keyPoints { handle(statement, isKeyPoint: true, draftNames: draftNames) }
    }

    /// Kept summary statements that only together hold a run of source words over the limit (no
    /// one of them does): of each such neighbouring pair one statement is left out, the one that
    /// repeats more of the speech (the later one on a tie), until no join holds such a run. The
    /// limit itself is unchanged; without this the whole recap would be refused for it. When the
    /// run cannot be traced to a pair, nothing is done here (the recap is then refused as before).
    mutating func breakJoinedSourceRuns() {
        func joined(_ statements: [String]) -> Bool { filter.hasOverlongSourceRun(in: statements.joined(separator: "\n"), runs: longRuns) }
        for _ in 0 ..< 8 {
            guard joined(keptSummary + keptKeyPoints), !keptSummary.contains(where: { joined([$0]) }),
                  let first = keptSummary.indices.dropLast().first(where: { joined([keptSummary[$0], keptSummary[$0 + 1]]) })
            else { return }
            func share(_ index: Int) -> Double {
                let count = verbatimCounts[keptSummary[index]] ?? filter.verbatimCount(of: keptSummary[index], runs: runs)
                return count.total == 0 ? 0 : Double(count.covered) / Double(count.total)
            }
            let victim = share(first) > share(first + 1) ? first : first + 1
            let text = keptSummary.remove(at: victim)
            if !keptSummary.contains(text), let report = reports.lastIndex(where: { $0.text == text && !$0.isKeyPoint }) {
                reports[report].verdict = .copied
                reports[report].reason = ReasonCode.copyAdjacentAfterRemoval.rawValue
            }
            removed += 1
            corrections.append(ReasonCode.copyAdjacentAfterRemoval.rawValue)
        }
    }

    mutating func countVerbatim(_ statement: String) {
        verbatimCounts[statement] = filter.verbatimCount(of: statement, runs: runs)
    }

    mutating func privacyCheckedEarlier(_ statement: String, isKeyPoint: Bool, draftNames: Set<String>) -> String {
        guard filter.hasOverlongSourceRun(in: statement, runs: longRuns) else { return statement }
        let historical = SummaryText.isSuperseded(statement)
        // Earlier statements are not held to the speaker guard; a restatement may not add a reference.
        let refers = speakers?.reference(in: statement) != nil
        for (candidate, reason) in restatementCandidates(for: statement) {
            guard !candidate.isEmpty, SummaryText.isSuperseded(candidate) == historical,
                  refers || speakers?.reference(in: candidate) == nil,
                  filter.restatementProblem(candidate, of: statement, normalizer: normalizer) == nil,
                  !filter.isCopy(candidate, spoken: spoken), !filter.hasOverlongSourceRun(in: candidate, runs: longRuns)
            else { continue }
            let check = grounder.ground(candidate, draftNames: draftNames)
            if historical || check.verdict != .unsupported {
                if reason == .restatedCopy, !copied.contains(statement) { copied.append(statement) }
                restated += 1
                corrections.append(reason.rawValue)
                if historical || check.verdict == .uncertain { appendUncertain(candidate) }
                reports.append(StatementReport(text: candidate, isKeyPoint: isKeyPoint, verdict: .restated,
                                               reason: reason, evidenceLines: historical ? [] : mapped(check.evidenceLines)))
                noteKept(candidate, isKeyPoint: isKeyPoint, grounding: historical ? nil : check)
                return candidate
            }
        }
        if !copied.contains(statement) { copied.append(statement) }
        reports.append(StatementReport(text: statement, isKeyPoint: isKeyPoint, verdict: .copied, reason: .copiedFromTranscript))
        return statement
    }

    private func restatementCandidates(for text: String) -> [(String, ReasonCode)] {
        // This spelling fallback repairs long-copy retention only. Short copies rejected by
        // the count/adjacency rule still require the caller's ordinary model restatement.
        var candidates: [(String, ReasonCode)] = []
        if filter.hasOverlongSourceRun(in: text, runs: longRuns) {
            candidates = CardinalFormatRestatement.candidates(for: text, normalizer: normalizer).map { ($0, .formattedCardinal) }
        }
        if let restated = restatements[text]?.trimmingCharacters(in: .whitespacesAndNewlines), !restated.isEmpty {
            candidates.append((restated, .restatedCopy))
        }
        return candidates
    }

    private func mapped(_ lines: [Int]) -> [Int] {
        var result: [Int] = []
        for line in lines where line >= 0 && line < evidenceMap.count {
            if let index = evidenceMap[line], !result.contains(index) { result.append(index) }
        }
        return result.sorted()
    }

    /// Window 10: `text` without what the recap added that nobody said, in this order: a last clause
    /// that only comments on the conversation (`SummaryQualityEditor.withoutTrailingCommentary`), a
    /// channel put on a message (`UnsaidChannelRepair`), a month put on a day (`UnsaidMonthRepair`),
    /// an AM/PM put on a clock time (`UnsaidMeridiemRepair`). Deletions only. An edit that would
    /// make the statement a spoken sentence word for word, or give it a run of source words over the
    /// limit, is not made: no fact may be lost to the copy limits for it (the statement then stays as
    /// before, and the grounder judges it as before). Returns the codes of the edits made.
    func withoutUnsaidDetails(_ text: String) -> (text: String, codes: [ReasonCode]) {
        var current = text
        var codes: [ReasonCode] = []
        for code in [ReasonCode.removedCommentaryClause, .removedUnsaidChannel, .removedUnsaidMonth, .removedUnsaidMeridiem] {
            let edited: String
            switch code {
            case .removedCommentaryClause: edited = SummaryQualityEditor.withoutTrailingCommentary(current, normalizer: normalizer)
            case .removedUnsaidChannel: edited = UnsaidChannelRepair.repaired(current, transcript: grounder.transcript)
            case .removedUnsaidMonth: edited = UnsaidMonthRepair.repaired(current, transcript: grounder.transcript, normalizer: normalizer)
            default: edited = UnsaidMeridiemRepair.repaired(current, transcript: grounder.transcript, normalizer: normalizer)
            }
            guard edited != current, !edited.isEmpty else { continue }
            if !repeatsSpeech(current), repeatsSpeech(edited) { continue }
            current = edited
            codes.append(code)
        }
        return (current, codes)
    }

    /// The text is a spoken sentence word for word, or holds a run of source words over the limit.
    private func repeatsSpeech(_ text: String) -> Bool {
        filter.isCopy(text, spoken: spoken) || filter.hasOverlongSourceRun(in: text, runs: longRuns)
    }

    private mutating func handle(_ raw: String, isKeyPoint: Bool, draftNames: Set<String>) {
        statementCount += 1
        let tidy = SummaryQualityEditor.tidied(raw)
        // The statement's quote; it stays the statement's through the deletions below, and is
        // never a restatement's (new words, checked like any statement).
        let quote = quotes.isEmpty ? nil : (quotes[raw.trimmingCharacters(in: .whitespacesAndNewlines)] ?? quotes[tidy])
        if tidy.isEmpty || SummaryQualityEditor.isIncompleteFragment(tidy) {
            fillers += 1
            reports.append(StatementReport(text: tidy, isKeyPoint: isKeyPoint, verdict: .filler, reason: .incompleteFragment))
            return
        }
        // Window 10: what nobody said goes before any check, so that what is checked is what is kept.
        let edit = withoutUnsaidDetails(tidy)
        var text = edit.text
        var analyzed = AnalyzedText(text, normalizer: normalizer)
        // Filler as written stays filler: an edit never turns a statement that said nothing into a
        // kept one ("The plan remains unchanged, and no other details were mentioned.").
        if SummaryQualityEditor.isFiller(analyzed)
            || (text != tidy && SummaryQualityEditor.isFiller(AnalyzedText(tidy, normalizer: normalizer)))
        {
            fillers += 1
            reports.append(StatementReport(text: tidy, isKeyPoint: isKeyPoint, verdict: .filler, reason: .emptyFiller))
            return
        }
        // Window 10, rule of 2026-11-09: a statement that as written (before narration is taken out:
        // "They said that …" is about what was said) is only a remark on the recording, in a fixed
        // shape ("The beginning of the conversation is missing."), is never shown (the app's own caveats
        // name a missing beginning, and missing speech that reaches the policy's notice threshold;
        // otherwise nothing). Filler: a report, not a correction. The utterances are joined (an
        // autoclosure) only when the shapes matched.
        if SummaryQualityEditor.isTranscriptCommentary(raw, spokenLines: spoken.map { $0.joined(separator: " ") }) {
            fillers += 1
            reports.append(StatementReport(text: tidy, isKeyPoint: isKeyPoint, verdict: .filler, reason: .transcriptCommentary))
            return
        }
        corrections += edit.codes.map(\.rawValue)
        // Window 10: a value that another statement of the draft says was changed, given as current:
        // cut when it is a clean "at 7:30", otherwise the statement goes.
        for _ in 0 ..< 3 {
            guard let (outdated, change) = draftChanges.outdated(in: analyzed) else { break }
            // The statement's quote says the value after the words the change rests on: said again.
            if let quote, let earlier = quotes[change.statement],
               QuotedEvidenceCheck.saysAgain(outdated, quote: quote, after: earlier, transcript: grounder.transcript) { break }
            guard let cut = DraftChanges.withoutValue(outdated, in: analyzed, normalizer: normalizer) else {
                remove(text, isKeyPoint: isKeyPoint, reason: .supersededValue, evidence: [])
                return
            }
            text = cut
            analyzed = AnalyzedText(cut, normalizer: normalizer)
            corrections.append(ReasonCode.removedOutdatedValue.rawValue)
        }
        // Window 10: who said, does or owns what cannot be checked (no speaker labels). Window 10
        // (2026-12-16): when only some parts said who, the rest goes on through the checks below.
        if let speakers {
            let carried = isKeyPoint ? keyPointPerson : summaryPerson
            if notedSpeaker(in: text, isKeyPoint: isKeyPoint, speakers: speakers) != nil {
                guard let rest = resolveSpeaker(text, analyzed: analyzed, isKeyPoint: isKeyPoint, draftNames: draftNames,
                                                speakers: speakers, afterAttribution: carried != false, quote: quote)
                else { return }
                text = rest
                analyzed = AnalyzedText(rest, normalizer: normalizer)
            }
        }
        let grounding = grounder.ground(analyzed, draftNames: draftNames, quote: quote)
        let evidence = mapped(grounding.evidenceLines)
        let signature = SummaryQualityEditor.signature(of: analyzed)

        if grounding.verdict != .unsupported, let cover = covering(signature, isKeyPoint: isKeyPoint, verdict: grounding.verdict) {
            duplicates += 1
            let reason: ReasonCode = isKeyPoint && !cover.isKeyPoint ? .repeatsSummarySentence : .duplicateStatement
            reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .duplicate, reason: reason, evidenceLines: evidence))
            return
        }

        let wholeCopy = filter.isCopy(text, spoken: spoken)
        let overlongRun = filter.hasOverlongSourceRun(in: text, runs: longRuns)
        if wholeCopy || overlongRun {
            let afterCopy = isKeyPoint ? lastKeyPointIsCopy : lastSummaryIsCopy
            if wholeCopy, !overlongRun, configuration.keptCopyMaximumWords > 0, filter.isShortCopy(text), !afterCopy,
               ledger.mayKeep(text, maximum: configuration.maximumKeptCopies), grounding.verdict != .unsupported
            {
                if ledger.record(text) { corrections.append(ReasonCode.keptShortCopy.rawValue) }
                keep(text, isKeyPoint: isKeyPoint, isCopy: true, signature: signature, isStrong: true, grounding: grounding)
                if grounding.verdict == .uncertain { appendUncertain(text) }
                reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .keptShortCopy, reason: .keptShortCopy,
                                               evidenceLines: evidence))
                return
            }
            if grounding.verdict == .unsupported {
                remove(text, isKeyPoint: isKeyPoint, reason: grounding.reason, evidence: evidence)
                return
            }
            for (proposed, reason) in restatementCandidates(for: text) {
                // A restatement is model text too: what nobody said goes from it as from the draft.
                let restatement = withoutUnsaidDetails(proposed)
                let candidate = restatement.text
                guard !candidate.isEmpty, speakers?.reference(in: candidate) == nil,
                      filter.restatementProblem(candidate, of: text, normalizer: normalizer) == nil,
                      !filter.isCopy(candidate, spoken: spoken), !filter.hasOverlongSourceRun(in: candidate, runs: longRuns)
                else { continue }
                let restatedText = AnalyzedText(candidate, normalizer: normalizer)
                let check = grounder.ground(restatedText, draftNames: draftNames)
                if check.verdict != .unsupported {
                    if reason == .restatedCopy, !copied.contains(text) { copied.append(text) }
                    restated += 1
                    corrections.append(reason.rawValue)
                    corrections += restatement.codes.map(\.rawValue)
                    keep(candidate, isKeyPoint: isKeyPoint, isCopy: false, signature: SummaryQualityEditor.signature(of: restatedText),
                         isStrong: check.verdict == .supported, grounding: check)
                    if check.verdict == .uncertain { appendUncertain(candidate) }
                    reports.append(StatementReport(text: candidate, isKeyPoint: isKeyPoint, verdict: .restated, reason: reason,
                                                   evidenceLines: mapped(check.evidenceLines)))
                    return
                }
            }
            if !copied.contains(text) { copied.append(text) }
            removed += 1
            corrections.append(ReasonCode.copiedFromTranscript.rawValue)
            reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .copied, reason: .copiedFromTranscript))
            return
        }

        switch grounding.verdict {
        case .unsupported:
            remove(text, isKeyPoint: isKeyPoint, reason: grounding.reason, evidence: evidence)
        case .uncertain:
            keep(text, isKeyPoint: isKeyPoint, isCopy: false, signature: signature, isStrong: false, grounding: grounding)
            appendUncertain(text)
            reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .uncertain, reason: grounding.reason, evidenceLines: evidence))
        case .supported:
            keep(text, isKeyPoint: isKeyPoint, isCopy: false, signature: signature, isStrong: true, grounding: grounding)
            reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .supported, reason: grounding.reason, evidenceLines: evidence))
        }
    }

    /// Window 10: how `text` refers to a participant (nil: it does not), given what the statements
    /// before it in the same list referred to; notes what the next statement's pronouns refer to.
    private mutating func notedSpeaker(in text: String, isKeyPoint: Bool, speakers: SpeakerAttributionGuard)
        -> SpeakerAttributionGuard.Reference?
    {
        let carried = isKeyPoint ? keyPointPerson : summaryPerson
        // A pronoun refers back to a person talked about only when one was named last.
        let reference = speakers.reference(in: text, afterAttribution: carried != false)
        let person: Bool? = reference != nil ? true : (speakers.mentionsNamedPerson(text) ? false : carried)
        if isKeyPoint { keyPointPerson = person } else { summaryPerson = person }
        return reference
    }

    /// Window 10: a statement that says which participant said, does or owns something. It goes
    /// for another reason when the checks would remove it anyway (an invented name excepted: the
    /// participants' names are not in the lines it is held against); otherwise a restatement
    /// without the person takes its place when it passes every check, or it is left out
    /// (`unverifiable_speaker`) and offered for restating.
    ///
    /// Window 10 (2026-12-16): before it is left out, its parts that do not say who are kept when
    /// they stand as a sentence of their own and are not unsupported
    /// (`SpeakerAttributionGuard.withoutReferringParts`, `removed_speaker_part`); that rest is
    /// returned, and the caller checks it like any statement (grounding, duplicates, copies). The
    /// statement is still offered for restating: a restatement that passes takes the rest's place
    /// on the next check. Returns nil when the statement was dealt with here.
    private mutating func resolveSpeaker(_ text: String, analyzed: AnalyzedText, isKeyPoint: Bool, draftNames: Set<String>,
                                         speakers: SpeakerAttributionGuard, afterAttribution: Bool, quote: QuoteContext? = nil) -> String?
    {
        let grounding = grounder.ground(analyzed, draftNames: draftNames, quote: quote)
        if grounding.verdict == .unsupported, grounding.reason != .inventedName {
            remove(text, isKeyPoint: isKeyPoint, reason: grounding.reason, evidence: mapped(grounding.evidenceLines))
            return nil
        }
        if let answer = restatements[text] {
            // Narration around the answer ("Someone said that …") is taken out like in a draft, and
            // so is what nobody said (Window 10).
            let restatement = withoutUnsaidDetails(SummaryQualityEditor.tidied(answer))
            let candidate = restatement.text
            if !candidate.isEmpty, speakers.restatementProblem(candidate, of: text, filter: filter, normalizer: normalizer) == nil,
               !filter.isCopy(candidate, spoken: spoken), !filter.hasOverlongSourceRun(in: candidate, runs: longRuns)
            {
                let restatedText = AnalyzedText(candidate, normalizer: normalizer)
                let check = grounder.ground(restatedText, draftNames: draftNames)
                if check.verdict != .unsupported {
                    let signature = SummaryQualityEditor.signature(of: restatedText)
                    let evidence = mapped(check.evidenceLines)
                    if covering(signature, isKeyPoint: isKeyPoint, verdict: check.verdict) != nil {
                        duplicates += 1
                        reports.append(StatementReport(text: candidate, isKeyPoint: isKeyPoint, verdict: .duplicate,
                                                       reason: .duplicateStatement, evidenceLines: evidence))
                        return nil
                    }
                    restated += 1
                    corrections.append(ReasonCode.restatedSpeaker.rawValue)
                    corrections += restatement.codes.map(\.rawValue)
                    keep(candidate, isKeyPoint: isKeyPoint, isCopy: false, signature: signature, isStrong: check.verdict == .supported,
                         grounding: check)
                    if check.verdict == .uncertain { appendUncertain(candidate) }
                    reports.append(StatementReport(text: candidate, isKeyPoint: isKeyPoint, verdict: .restated, reason: .restatedSpeaker,
                                                   evidenceLines: evidence))
                    return nil
                }
            }
        }
        // No prompt when the person cannot be taken out cleanly ("Dr. <participant>"): left out.
        if !speakerRequests.contains(where: { $0.statement == text }), let prompt = speakers.neutralized(text) {
            speakerRequests.append(SpeakerRestatementRequest(statement: text, prompt: prompt))
        }
        // Window 10 (2026-12-16): the parts that do not say who, when they stand on their own.
        if let rest = speakers.withoutReferringParts(text, afterAttribution: afterAttribution),
           grounder.ground(AnalyzedText(rest, normalizer: normalizer), draftNames: draftNames, quote: quote).verdict != .unsupported
        {
            corrections.append(ReasonCode.removedSpeakerPart.rawValue)
            return rest
        }
        speakerRemoved += 1
        corrections.append(ReasonCode.unverifiableSpeaker.rawValue)
        reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .unsupported, reason: .unverifiableSpeaker))
        return nil
    }

    /// A kept statement that already says everything `signature` says. A key point shorter than
    /// the summary sentence it repeats is kept (it is the digest); an uncertain statement only
    /// covers another uncertain one, so that a verifier's later rejection cannot take a fact with it.
    private func covering(_ signature: SummaryQualityEditor.Signature, isKeyPoint: Bool, verdict: GroundingVerdict) -> Cover? {
        for cover in covers where SummaryQualityEditor.isCovered(signature, by: cover.signature) {
            guard cover.isStrong || verdict == .uncertain else { continue }
            if !isKeyPoint, cover.isKeyPoint { continue }
            if isKeyPoint, !cover.isKeyPoint, signature.wordCount < cover.signature.wordCount { continue }
            return cover
        }
        return nil
    }

    /// - Parameter grounding: the grounding of `text` itself (of the restatement, for a restatement);
    ///   bookkeeping only (`noteKept`).
    private mutating func keep(_ text: String, isKeyPoint: Bool, isCopy: Bool, signature: SummaryQualityEditor.Signature, isStrong: Bool,
                               grounding: GroundingResult)
    {
        if isKeyPoint {
            keptKeyPoints.append(text)
            lastKeyPointIsCopy = isCopy
        } else {
            keptSummary.append(text)
            lastSummaryIsCopy = isCopy
        }
        covers.append(Cover(signature: signature, isStrong: isStrong, isKeyPoint: isKeyPoint))
        countVerbatim(text)
        noteKept(text, isKeyPoint: isKeyPoint, grounding: grounding)
    }

    /// Bookkeeping for `SpeakerEvidenceAttribution` (no check reads it): `text` was kept on
    /// `grounding` (nil: on none of its own, as a restated historical statement). Its utterances are
    /// noted only when that grounding found it supported.
    private mutating func noteKept(_ text: String, isKeyPoint: Bool, grounding: GroundingResult?) {
        var spoken: [Int]?
        if let grounding, grounding.verdict == .supported { spoken = spokenEvidence(grounding.evidenceLines) }
        keptEvidence.append(KeptStatementEvidence(key: StatementKey(text: text, isKeyPoint: isKeyPoint), spokenEvidence: spoken))
    }

    /// `lines` (grounder line indices) as the indices reported to the caller, ascending, as `mapped`
    /// gives them; nil when there is none, or when one of them is no utterance: the missing-speech
    /// marker, or a statement of the earlier recap (which `mapped` leaves out without a trace).
    private func spokenEvidence(_ lines: [Int]) -> [Int]? {
        guard !lines.isEmpty else { return nil }
        let analyzed = grounder.transcript.lines
        var result: [Int] = []
        for line in lines {
            guard line >= 0, line < evidenceMap.count, line < analyzed.count, !analyzed[line].isMissingSpeechMarker,
                  let index = evidenceMap[line]
            else { return nil }
            if !result.contains(index) { result.append(index) }
        }
        return result.sorted()
    }

    private mutating func remove(_ text: String, isKeyPoint: Bool, reason: ReasonCode, evidence: [Int]) {
        removed += 1
        corrections.append(reason.rawValue)
        reports.append(StatementReport(text: text, isKeyPoint: isKeyPoint, verdict: .unsupported, reason: reason, evidenceLines: evidence))
    }

    private mutating func appendUncertain(_ text: String) {
        if !uncertain.contains(text) { uncertain.append(text) }
    }

    func output(summary: [String], keyPoints: [String]) -> PostprocessingOutput {
        var output = PostprocessingOutput()
        output.summaryStatements = summary
        output.summary = summary.joined(separator: " ")
        output.keyPoints = keyPoints
        output.reports = reports
        output.copiedNeedingRestatement = copied
        output.speakerNeedingRestatement = speakerRequests
        output.speakerRemovedCount = speakerRemoved
        output.uncertainStatements = uncertain
        output.unverifiedStatements = uncertain
        output.statementCount = statementCount
        output.removedCount = removed
        output.restatedCount = restated
        output.duplicateCount = duplicates
        output.fillerCount = fillers
        output.corrections = corrections
        output.verbatimCounts = verbatimCounts
        output.verbatimLimit = configuration.maximumVerbatimShare
        output.verbatimShare = output.recomputedVerbatimShare()
        output.sourceLongRuns = longRuns
        output.hasOverlongSourceRun = filter.hasOverlongSourceRun(in: (summary + keyPoints).joined(separator: "\n"), runs: longRuns)
        output.keptEvidence = keptEvidence
        return output
    }
}
