import Foundation

/// Window 10: a spoken clock time as the speech recognizer writes it, repaired before the
/// transcript reaches the summarizer and the grounding checks.
///
/// The recognizer writes "eight fifteen" as "815" and "two thirty" as "230" (synthetic Mac
/// evidence, `results/window10_summary_attribution/`). A model then shows "815" or guesses
/// "23:00", and the grounder, correctly, removes the guess with the facts around it. Written as
/// "8:15" and "2:30", the model and the checks read the same time.
///
/// Fail closed: a bare number becomes H:MM only when every condition below holds; otherwise the
/// text is unchanged. Nothing but a colon is ever inserted (never "a.m." or "p.m."), every other
/// character stays as it was, lines are repaired independently, and a second pass changes nothing.
/// - Value: three digits H MM (H 1–9) or four digits HH MM (HH 10–12), MM 01–59. The recognizer
///   writes a whole hour as "8" or "8:00", so "800" and "1200" are counts and stay.
/// - Form: the number stands alone: no "$", "%", ordinal ending, letter, or ".", ",", ":", "-",
///   "/" inside it; at most one of ". , ! ? ;" right after it.
/// - Before it: "at", "by", "until", "till", "before", "after" or "since"; "about" or "around"
///   only after one of those ("by around 430") or with a time word after the number ("around 630
///   tomorrow"); "from X to Y" and "between X and Y" only as a whole range in which both qualify.
/// - After it: the end of the line, punctuation, "a.m."/"p.m."/"o'clock", a time word ("tonight",
///   "Monday", "sharp", "this morning", "in the evening", "on Friday") or one of "before",
///   "after", "so", "and", "or", "but", "for", "at", "then", "the". A bare "in" or "on" is not
///   enough ("at 214 on the second floor" is a room).
/// - No sign of a count, price or code: no quantity word right before the preposition ("grew
///   by", "priced at", "of about"), no bare number right before it ("12 by 150"), no number in
///   the next two words ("at 815 and 930"), and the same digits not used another way in the line
///   ("room 214 … at 214").
///
/// Only English words trigger it, so other languages pass unchanged. Pure and in memory: nothing
/// here is stored or logged.
public enum RecognizedClockTimeRepair {
    /// `text` with each qualifying clock time written as H:MM; every other character unchanged.
    public static func repaired(_ text: String) -> String {
        guard text.contains(where: isDigit) else { return text }
        let repairs = ClockTimeScan(text: text).repairs().sorted { $0.digits.lowerBound < $1.digits.lowerBound }
        guard !repairs.isEmpty else { return text }
        var result = ""
        var cursor = text.startIndex
        for clock in repairs {
            result.append(contentsOf: text[cursor ..< clock.digits.lowerBound])
            result.append(clock.written)
            cursor = clock.digits.upperBound
        }
        result.append(contentsOf: text[cursor...])
        return result
    }

    // MARK: Closed word lists (lower-cased)

    /// Prepositions that may stand right before a clock time. A subset of
    /// `EnglishNormalizer.timePrepositions`, so the grounder reads the result as a time too.
    static let prepositions: Set<String> = ["at", "by", "until", "till", "before", "after", "since"]
    /// Hedges are said with counts as often as with times ("about 150"): they need more evidence.
    static let hedges: Set<String> = ["about", "around"]
    /// Range openers and the words that may join the two ends.
    static let ranges: [String: Set<String>] = ["from": ["to", "until", "till"], "between": ["and"]]
    static let meridiems: Set<String> = ["am", "pm", "a.m", "p.m", "o'clock", "oclock"]
    static let timeWords: Set<String> = ["today", "tonight", "tomorrow", "morning", "afternoon", "evening", "sharp"]
    static let partsOfDay: Set<String> = ["morning", "afternoon", "evening"]
    /// Words that may follow a time without being part of something else.
    static let followers: Set<String> = ["before", "after", "so", "and", "or", "but", "for", "at", "then", "the"]
    /// Words right before the preposition that make the number a count, a margin or a price.
    static let quantityWords: Set<String> = [
        "of", "grew", "grow", "grows", "grown", "rose", "rise", "rises", "risen", "fell", "fall", "falls", "dropped", "drop",
        "drops", "increased", "increase", "increases", "decreased", "decrease", "decreases", "reduced", "reduce", "raised",
        "raise", "lowered", "cut", "cuts", "jumped", "climbed", "won", "win", "wins", "lost", "lose", "beat", "priced",
        "valued", "sold", "cost", "costs", "capped", "peaked", "totaled", "totalled", "ranked", "rated", "weighs", "weighed",
        "measured", "counted", "count", "scored", "numbered", "multiplied", "divided",
    ]
    /// Marks that may follow the number directly ("at 815,").
    static let closingMarks: Set<Character> = [".", ",", "!", "?", ";"]

    static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }
}

/// One pass over a text: its whitespace-separated chunks, each with its line, and the checks.
private struct ClockTimeScan {
    private typealias Lists = RecognizedClockTimeRepair

    struct Clock {
        /// The digits only, in the scanned text (a closing mark after them is not included).
        let digits: Range<String.Index>
        let hour: Int
        let minute: Int
        let mark: Character?

        var written: String { "\(hour):" + (minute < 10 ? "0" : "") + "\(minute)" }
    }

    private struct Chunk {
        let range: Range<String.Index>
        let line: Int
    }

    private let text: String
    private let chunks: [Chunk]

    init(text: String) {
        self.text = text
        var chunks: [Chunk] = []
        var line = 0
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character.isWhitespace {
                if let begin = start { chunks.append(Chunk(range: begin ..< index, line: line)) }
                start = nil
                if character.isNewline { line += 1 }
            } else if start == nil {
                start = index
            }
            index = text.index(after: index)
        }
        if let begin = start { chunks.append(Chunk(range: begin ..< text.endIndex, line: line)) }
        self.chunks = chunks
    }

    /// Every qualifying clock time (both ends of a range, or neither), after the doubt checks.
    func repairs() -> [Clock] {
        var found: [Int: Clock] = [:]
        var partner: [Int: Int] = [:]
        for index in chunks.indices where found[index] == nil {
            guard let time = clock(at: index), let previous = exact(index, -1) else { continue }
            if let joiners = Lists.ranges[previous] {
                guard time.mark == nil, noQuantityContext(beforeWordAt: index - 1),
                      let joiner = exact(index, 1), joiners.contains(joiner),
                      chunk(index, 2) != nil, let end = clock(at: index + 2), endsTime(at: index + 2, end)
                else { continue }
                found[index] = time
                found[index + 2] = end
                partner[index] = index + 2
                partner[index + 2] = index
            } else if Lists.prepositions.contains(previous) {
                if noQuantityContext(beforeWordAt: index - 1), endsTime(at: index, time) { found[index] = time }
            } else if Lists.hedges.contains(previous) {
                // "by around 430" is a time; a bare "around 150" needs a time word after it.
                let anchored = exact(index, -2).map(Lists.prepositions.contains) ?? false
                let qualifies = anchored
                    ? noQuantityContext(beforeWordAt: index - 2) && endsTime(at: index, time)
                    : noQuantityContext(beforeWordAt: index - 1) && endsTime(at: index, time) && timeWordFollows(index, time)
                if qualifies { found[index] = time }
            }
        }
        // The same digits used another way in the line put the reading in doubt ("room 214 … at 214").
        var changed = true
        while changed {
            changed = false
            for (index, time) in found where found[index] != nil {
                let digits = text[time.digits]
                let usedOtherwise = chunks.indices.contains { other in
                    other != index && found[other] == nil && chunks[other].line == chunks[index].line
                        && text[chunks[other].range].split(whereSeparator: { !Lists.isDigit($0) }).contains(digits)
                }
                guard usedOtherwise else { continue }
                found[index] = nil
                if let other = partner[index] { found[other] = nil }
                changed = true
            }
        }
        return Array(found.values)
    }

    // MARK: Checks

    /// The chunk at `index` as a clock time: 3 or 4 ASCII digits, a valid hour and minute, and at
    /// most one closing mark after them.
    private func clock(at index: Int) -> Clock? {
        var body = text[chunks[index].range]
        var mark: Character?
        if let last = body.last, Lists.closingMarks.contains(last) {
            mark = last
            body = body.dropLast()
        }
        guard (3 ... 4).contains(body.count), body.allSatisfy(Lists.isDigit) else { return nil }
        let digits = body.compactMap(\.wholeNumberValue)
        let hour = digits.count == 3 ? digits[0] : digits[0] * 10 + digits[1]
        let minute = digits[digits.count - 2] * 10 + digits[digits.count - 1]
        let validHour = digits.count == 3 ? (1 ... 9).contains(hour) : (10 ... 12).contains(hour)
        guard validHour, (1 ... 59).contains(minute) else { return nil }
        return Clock(digits: body.startIndex ..< body.endIndex, hour: hour, minute: minute, mark: mark)
    }

    /// The word before the preposition at `position` is neither a quantity word ("grew by",
    /// "priced at") nor a bare number ("12 by 150", "from 1200 until 230").
    private func noQuantityContext(beforeWordAt position: Int) -> Bool {
        guard let previous = chunk(position, -1) else { return true }
        var body = previous
        if let last = body.last, Lists.closingMarks.contains(last) { body = body.dropLast() }
        if !body.isEmpty, body.allSatisfy(Lists.isDigit) { return false }
        return !Lists.quantityWords.contains(loose(position, -1) ?? "")
    }

    /// What follows the number at `index` ends a time and starts no other number.
    private func endsTime(at index: Int, _ clock: Clock) -> Bool {
        if let mark = clock.mark {
            // ". ! ? ;" end the clause; after a comma no list of numbers may follow ("815, 845").
            return mark != "," || !numberFollows(index, from: 1)
        }
        guard let next = chunk(index, 1) else { return true }
        if next.allSatisfy(Lists.closingMarks.contains) { return !numberFollows(index, from: 2) }
        if timeWordFollows(index, clock) { return true }
        guard let word = loose(index, 1), Lists.followers.contains(word) else { return false }
        // "at 815 and 930", "by 230 for 3 …": more than one time, or a count.
        return !numberFollows(index, from: 2)
    }

    /// A time word right after the number: "p.m.", "o'clock", "tonight", "Monday", "sharp",
    /// "this morning", "this Friday", "in the evening", "on Friday".
    private func timeWordFollows(_ index: Int, _ clock: Clock) -> Bool {
        guard clock.mark == nil, let first = loose(index, 1) else { return false }
        if Lists.meridiems.contains(first) || Lists.timeWords.contains(first) || EnglishNormalizer.weekdays[first] != nil { return true }
        let second = loose(index, 2) ?? ""
        switch exact(index, 1) ?? "" {
        case "this": return Lists.partsOfDay.contains(second) || EnglishNormalizer.weekdays[second] != nil
        case "on": return EnglishNormalizer.weekdays[second] != nil
        case "in": return exact(index, 2) == "the" && Lists.partsOfDay.contains(loose(index, 3) ?? "")
        default: return false
        }
    }

    /// A number starts `offset` chunks on, or right after an "and", "or" or "to" there.
    private func numberFollows(_ index: Int, from offset: Int) -> Bool {
        if let next = chunk(index, offset), startsWithDigit(next) { return true }
        guard let joiner = exact(index, offset), ["and", "or", "to"].contains(joiner), let after = chunk(index, offset + 1) else { return false }
        return startsWithDigit(after)
    }

    private func startsWithDigit(_ chunk: Substring) -> Bool {
        chunk.drop(while: { "$€£#(".contains($0) }).first.map(Lists.isDigit) ?? false
    }

    // MARK: Neighbours (same line only)

    private func chunk(_ index: Int, _ offset: Int) -> Substring? {
        let other = index + offset
        guard chunks.indices.contains(other), chunks[other].line == chunks[index].line else { return nil }
        return text[chunks[other].range]
    }

    /// The neighbouring chunk lower-cased, exactly as written ("at", never "at,").
    private func exact(_ index: Int, _ offset: Int) -> String? { chunk(index, offset)?.lowercased() }

    /// The neighbouring chunk lower-cased without closing marks ("Monday," → "monday", "p.m." → "p.m").
    private func loose(_ index: Int, _ offset: Int) -> String? {
        guard var word = chunk(index, offset)?.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") else { return nil }
        while let last = word.last, Lists.closingMarks.contains(last) || last == ":" { word.removeLast() }
        return word
    }
}
