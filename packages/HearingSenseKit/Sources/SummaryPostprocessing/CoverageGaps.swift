import Foundation

/// Window 10: a transcript line with something easy to check that no kept statement of a recap
/// covers. Line indices, kinds and a priority only, never text: a gap may be counted, compared and
/// logged as codes.
public struct CoverageGap: Hashable, Sendable {
    /// What the line has that the recap does not, most important first.
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        /// A clock time ("at 4:30", "until 4").
        case time
        /// A weekday, a date, a day of the month, a month, "today", "tomorrow", "tonight".
        case date
        /// An amount of money, also "free".
        case money
        /// A count or a measure: "10 sources", "45 minutes", "3%", "the 3rd floor".
        case quantity
        /// A name said as a name ("Mr. Grant", "Elm Street").
        case name
        /// A code: letters with a number ("B12", "6B"), a number after "room", "gate", "platform" …,
        /// a number said digit by digit.
        case code

        /// Times, dates and money come before counts, names and codes.
        public var isPrimary: Bool { self == .time || self == .date || self == .money }
    }

    /// The index of the line in the transcript lines it was found in.
    public var line: Int
    /// The kinds of what the line has uncovered, in the order of `Kind.allCases`.
    public var kinds: [Kind]
    /// Higher comes first: 100 when a time, date or money is uncovered, plus 10 per kind, plus the
    /// number of uncovered items (at most 9).
    public var priority: Int
    /// The lines worth sending with it, the gap line included, in order (`CoverageGaps.contextLines`).
    public var contextLines: [Int]

    public init(line: Int, kinds: [Kind], priority: Int, contextLines: [Int]) {
        self.line = line
        self.kinds = kinds
        self.priority = priority
        self.contextLines = contextLines
    }
}

/// Window 10: the transcript lines whose times, dates, money, counts, codes or names no kept
/// statement of a recap covers, for a targeted completion step: the caller asks the model for one
/// recap sentence per gap (showing it `contextLines`), appends the answers to the draft, and runs
/// the whole draft through `SummaryPostprocessor.process` again. Nothing here writes, accepts or
/// keeps text.
///
/// Deterministic and closed:
/// - Coverage: a value is covered when some statement holds a compatible value (the normalizer's
///   readings, `NormalizedValue.isCompatible`; statements are read like speech, so "a month" is a
///   length there too); a name when one of its words (other than "Street", "Road" …) is a word of a
///   statement or sounds like a capitalized one (`Lexicon.phoneticKey`); a code when a statement has
///   the same code, or its letters or word and its number.
/// - Never a gap:
///   - missing speech (the marker line);
///   - a question: a line that ends with "?" (its content is answered in the next line, which can be
///     the gap, or is not settled), the second half of a question the recognizer split off (the line
///     before ends with "?", the line after opens with "yes" or "no", this one does not), and any
///     sentence that asks ("?", or opening with "is", "can", "do" …) inside another line;
///   - a value said again changed: a value of the same type with another value after a word of change
///     ("no", "wait" as interjections; "sorry", "actually", "instead", "rather", "moved", "changed",
///     "now", "not" …), later in its own line after "no", "wait", "sorry" or "actually" ("say five.
///     No, actually, four thirty"), or in one of the next four lines from the first one with such a
///     word ("Could it be Friday instead?" makes an earlier Wednesday changed). A bare number that can
///     be an hour is changed by a later clock time too. The later value's own line can be the gap;
///   - a participant's name (`participants`, from `SpeakerAddressTerms`); a name right after a
///     greeting that opens a sentence ("Good morning, <business>, …", "Hi <name>, …"); a name someone
///     introduces themselves with ("this is <name> speaking", "my name is <name>", "it's <name>");
///     anything in small talk, from "how are you" to the end of its sentence ("… today?");
///   - a value the speech replaced: the old value of a correction (`CorrectionResolver`) whose final
///     value differs ("5 instead of 4:30", "4:15, not 3:30", a later "make it 4:15"); a time, day,
///     date, price or other typed value also where it was said before that change;
///   - an alternative not taken: two values of one type joined by "or" in a sentence ("Friday at
///     4:30 or Saturday at 9:45"), and one of the next four utterances says the other one and not it;
///   - a fact said again: an uncovered value, name or code counts once, on the line with the most
///     uncovered items (the later line on a tie), so a short confirmation does not repeat it.
/// - Order: by priority (times, dates and money first), then by line; at most `limit` gaps.
///
/// Pure and in memory: nothing here is stored or logged.
public enum CoverageGaps {
    public static let defaultLimit = 4

    /// The gaps of a recap.
    /// - Parameters:
    ///   - statements: the kept statements (summary sentences and key points of the output).
    ///   - transcriptLines: the lines the statements were checked against (the model's input: clock
    ///     times repaired, address terms removed), one utterance per line; gap indices index them.
    ///   - participants: names used only to address someone (`SpeakerAddressTerms`, lower-cased).
    public static func find(statements: [String], transcriptLines: [String], participants: Set<String>,
                            limit: Int = defaultLimit) -> [CoverageGap]
    {
        guard limit > 0, !transcriptLines.isEmpty else { return [] }
        let normalizer = EnglishNormalizer()
        let transcript = AnalyzedTranscript(lines: transcriptLines, normalizer: normalizer)
        let recap = RecapCoverage(statements: statements, normalizer: normalizer)
        let uncovered = GapScan(transcript: transcript, participants: participants).items().filter { !recap.covers($0) }
        // A fact said on several lines counts once: on the line with the most uncovered items, the
        // later one on a tie.
        var counts: [Int: Int] = [:]
        for item in uncovered { counts[item.line, default: 0] += 1 }
        let kept = uncovered.filter { item in
            !uncovered.contains { other in
                guard other.line != item.line, other.isSameFact(as: item) else { return false }
                let mine = counts[item.line, default: 0], theirs = counts[other.line, default: 0]
                return theirs > mine || (theirs == mine && other.line > item.line)
            }
        }
        var byLine: [Int: [GapItem]] = [:]
        for item in kept { byLine[item.line, default: []].append(item) }
        var gaps: [CoverageGap] = []
        for (line, items) in byLine {
            let kinds = CoverageGap.Kind.allCases.filter { kind in items.contains { $0.kind == kind } }
            let priority = (kinds.contains(where: \.isPrimary) ? 100 : 0) + 10 * kinds.count + min(items.count, 9)
            gaps.append(CoverageGap(line: line, kinds: kinds, priority: priority, contextLines: contextLines(forLine: line, in: transcript)))
        }
        gaps.sort { $0.priority != $1.priority ? $0.priority > $1.priority : $0.line < $1.line }
        return Array(gaps.prefix(limit))
    }

    /// The lines worth sending with line `line`: the line itself; the line before it when this one
    /// is a short answer (fewer than six words, or opening with "yes" or "no"), so that the model sees
    /// what it answers; and the line after it when this one is a yes/no question, so that the model
    /// sees the answer. Missing speech is never included. Empty for an index out of range.
    public static func contextLines(forLine line: Int, transcriptLines: [String]) -> [Int] {
        contextLines(forLine: line, in: AnalyzedTranscript(lines: transcriptLines))
    }

    static func contextLines(forLine line: Int, in transcript: AnalyzedTranscript) -> [Int] {
        let lines = transcript.lines
        guard lines.indices.contains(line) else { return [] }
        let current = lines[line]
        var result = [line]
        let words = current.tokens.count { $0.kind == .word || $0.kind == .number }
        if line > 0, !lines[line - 1].isMissingSpeechMarker, words < 6 || current.startsWithAffirmation || current.startsWithDenial {
            result.insert(line - 1, at: 0)
        }
        if current.isYesNoQuestion, line + 1 < lines.count, !lines[line + 1].isMissingSpeechMarker { result.append(line + 1) }
        return result
    }
}

// MARK: - Items

/// A code written in a line: "B12", "B 12", "6B", "room 12", "locker 6B".
struct WrittenCode: Hashable {
    /// Lower-cased, without spaces: "b12", "6b", "room12".
    let key: String
    /// Its letters, or the word before its number ("b", "room").
    let label: String
    /// Its digits ("12").
    let number: String
}

/// One uncovered thing of a line: a value, a name or a written code.
struct GapItem {
    let kind: CoverageGap.Kind
    let line: Int
    let value: NormalizedValue?
    /// A name's words, lower-cased.
    let words: [String]
    let code: WrittenCode?

    /// Both say the same: compatible values, the same code, or names with a word in common.
    func isSameFact(as other: GapItem) -> Bool {
        guard kind == other.kind else { return false }
        if let value, let theirs = other.value { return value.isCompatible(with: theirs) }
        if let code, let theirs = other.code { return code.key == theirs.key }
        let mine = GapScan.specificWords(words), theirs = GapScan.specificWords(other.words)
        return !mine.isEmpty && !Set(mine).isDisjoint(with: theirs)
    }
}

/// What the kept statements say.
struct RecapCoverage {
    let values: [NormalizedValue]
    let vocabulary: Set<String>
    let soundKeys: Set<String>
    let codes: Set<String>

    init(statements: [String], normalizer: EnglishNormalizer) {
        var values: [NormalizedValue] = []
        var vocabulary: Set<String> = []
        var soundKeys: Set<String> = []
        var codes: Set<String> = []
        for statement in statements {
            let text = AnalyzedText(statement, normalizer: normalizer, isSpeech: true)
            values += text.values
            vocabulary.formUnion(text.vocabulary)
            for token in text.tokens where token.kind == .word && token.isCapitalized && token.original.count >= 4 {
                let key = Lexicon.phoneticKey(token.original)
                if key.count >= 3 { soundKeys.insert(key) }
            }
            codes.formUnion(GapScan.writtenCodes(in: text.tokens).map { $0.code.key })
        }
        self.values = values
        self.vocabulary = vocabulary
        self.soundKeys = soundKeys
        self.codes = codes
    }

    func covers(_ item: GapItem) -> Bool {
        if let value = item.value { return values.contains { $0.isCompatible(with: value) } }
        if let code = item.code {
            if codes.contains(code.key) { return true }
            guard vocabulary.contains(code.label), let number = Int(code.number) else { return false }
            let said = NormalizedValue(readings: [.number(number * 100), .digits(code.number)], tokenRange: 0 ..< 0)
            return values.contains { $0.isCompatible(with: said) }
        }
        let words = GapScan.specificWords(item.words)
        return (words.isEmpty ? item.words : words).contains { word in
            if vocabulary.contains(word) { return true }
            let key = Lexicon.phoneticKey(word)
            return word.count >= 4 && key.count >= 3 && soundKeys.contains(key)
        }
    }
}

/// The items of the transcript lines, before coverage.
struct GapScan {
    struct Sentence {
        let range: Range<Int>
        let isQuestion: Bool
    }

    let transcript: AnalyzedTranscript
    let participants: Set<String>
    let corrections: [Correction]
    /// The final value of each correction (same order).
    let finals: [NormalizedValue]
    /// Names said inside a sentence somewhere: one of them opening a sentence is a name too.
    let knownNames: Set<String>

    init(transcript: AnalyzedTranscript, participants: Set<String>) {
        self.transcript = transcript
        let names = Set(participants.map { $0.lowercased() })
        self.participants = names
        let resolver = CorrectionResolver(lookback: PostprocessingConfiguration.standard.correctionLookback)
        let found = resolver.corrections(in: transcript)
        corrections = found
        finals = found.map { resolver.finalValue(of: $0, in: found) }
        var known: Set<String> = []
        for line in transcript.lines where !line.isMissingSpeechMarker {
            let valueTokens = Self.valueTokens(of: line)
            for index in line.tokens.indices where !line.tokens[index].startsSentence && !valueTokens.contains(index) {
                if let name = Self.nameWord(at: index, in: line.tokens, participants: names) { known.insert(name) }
            }
        }
        knownNames = known
    }

    // MARK: Closed lists (lower-cased)

    /// Words that open a greeting ("Hi <name>, …", "Thanks, <name>.").
    static let greetingWords: Set<String> = [
        "hi", "hello", "hey", "hiya", "howdy", "morning", "afternoon", "evening", "bye", "goodbye", "goodnight", "thanks",
        "cheers", "welcome", "congratulations", "congrats",
    ]
    /// Two-word greetings: the first word and the words that may follow it.
    static let greetingPairs: [String: Set<String>] = [
        "good": ["morning", "afternoon", "evening", "night", "day", "bye"], "thank": ["you"], "see": ["you"],
    ]
    /// Small talk: from one of these to the end of its sentence nothing is a fact ("how are you today?").
    static let smallTalk: [[String]] = [
        ["how", "are", "you"], ["how", "have", "you", "been"], ["how", "is", "it", "going"], ["how's", "it", "going"],
        ["how", "was", "your", "weekend"], ["how", "was", "your", "day"],
    ]
    /// Words before a number that make it a code ("room 12", "platform 4").
    static let codeWords: Set<String> = [
        "room", "gate", "platform", "flight", "bus", "route", "track", "terminal", "seat", "row", "level", "floor",
        "apartment", "apt", "suite", "unit", "locker", "aisle", "lane", "exit", "ward", "bay", "pier", "dock", "booth",
        "counter", "desk", "table", "extension", "ext", "code", "ticket", "reference", "ref", "number",
    ]
    /// Parts of a name that say what kind of place it is, not which one ("Elm Street").
    static let genericNameWords: Set<String> = [
        "street", "st", "road", "rd", "avenue", "ave", "lane", "drive", "boulevard", "way", "hall", "station", "square",
        "park", "place", "court", "center", "centre",
    ]
    /// Capital letters that are no code: "I", "A" and common abbreviations ("PM", "OK", "TV").
    static let notCodeLetters: Set<String> = Lexicon.knownAbbreviations.union(["i", "a"])
    /// Words that say a value said before was changed ("it's Thursday now, not Wednesday", "Friday
    /// instead", "the cut moved"). "no" and "wait" count only as interjections (`interjectionCues`).
    static let changeCues: Set<String> = [
        "sorry", "actually", "instead", "rather", "moved", "move", "changed", "change", "switched", "rescheduled", "postponed",
        "now", "not",
    ]
    static let interjectionCues: Set<String> = ["no", "wait"]
    /// Words after which the next value of the same line replaces the one before it.
    static let forwardCues: Set<String> = ["no", "wait", "sorry", "actually"]
    /// Kinds of value whose old value is excluded wherever it was said before the change.
    static let typedKinds: Set<ValueKind> = [.time, .date, .ordinal, .weekday, .month, .money, .percent, .duration, .relativeDay]

    // MARK: Items

    func items() -> [GapItem] {
        var result: [GapItem] = []
        for (index, line) in transcript.lines.enumerated() where !line.isMissingSpeechMarker && !line.tokens.isEmpty {
            // A question, or the half of one the recognizer split off, is never a gap.
            guard !Self.endsWithQuestion(line.tokens), !isQuestionHalf(index) else { continue }
            let tokens = line.tokens
            let sentences = Self.sentences(in: tokens)
            // Small talk and a question inside the line say nothing settled.
            var skipped = Self.smallTalkTokens(in: tokens, sentences: sentences)
            for sentence in sentences where sentence.isQuestion { skipped.formUnion(sentence.range) }
            let greeting = Self.greetingTokens(in: tokens, sentences: sentences).union(skipped)
            var codeTokens: Set<Int> = []
            for found in Self.writtenCodes(in: tokens) {
                codeTokens.formUnion(found.tokens)
                if !greeting.contains(found.tokens.lowerBound) {
                    result.append(GapItem(kind: .code, line: index, value: nil, words: [], code: found.code))
                }
            }
            for value in line.values {
                guard !value.tokenRange.contains(where: codeTokens.contains), !skipped.contains(value.tokenRange.lowerBound),
                      let kind = Self.kind(of: value, in: tokens),
                      !isReplaced(value, line: index), !isChangedLater(value, line: index),
                      !isAlternativeNotTaken(value, line: index, sentences: sentences)
                else { continue }
                result.append(GapItem(kind: kind, line: index, value: value, words: [], code: nil))
            }
            let excluded = greeting.union(codeTokens).union(Self.valueTokens(of: line))
            for words in nameGroups(in: tokens, excluding: excluded) {
                result.append(GapItem(kind: .name, line: index, value: nil, words: words, code: nil))
            }
        }
        return result
    }

    /// The kind of a value; nil for one that is none of them (a venue phrase).
    static func kind(of value: NormalizedValue, in tokens: [NormalizedToken]) -> CoverageGap.Kind? {
        let kinds = value.kinds
        if kinds.contains(.money) { return .money }
        if kinds.contains(.time) { return .time }
        if !kinds.isDisjoint(with: [.date, .weekday, .month, .relativeDay]) { return .date }
        if kinds.contains(.ordinal) { return isDayOfMonth(value, in: tokens) ? .date : .quantity }
        if kinds.contains(.digits) { return .code }
        if !kinds.isDisjoint(with: [.number, .percent, .duration]) { return .quantity }
        return nil
    }

    /// An ordinal is a day of the month unless a noun follows it ("the 3rd floor", "the 2nd interview").
    static func isDayOfMonth(_ value: NormalizedValue, in tokens: [NormalizedToken]) -> Bool {
        let end = value.tokenRange.upperBound
        guard end < tokens.count, tokens[end].kind == .word else { return true }
        let next = tokens[end].text
        return Lexicon.stopWords.contains(next) || EnglishNormalizer.weekdays[next] != nil || EnglishNormalizer.months[next] != nil
    }

    static func valueTokens(of line: AnalyzedText) -> Set<Int> {
        var result: Set<Int> = []
        for value in line.values { result.formUnion(value.tokenRange.clamped(to: 0 ..< line.tokens.count)) }
        return result
    }

    // MARK: Values the speech replaced, denied or did not take

    /// The value is the old value of a correction whose final value differs; a typed one also where
    /// it was said before that change.
    func isReplaced(_ value: NormalizedValue, line: Int) -> Bool {
        for (correction, final) in zip(corrections, finals) {
            guard let old = correction.oldValue, let oldLine = correction.oldLine, !final.isCompatible(with: old) else { continue }
            if oldLine == line, old.tokenRange == value.tokenRange { return true }
            if !old.kinds.isDisjoint(with: Self.typedKinds), line <= correction.newLine, value.isCompatible(with: old),
               !value.isCompatible(with: final)
            {
                return true
            }
        }
        return false
    }

    /// Another value of the same type said after this one with a word of change: later in its own
    /// line after "no", "wait", "sorry" or "actually" ("Let's say five. No, actually, four thirty."),
    /// or in one of the next four lines, from the first one with a word of change on ("Oh wait, no,
    /// sorry, from the 13th.", "Could it be Friday instead?", "Thursday at noon, actually.").
    func isChangedLater(_ value: NormalizedValue, line: Int) -> Bool {
        let lines = transcript.lines
        let own = lines[line].tokens
        if value.tokenRange.upperBound < own.count,
           let cue = (value.tokenRange.upperBound ..< own.count).first(where: { Self.isChangeCue(at: $0, in: own, sameLine: true) }),
           lines[line].values.contains(where: { $0.tokenRange.lowerBound > cue && Self.replaces($0, value) })
        {
            return true
        }
        let window = (line + 1) ..< min(lines.count, line + 5)
        guard let cueLine = window.first(where: { index in
            lines[index].tokens.indices.contains { Self.isChangeCue(at: $0, in: lines[index].tokens, sameLine: false) }
        }) else { return false }
        return (cueLine ..< window.upperBound).contains { index in lines[index].values.contains { Self.replaces($0, value) } }
    }

    /// `later` can take `earlier`'s place: another value of the same type; or a clock time after a
    /// bare number that can be its hour ("say five … four thirty", "is a 10 … at noon").
    static func replaces(_ later: NormalizedValue, _ earlier: NormalizedValue) -> Bool {
        guard !later.isCompatible(with: earlier) else { return false }
        if later.sharesKind(with: earlier) { return true }
        guard later.kinds.contains(.time), earlier.readings.count == 1, case let .number(amount) = earlier.readings[0] else { return false }
        return amount % 100 == 0 && (1 ... 12).contains(amount / 100)
    }

    /// A word of change at `index`. "no" and "wait" only as interjections (before a mark, another
    /// such word, or at the end: "no more than two" is none). In the same line as the value, only
    /// "no", "wait", "sorry" and "actually": the value after them replaces the one before ("5
    /// instead of 4:30" keeps the 5, and the correction resolver drops the 4:30).
    static func isChangeCue(at index: Int, in tokens: [NormalizedToken], sameLine: Bool) -> Bool {
        let token = tokens[index]
        guard token.kind == .word else { return false }
        if interjectionCues.contains(token.text) {
            guard index + 1 < tokens.count else { return true }
            let next = tokens[index + 1]
            return next.kind == .punctuation || (next.kind == .word && forwardCues.contains(next.text))
        }
        return (sameLine ? forwardCues : changeCues).contains(token.text)
    }

    /// The last mark of the line (after closing quotes and brackets) is "?".
    static func endsWithQuestion(_ tokens: [NormalizedToken]) -> Bool {
        guard let last = tokens.last(where: { !($0.kind == .punctuation && ["\"", ")", "]"].contains($0.text)) }) else { return false }
        return last.kind == .punctuation && last.text == "?"
    }

    /// The second half of a question the recognizer split off ("Shall I book it?" | "Leaving on the
    /// 20th." | "Yes, …"): the line before ends with "?", this one opens with no answer word, and the
    /// next one does.
    func isQuestionHalf(_ index: Int) -> Bool {
        let lines = transcript.lines
        guard index > 0, index + 1 < lines.count, !lines[index - 1].isMissingSpeechMarker, !lines[index + 1].isMissingSpeechMarker,
              Self.endsWithQuestion(lines[index - 1].tokens)
        else { return false }
        let line = lines[index], next = lines[index + 1]
        return !line.startsWithAffirmation && !line.startsWithDenial && (next.startsWithAffirmation || next.startsWithDenial)
    }

    /// "Friday at 4:30 or Saturday at 9:45", and one of the next four utterances says the other
    /// alternative and not this one.
    func isAlternativeNotTaken(_ value: NormalizedValue, line: Int, sentences: [Sentence]) -> Bool {
        let lines = transcript.lines
        let text = lines[line]
        guard let sentence = sentences.first(where: { $0.range.contains(value.tokenRange.lowerBound) }) else { return false }
        for other in text.values where other.tokenRange != value.tokenRange && sentence.range.contains(other.tokenRange.lowerBound)
            && other.sharesKind(with: value) && !other.isCompatible(with: value)
        {
            let low = min(value.tokenRange.upperBound, other.tokenRange.upperBound)
            let high = max(value.tokenRange.lowerBound, other.tokenRange.lowerBound)
            guard low <= high, high - low <= 8, high <= text.tokens.count,
                  text.tokens[low ..< high].contains(where: { $0.kind == .word && $0.text == "or" })
            else { continue }
            let takesOther = ((line + 1) ..< min(lines.count, line + 5)).contains { index in
                let said = lines[index].values
                return said.contains { $0.isCompatible(with: other) } && !said.contains { $0.isCompatible(with: value) }
            }
            if takesOther { return true }
        }
        return false
    }

    // MARK: Sentences and greetings

    /// The sentences of a line's tokens. A period after a title or an initial ends none.
    static func sentences(in tokens: [NormalizedToken]) -> [Sentence] {
        var result: [Sentence] = []
        var start = 0
        for index in tokens.indices where tokens[index].kind == .punctuation && [".", "!", "?"].contains(tokens[index].text) {
            if tokens[index].text == ".", index > 0, tokens[index - 1].kind == .word,
               Lexicon.titles.contains(tokens[index - 1].text) || tokens[index - 1].text.count == 1
            {
                continue
            }
            result.append(sentence(start ..< index + 1, in: tokens))
            start = index + 1
        }
        if start < tokens.count { result.append(sentence(start ..< tokens.count, in: tokens)) }
        return result
    }

    /// A question ends with "?" or opens with a question word ("is", "can", "do" …; not "do not …").
    private static func sentence(_ range: Range<Int>, in tokens: [NormalizedToken]) -> Sentence {
        let words = range.filter { tokens[$0].kind == .word }.map { tokens[$0].text }
        let start = words.firstIndex { !Lexicon.leadingFillers.contains($0) }
        let first = start.map { words[$0] } ?? ""
        let second = start.flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil } ?? ""
        let endsWithQuestionMark = range.last.map { tokens[$0].kind == .punctuation && tokens[$0].text == "?" } ?? false
        let opens = Lexicon.questionOpeners.contains(first) && !(["do", "does", "did"].contains(first) && second == "not")
        return Sentence(range: range, isQuestion: endsWithQuestionMark || opens)
    }

    /// The tokens of a greeting that opens a sentence and of the names, titles and commas right after
    /// it ("Good morning, Harbor Vet Clinic,", "Hi Raj,", "Thanks, Mr. Ito."). Nothing else.
    static func greetingTokens(in tokens: [NormalizedToken], sentences: [Sentence]) -> Set<Int> {
        var result: Set<Int> = []
        for sentence in sentences {
            let end = sentence.range.upperBound
            var position = sentence.range.lowerBound
            // Fillers first ("Oh, hi …"); "hey" is a filler and a greeting.
            while position < end, (tokens[position].kind == .word && Lexicon.leadingFillers.contains(tokens[position].text)
                && !greetingWords.contains(tokens[position].text)) || (tokens[position].kind == .punctuation && tokens[position].text == ",")
            {
                position += 1
            }
            guard position < end, tokens[position].kind == .word else { continue }
            let first = tokens[position].text
            let next = position + 1 < end && tokens[position + 1].kind == .word ? tokens[position + 1].text : ""
            var reach: Int
            if greetingWords.contains(first) {
                reach = position + 1
            } else if let seconds = greetingPairs[first], seconds.contains(next) {
                reach = position + 2
            } else {
                continue
            }
            while reach < end {
                let token = tokens[reach]
                let isNamePart = token.kind == .word && (token.isCapitalized || Lexicon.titles.contains(token.text))
                let isTitlePeriod = token.kind == .punctuation && token.text == "." && Lexicon.titles.contains(tokens[reach - 1].text)
                guard isNamePart || isTitlePeriod || (token.kind == .punctuation && token.text == ",") else { break }
                reach += 1
            }
            result.formUnion(sentence.range.lowerBound ..< reach)
        }
        return result
    }

    /// The tokens from a small-talk phrase to the end of its sentence ("… how are you today?").
    static func smallTalkTokens(in tokens: [NormalizedToken], sentences: [Sentence]) -> Set<Int> {
        var result: Set<Int> = []
        for sentence in sentences {
            let indices = sentence.range.filter { tokens[$0].kind == .word }
            let words = indices.map { tokens[$0].text }
            for phrase in smallTalk where words.count >= phrase.count {
                if let start = (0 ... words.count - phrase.count).first(where: { Array(words[$0 ..< $0 + phrase.count]) == phrase }) {
                    result.formUnion(indices[start] ..< sentence.range.upperBound)
                }
            }
        }
        return result
    }

    // MARK: Names

    /// The word at `index` as a name (lower-cased, without "'s"), whatever its place in the sentence;
    /// nil for a stop word, title, day, month, greeting, kinship or role word, abbreviation, code word
    /// or participant.
    static func nameWord(at index: Int, in tokens: [NormalizedToken], participants: Set<String>) -> String? {
        let token = tokens[index]
        guard token.kind == .word, token.isCapitalized, token.original.count > 1 else { return nil }
        let lowered = token.original.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let plain = lowered.hasSuffix("'s") ? String(lowered.dropLast(2)) : lowered
        guard plain.count > 1, plain.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }) else { return nil }
        if Lexicon.stopWords.contains(lowered) || Lexicon.stopWords.contains(plain) || Lexicon.titles.contains(plain) { return nil }
        if EnglishNormalizer.weekdays[plain] != nil || EnglishNormalizer.months[plain] != nil { return nil }
        if SpeakerWords.notNames.contains(plain) || Lexicon.knownAbbreviations.contains(plain) || codeWords.contains(plain) { return nil }
        return participants.contains(plain) ? nil : plain
    }

    /// Runs of name words (a word that opens a sentence only when it is said as a name elsewhere),
    /// without the ones someone introduces themselves with.
    func nameGroups(in tokens: [NormalizedToken], excluding excluded: Set<Int>) -> [[String]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in tokens.indices {
            let name = excluded.contains(index) ? nil : Self.nameWord(at: index, in: tokens, participants: participants)
            guard let name, !tokens[index].startsSentence || knownNames.contains(name) else {
                if !current.isEmpty { groups.append(current) }
                current = []
                continue
            }
            if let last = current.last, last + 1 != index {
                groups.append(current)
                current = []
            }
            current.append(index)
        }
        if !current.isEmpty { groups.append(current) }
        return groups.filter { !Self.isSelfIntroduction($0, in: tokens) }.map { group in
            group.compactMap { Self.nameWord(at: $0, in: tokens, participants: participants) }
        }
    }

    /// "This is <name> speaking", "my name is <name>", "it's <name>", "I'm <name>", "<name> here".
    static func isSelfIntroduction(_ group: [Int], in tokens: [NormalizedToken]) -> Bool {
        guard let first = group.first, let last = group.last else { return false }
        if tokens[last].original.lowercased().hasSuffix("'s") { return false }
        if last + 1 < tokens.count, tokens[last + 1].kind == .word, ["speaking", "here"].contains(tokens[last + 1].text) { return true }
        var before: [String] = []
        var position = first - 1
        while position >= 0, before.count < 3, tokens[position].kind == .word {
            before.insert(tokens[position].original.lowercased().replacingOccurrences(of: "\u{2019}", with: "'"), at: 0)
            position -= 1
        }
        return before.suffix(2) == ["this", "is"] || before.suffix(3) == ["my", "name", "is"] || before.last == "it's"
            || before.last == "i'm"
    }

    /// The words of a name that say which one it is (all of them when each is generic).
    static func specificWords(_ words: [String]) -> [String] {
        words.filter { !genericNameWords.contains($0) }
    }

    // MARK: Codes

    /// The codes of a line's tokens: "room 12", "room B 12", "locker 6B", "B12", "B 12", "6B".
    static func writtenCodes(in tokens: [NormalizedToken]) -> [(tokens: Range<Int>, code: WrittenCode)] {
        var result: [(tokens: Range<Int>, code: WrittenCode)] = []
        var index = 0
        while index < tokens.count {
            if tokens[index].kind == .word, codeWords.contains(tokens[index].text) {
                if let letters = codeLetters(tokens, index + 1, maximum: 3), let number = codeNumber(tokens, index + 2) {
                    result.append((index ..< index + 3, WrittenCode(key: letters + number, label: letters, number: number)))
                    index += 3
                    continue
                }
                if let number = codeNumber(tokens, index + 1) {
                    if let letters = codeLetters(tokens, index + 2, maximum: 2) {
                        result.append((index ..< index + 3, WrittenCode(key: number + letters, label: letters, number: number)))
                        index += 3
                    } else {
                        let word = tokens[index].text
                        result.append((index ..< index + 2, WrittenCode(key: word + number, label: word, number: number)))
                        index += 2
                    }
                    continue
                }
            }
            if let letters = codeLetters(tokens, index, maximum: 3), let number = codeNumber(tokens, index + 1) {
                result.append((index ..< index + 2, WrittenCode(key: letters + number, label: letters, number: number)))
                index += 2
                continue
            }
            if let number = codeNumber(tokens, index), let letters = codeLetters(tokens, index + 1, maximum: 2) {
                result.append((index ..< index + 2, WrittenCode(key: number + letters, label: letters, number: number)))
                index += 2
                continue
            }
            index += 1
        }
        return result
    }

    /// One to `maximum` capital letters written as a word ("B", "BR"), lower-cased; not "I", "A" or
    /// a common abbreviation.
    private static func codeLetters(_ tokens: [NormalizedToken], _ index: Int, maximum: Int) -> String? {
        guard index < tokens.count, tokens[index].kind == .word else { return nil }
        let written = tokens[index].original
        guard (1 ... maximum).contains(written.count), written.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        let lowered = written.lowercased()
        return notCodeLetters.contains(lowered) ? nil : lowered
    }

    /// One to four plain digits ("12", "772").
    private static func codeNumber(_ tokens: [NormalizedToken], _ index: Int) -> String? {
        guard index < tokens.count, tokens[index].kind == .number else { return nil }
        let written = tokens[index].original
        guard (1 ... 4).contains(written.count), written.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return written
    }
}
