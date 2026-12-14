import Foundation

/// Window 10: an AM/PM that the recap put on a clock time said without one, taken out of the
/// statement.
///
/// The summarizer writes "2:00 PM" for "at two o'clock" and "5 PM" for "noon to five" (synthetic
/// Mac evidence, `results/window10_summary_attribution/`). The half of the day is a fact, and it was
/// not said: "A short meeting is at 2:00 PM in the kitchen." becomes "A short meeting is at 2:00 in
/// the kitchen." The grounder keeps such a time as `time_qualifier_added`; it still does whenever
/// this repair does not apply.
///
/// Fail closed: a meridiem goes only when every condition below holds; otherwise the statement is
/// unchanged. Nothing is ever added or replaced, and every other character stays as it was.
/// - Form: digits "H" or "H:MM" (H 1–12) with "AM"/"PM" or "a.m."/"p.m." (any case, attached or
///   after one space), or a whole hour with "in the morning", "in the afternoon", "in the evening"
///   or "at night"; the normalizer reads it as that time with that half of the day. Number words
///   ("five PM") are left as they are.
/// - Said without it: some line has the clock time without a half of the day (a whole hour also
///   as a bare number, "closes at six"), and no line has it with one ("two p.m.", "two in the
///   afternoon"; "noon" is 12 PM and "midnight" 12 AM).
/// - Not said in other words: no line that has it says "p.m.", "morning", "afternoon", "evening",
///   "night" or "tonight", or has another clock time with a half of the day ("from two to four
///   p.m.": that "p.m." is the first time's too); nor does the line before it when this line
///   answers it (that line is a question, or this one is short). "Noon" and "midnight" are times
///   of their own: "from noon to five" says nothing about five. "In the evening" and the like go
///   only when that part of the day was said nowhere.
/// - Clean edit: a whole hour only after "at", "by", "until", "from", "to", "between" … and before
///   the end, a punctuation mark or a word of a closed list ("on", "in", "and", a weekday …), so
///   that "the 5 PM deadline" never becomes "the 5 deadline"; a "p.m." that ends the statement
///   keeps its period, one before a capital is left (that period may end a sentence); and the
///   statement has the same values afterwards.
///
/// Pure and in memory: nothing here is stored or logged.
public enum UnsaidMeridiemRepair {
    /// `statement` without each half of the day that `transcript` does not carry for its clock
    /// time; every other character unchanged. The statement itself when nothing qualifies.
    public static func repaired(_ statement: String, transcript: AnalyzedTranscript,
                                normalizer: EnglishNormalizer = EnglishNormalizer()) -> String
    {
        guard statement.contains(where: isDigit) else { return statement }
        let times = clockTimes(in: statement)
        guard !times.isEmpty else { return statement }
        let values = normalizer.values(in: statement)
        // Only a time the normalizer reads with this half of the day (what the grounder checks).
        let deletions = times.filter { time in
            values.contains { $0.readings.contains(.time(time.hour, time.minute, time.meridiem)) } && isUnsaid(time, in: transcript)
        }.map(\.deletion)
        guard !deletions.isEmpty else { return statement }
        let result = EditBoundary.removing(deletions, from: statement)
        // Only halves of the day are gone: the same values, in the same order.
        let after = normalizer.values(in: result)
        guard after.count == values.count, zip(values, after).allSatisfy({ $0.isCompatible(with: $1) }) else { return statement }
        return result
    }

    /// A clock time written with its half of the day.
    struct ClockTime {
        let hour: Int
        let minute: Int
        let meridiem: Meridiem
        /// What goes: the half of the day with the space before it.
        let deletion: Range<String.Index>
        /// The part of the day when it was written in words ("evening"); nil for AM/PM.
        let partOfDay: String?
    }

    // MARK: Closed lists (lower-cased)

    /// "5 PM", "5:30pm", "5 p.m.", "5:30 A.M." (not after a letter, digit, currency sign or
    /// separator, and not before a letter, digit, dash or slash).
    static let letterPattern =
        #"(?<![\p{L}\p{N}$€£#:.,/\-–])(\d{1,2})(?::(\d{2}))?(\s?)([AaPp](?:\.\s?[Mm]\.?|[Mm]))(?![\p{L}\p{N}\-–/])"#
    /// "8 in the morning", "9 at night".
    static let phrasePattern =
        #"(?<![\p{L}\p{N}$€£#:.,/\-–])(\d{1,2})(?::(\d{2}))?(\s+(?:in\s+the\s+(morning|afternoon|evening)|at\s+(night)))(?![\p{L}\p{N}\-–/])"#
    /// Words right before a whole hour that keep it a time without its half of the day.
    static let timeContext: Set<String> = [
        "at", "by", "until", "till", "til", "before", "after", "from", "since", "between", "around", "about", "to", "and",
        "or", "through", "thru",
    ]
    /// Words that may follow a whole hour once its half of the day is gone (also a weekday or a month).
    static let followers: Set<String> = [
        "on", "in", "at", "for", "to", "with", "from", "until", "till", "by", "before", "after", "and", "or", "but", "so",
        "then", "while", "when", "because", "if", "unless", "as", "than", "instead", "the", "a", "an", "this", "that",
        "every", "each", "next", "sharp", "today", "tomorrow", "tonight", "is", "are", "was", "were", "will", "would",
        "can", "could", "should", "must", "may", "might", "has", "have", "had", "which", "where", "who", "not",
    ]
    /// Words of a line that say a half of the day without the normalizer joining it to a time.
    static let halfOfDayWords: Set<String> = [
        "pm", "morning", "mornings", "afternoon", "afternoons", "evening", "evenings", "night", "nights", "tonight", "overnight",
    ]
    /// Times with a half of the day of their own, which say nothing about another time near them.
    static let timesOfTheirOwn: Set<String> = ["noon", "midday", "midnight"]
    /// The words that say a part of the day written as a phrase.
    static let partOfDayForms: [String: Set<String>] = [
        "morning": ["morning", "mornings"], "afternoon": ["afternoon", "afternoons"],
        "evening": ["evening", "evenings", "tonight"], "night": ["night", "nights", "tonight", "overnight"],
    ]

    static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    // MARK: The statement

    /// Every clock time of `text` written with its half of the day that may be edited cleanly.
    static func clockTimes(in text: String) -> [ClockTime] {
        var found: [ClockTime] = []
        let whole = NSRange(text.startIndex..., in: text)
        if let expression = try? NSRegularExpression(pattern: letterPattern) {
            for match in expression.matches(in: text, range: whole) {
                guard let hour = Range(match.range(at: 1), in: text), let gap = Range(match.range(at: 3), in: text),
                      let marker = Range(match.range(at: 4), in: text), let letter = text[marker].first
                else { continue }
                let meridiem: Meridiem = "Aa".contains(letter) ? .am : .pm
                if let time = clockTime(in: text, hour: hour, minute: Range(match.range(at: 2), in: text),
                                        deletion: gap.lowerBound ..< marker.upperBound, meridiem: meridiem, partOfDay: nil)
                {
                    found.append(time)
                }
            }
        }
        if let expression = try? NSRegularExpression(pattern: phrasePattern, options: [.caseInsensitive]) {
            for match in expression.matches(in: text, range: whole) {
                guard let hour = Range(match.range(at: 1), in: text), let phrase = Range(match.range(at: 3), in: text) else { continue }
                let partRange: Range<String.Index>? = Range(match.range(at: 4), in: text) ?? Range(match.range(at: 5), in: text)
                guard let partRange else { continue }
                let part = text[partRange].lowercased()
                if let time = clockTime(in: text, hour: hour, minute: Range(match.range(at: 2), in: text), deletion: phrase,
                                        meridiem: part == "morning" ? .am : .pm, partOfDay: part)
                {
                    found.append(time)
                }
            }
        }
        return found
    }

    /// The match as a clock time, when its numbers are a time and taking out `deletion` leaves a
    /// clean statement; nil otherwise.
    private static func clockTime(in text: String, hour hourRange: Range<String.Index>, minute minuteRange: Range<String.Index>?,
                                  deletion: Range<String.Index>, meridiem: Meridiem, partOfDay: String?) -> ClockTime?
    {
        guard let hour = Int(text[hourRange]), (1 ... 12).contains(hour) else { return nil }
        var minute = 0
        if let minuteRange {
            guard let value = Int(text[minuteRange]), (0 ... 59).contains(value) else { return nil }
            minute = value
        }
        var removed = deletion
        // The last period of "p.m.": the statement's own at its end; before a capital it may end a
        // sentence and belong to the abbreviation at once.
        if text[deletion].last == "." {
            let rest = text[deletion.upperBound...]
            if rest.allSatisfy(\.isWhitespace) {
                removed = deletion.lowerBound ..< text.index(before: deletion.upperBound)
            } else if rest.first?.isWhitespace == true, rest.first(where: { !$0.isWhitespace })?.isUppercase == true {
                return nil
            }
        }
        // Without minutes the number reads as an hour only after a time word ("at 5") and when
        // nothing it would modify follows it ("the 5 PM deadline").
        if minuteRange == nil {
            guard let previous = EditBoundary.word(before: hourRange.lowerBound, in: text), timeContext.contains(previous),
                  EditBoundary.endsCleanly(after: removed.upperBound, in: text, followers: followers)
            else { return nil }
        }
        return ClockTime(hour: hour, minute: minute, meridiem: meridiem, deletion: removed, partOfDay: partOfDay)
    }

    // MARK: The transcript

    /// The clock time was said, never with a half of the day, and nothing near it says one.
    static func isUnsaid(_ time: ClockTime, in transcript: AnalyzedTranscript) -> Bool {
        let lines = transcript.lines
        let marked = lines.contains { line in
            line.values.contains { value in
                value.readings.contains { reading in
                    guard case let .time(hour, minute, meridiem) = reading else { return false }
                    return meridiem != nil && hour == time.hour && minute == time.minute
                }
            }
        }
        guard !marked else { return false }
        let said = lines.indices.filter { index in lines[index].values.contains { holds($0, time) } }
        guard !said.isEmpty else { return false }
        for index in said {
            if saysHalfOfDay(lines[index]) { return false }
            if index > 0, answers(lines[index], lines[index - 1]), saysHalfOfDay(lines[index - 1]) { return false }
        }
        if let part = time.partOfDay, let forms = partOfDayForms[part], lines.contains(where: { $0.containsWord(in: forms) }) {
            return false
        }
        return true
    }

    /// The value is the clock time without a half of the day, or its whole hour as a number.
    private static func holds(_ value: NormalizedValue, _ time: ClockTime) -> Bool {
        value.readings.contains { reading in
            switch reading {
            case let .time(hour, minute, meridiem): return meridiem == nil && hour == time.hour && minute == time.minute
            case let .number(amount): return time.minute == 0 && amount == time.hour * 100
            default: return false
            }
        }
    }

    /// `line` answers `previous`: a question, or a short reply ("yes, at two works").
    private static func answers(_ line: AnalyzedText, _ previous: AnalyzedText) -> Bool {
        previous.isQuestion || line.tokens.count(where: { $0.kind == .word || $0.kind == .number }) < 6
    }

    /// The line says a half of the day in a word, or has a clock time with one ("noon" and
    /// "midnight" excepted).
    private static func saysHalfOfDay(_ line: AnalyzedText) -> Bool {
        let tokens = line.tokens
        for (index, token) in tokens.enumerated() where token.kind == .word {
            if halfOfDayWords.contains(token.text) { return true }
            // An "a.m." the normalizer did not join to its number ("I am" is none).
            if token.text == "am", index > 0, tokens[index - 1].kind == .number || isNumberWord(tokens[index - 1].text) { return true }
        }
        return line.values.contains { value in
            let ownTime = value.tokenRange.clamped(to: tokens.indices).allSatisfy { timesOfTheirOwn.contains(tokens[$0].text) }
            return !ownTime && value.readings.contains { reading in
                if case let .time(_, _, meridiem) = reading { return meridiem != nil }
                return false
            }
        }
    }

    private static func isNumberWord(_ word: String) -> Bool {
        EnglishNormalizer.units[word] != nil || EnglishNormalizer.teens[word] != nil || EnglishNormalizer.tensWords[word] != nil
            || word == "oclock"
    }
}

/// Where a deletion inside a statement may start and end without breaking the sentence, shared by
/// the Window 10 repairs. Pure.
enum EditBoundary {
    /// Marks that may follow the end of a deletion directly.
    static let closingMarks: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "\"", "'", "\u{201D}", "\u{2019}"]

    /// The word right before `index`, after spaces only (lower-cased); nil at the start of the
    /// text or after anything else ("(5 PM", "–5 PM").
    static func word(before index: String.Index, in text: String) -> String? {
        var end = index
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        guard end < index else { return nil }
        var start = end
        while start > text.startIndex, text[text.index(before: start)].isLetter { start = text.index(before: start) }
        guard start < end else { return nil }
        return text[start ..< end].lowercased()
    }

    /// What follows `index` is the end, a closing mark, or (after a space) a word of `followers`,
    /// a weekday or a month.
    static func endsCleanly(after index: String.Index, in text: String, followers: Set<String>) -> Bool {
        let rest = text[index...]
        guard let next = rest.first(where: { !$0.isWhitespace }) else { return true }
        if closingMarks.contains(next) { return true }
        guard next.isLetter, rest.first?.isWhitespace == true else { return false }
        let word = rest.drop(while: \.isWhitespace).prefix(while: \.isLetter).lowercased()
        return followers.contains(word) || EnglishNormalizer.weekdays[word] != nil || EnglishNormalizer.months[word] != nil
    }

    /// `text` without the characters of `deletions` (overlapping ones once); every other character unchanged.
    static func removing(_ deletions: [Range<String.Index>], from text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        for deletion in deletions.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if deletion.lowerBound >= cursor { result.append(contentsOf: text[cursor ..< deletion.lowerBound]) }
            cursor = max(cursor, deletion.upperBound)
        }
        result.append(contentsOf: text[cursor...])
        return result
    }
}
