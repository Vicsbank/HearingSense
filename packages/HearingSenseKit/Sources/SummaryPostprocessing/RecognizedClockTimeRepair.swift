import Foundation

/// Window 10: a spoken clock time as the speech recognizer writes it, repaired before the
/// transcript reaches the summarizer and the grounding checks.
///
/// The recognizer writes "eight fifteen" as "815", "two thirty" as "230", and "eight thirty" also
/// as "8.30" (synthetic Mac evidence, `results/window10_summary_attribution/` and
/// `results/summary_benchmark_v1/`). A model then shows "815" or guesses "23:00", and the grounder,
/// correctly, removes the guess with the facts around it. Written as "8:15", "2:30" and "8:30", the
/// model and the checks read the same time.
///
/// Fail closed: a number becomes H:MM only when every condition below holds; otherwise the text is
/// unchanged. Nothing but a colon is ever written (between hour and minutes, or in place of the
/// period of "8.30"; never "a.m." or "p.m."), every other character stays as it was, lines are
/// repaired independently, and a second pass changes nothing.
/// - Value: three digits H MM (H 1–9) or four digits HH MM (HH 10–12), MM 01–59, or the same with a
///   period between hour and minutes ("8.30", "10.15"). The recognizer writes a whole hour as "8"
///   or "8:00", so "800", "1200" and "8.00" are counts or prices and stay.
/// - Form: the number stands alone: no "$", "%", ordinal ending, letter, or ",", ":", "-", "/"
///   inside it (no "." but the one of "8.30"); at most one of ". , ! ? ;" right after it. "8.30" only
///   in a line with no currency sign, no "%" and no word of price, rate or measure ("rate",
///   "costs", "dollars", "each", "kilos" …): a decimal is a price or a rate there.
/// - Before it: "at", "by", "until", "till", "before", "after" or "since"; "about" or "around"
///   only after one of those ("by around 430") or with a time word after the number ("around 630
///   tomorrow"); "from X to Y" and "between X and Y" only as a whole range in which both qualify.
///   Window 10, second round: "of" only after a day of the month that follows a weekday ("Tuesday
///   the 4th of 1015": "at" heard as "of"); and "instead of" / "rather than" only right after another
///   time with its preposition ("at 5 instead of 430", "at 715 rather than 645": each bare side is
///   repaired).
/// - After it: the end of the line, punctuation, "a.m."/"p.m."/"o'clock", a time word ("tonight",
///   "Monday", "sharp", "this morning", "in the evening", "on Friday") or one of "before",
///   "after", "so", "and", "or", "but", "for", "at", "then", "the". A bare "in" or "on" is not
///   enough ("at 214 on the second floor" is a room). Window 10, second round: right after a day
///   ("Thursday at 345", "the 6th at 345", "tomorrow by 1030") also a word of a short closed list
///   ("works", "is", "with", "if", "please" …), and then only for minutes that are a multiple of
///   five: a room or a count can have any digits, a time agreed in conversation rarely does.
/// - No sign of a count, price or code: no quantity word right before the preposition ("grew
///   by", "priced at", "of about"), no bare number right before it ("12 by 150"), no number in
///   the next two words ("at 815 and 930"), and the same digits not used another way in the line
///   ("room 214 … at 214").
///
/// Left alone on purpose: a number that opens an utterance ("815 is fine.": one utterance does not
/// say what it answers; the grounder reads such a reply both ways, `replyClockTime`), a departure
/// named by its time ("the 640 to Riverside": also a route number), and anything else.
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

    /// Window 10, second round: days other than weekdays and days of the month that may stand
    /// right before the preposition ("tomorrow at 1030").
    static let relativeDays: Set<String> = ["today", "tonight", "tomorrow"]
    /// Words that may follow a time said right after a day ("Thursday at 345 works better", "the
    /// 6th at 345 with Dr. …"). No noun: "Thursday at 345 people" stays.
    static let dayFollowers: Set<String> = [
        "works", "work", "suits", "suit", "fits", "is", "was", "will", "would", "should", "could", "can", "with", "instead",
        "rather", "if", "when", "unless", "because", "please", "sounds", "okay", "ok", "fine", "good", "great", "perfect",
    ]
    /// "instead of", "rather than": the time before them is given in place of the time after.
    static let swaps: [String: String] = ["instead": "of", "rather": "than"]
    /// A time that is already written as one may stand before "instead of" as a word too.
    static let namedTimes: Set<String> = ["noon", "midday", "midnight"]
    /// Words that make a decimal in their line a price, a rate or a measure: no "8.30" is repaired there.
    static let decimalWords: Set<String> = [
        "dollar", "dollars", "buck", "bucks", "cent", "cents", "euro", "euros", "pound", "pounds", "quid", "price", "prices",
        "priced", "pricing", "cost", "costs", "costing", "fee", "fees", "fare", "fares", "rate", "rates", "rated", "interest",
        "percent", "percentage", "per", "each", "pay", "paid", "charge", "charged", "sell", "sells", "selling", "sold",
        "sale", "score", "scored", "average", "grade", "version", "times", "points", "kilo", "kilos", "kg", "gram", "grams",
        "litre", "litres", "liter", "liters", "mile", "miles", "km", "kilometre", "kilometres", "kilometer", "kilometers",
        "metre", "metres", "meter", "meters", "degree", "degrees", "ounces", "inches", "feet",
    ]
    /// Signs that make a decimal in their line a price or a rate.
    static let decimalMarks: Set<Character> = ["$", "€", "£", "%"]

    static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    /// A day of the month written as an ordinal: "4th", "21st", "fourth", "twenty-first" (1–31).
    static func isOrdinalDay(_ word: String) -> Bool {
        if let value = EnglishNormalizer.ordinalUnits[word] ?? EnglishNormalizer.ordinalTeens[word] ?? EnglishNormalizer.ordinalTens[word] {
            return value <= 31
        }
        let parts = word.split(separator: "-")
        if parts.count == 2, let tens = EnglishNormalizer.tensWords[String(parts[0])], let unit = EnglishNormalizer.ordinalUnits[String(parts[1])] {
            return tens + unit <= 31
        }
        let digits = word.prefix(while: isDigit)
        guard (1 ... 2).contains(digits.count), let day = Int(digits), (1 ... 31).contains(day) else { return false }
        return ["st", "nd", "rd", "th"].contains(String(word.dropFirst(digits.count)))
    }

    // MARK: Window 10: a reply that names a clock time (grounding only)

    /// Words that may stand before the number of such a reply ("Yes, 815 works.").
    static let replyOpeners: Set<String> = Lexicon.leadingFillers.union(Lexicon.affirmativeAnswers)
    /// Words that may follow its number ("815 is fine", "830 works", "945 sounds good").
    static let replyFollowers: Set<String> = [
        "is", "works", "work", "suits", "sounds", "would", "will", "should", "could", "then", "please", "fine", "okay", "ok",
        "perfect", "great", "good", "sharp",
    ]

    /// Window 10: an utterance that answers with a clock time the recognizer wrote as a bare number,
    /// right after an utterance with a clock time ("… not at 7:30." — "815 is fine."). The repair
    /// leaves it (it reads one utterance at a time, and a number that opens one can be anything);
    /// the grounder reads it both ways, as it reads a spoken "eight fifteen": the number, and the time.
    ///
    /// Speech only (`AnalyzedText(isSpeech:followsClockTime:)`), and narrow: at most six words and
    /// numbers; the number opens the utterance (after fillers or a "yes" only); three or four digits,
    /// or "8.30", a valid H:MM with minutes a multiple of five; then the end, ". ! ?" or a word of
    /// `replyFollowers`; and the value has number readings only. The number reading stays.
    /// - Returns: the index of that value in `values` and its time reading; nil for any other utterance.
    static func replyClockTime(tokens: [NormalizedToken], values: [NormalizedValue]) -> (value: Int, time: ValueReading)? {
        guard tokens.count(where: { $0.kind == .word || $0.kind == .number }) <= 6 else { return nil }
        var position = 0
        while position < tokens.count {
            let token = tokens[position]
            let skippable = (token.kind == .punctuation && token.text == ",") || (token.kind == .word && replyOpeners.contains(token.text))
            guard skippable else { break }
            position += 1
        }
        guard position < tokens.count, tokens[position].kind == .number else { return nil }
        let written = tokens[position].original
        let hourDigits: Substring, minuteDigits: Substring
        if written.allSatisfy(isDigit), (3 ... 4).contains(written.count) {
            hourDigits = written.dropLast(2)
            minuteDigits = written.suffix(2)
        } else {
            let parts = written.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, (1 ... 2).contains(parts[0].count), parts[1].count == 2,
                  parts.allSatisfy({ $0.allSatisfy(isDigit) })
            else { return nil }
            hourDigits = parts[0]
            minuteDigits = parts[1]
        }
        guard let hour = Int(hourDigits), let minute = Int(minuteDigits),
              hourDigits.count == 1 ? (1 ... 9).contains(hour) : (10 ... 12).contains(hour),
              (5 ... 55).contains(minute), minute % 5 == 0
        else { return nil }
        if position + 1 < tokens.count {
            let next = tokens[position + 1]
            switch next.kind {
            case .punctuation: guard [".", "!", "?"].contains(next.text) else { return nil }
            case .word: guard replyFollowers.contains(next.text) else { return nil }
            default: return nil
            }
        }
        guard let index = values.firstIndex(where: { $0.tokenRange == position ..< position + 1 }),
              values[index].readings.allSatisfy({ $0.kind == .number })
        else { return nil }
        return (index, .time(hour, minute, nil))
    }
}

/// One pass over a text: its whitespace-separated chunks, each with its line, and the checks.
private struct ClockTimeScan {
    private typealias Lists = RecognizedClockTimeRepair

    struct Clock {
        /// The number only, in the scanned text (a closing mark after it is not included).
        let digits: Range<String.Index>
        let hour: Int
        let minute: Int
        let mark: Character?
        /// Its digits without a period ("830" for "8.30"), to find the same number used otherwise.
        let key: String

        var written: String { "\(hour):" + (minute < 10 ? "0" : "") + "\(minute)" }
    }

    private struct Chunk {
        let range: Range<String.Index>
        let line: Int
    }

    private let text: String
    private let chunks: [Chunk]
    /// Lines with a currency sign, "%" or a word of price, rate or measure: no "8.30" there.
    private let decimalLines: Set<Int>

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
        var decimalLines: Set<Int> = []
        for chunk in chunks {
            let raw = text[chunk.range]
            let word = raw.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if raw.contains(where: Lists.decimalMarks.contains) || Lists.decimalWords.contains(word) { decimalLines.insert(chunk.line) }
        }
        self.decimalLines = decimalLines
    }

    /// Every qualifying clock time (both ends of a range or a swap, or neither), after the doubt checks.
    func repairs() -> [Clock] {
        var found: [Int: Clock] = [:]
        var partner: [Int: Int] = [:]
        for index in chunks.indices where found[index] == nil {
            guard let time = clock(at: index), let previous = exact(index, -1) else { continue }
            if let joiners = Lists.ranges[previous] {
                guard time.mark == nil, noQuantityContext(beforeWordAt: index - 1),
                      let joiner = exact(index, 1), joiners.contains(joiner),
                      chunk(index, 2) != nil, let end = clock(at: index + 2), endsTime(at: index + 2, mark: end.mark)
                else { continue }
                found[index] = time
                found[index + 2] = end
                partner[index] = index + 2
                partner[index + 2] = index
            } else if Lists.prepositions.contains(previous) {
                guard noQuantityContext(beforeWordAt: index - 1) else { continue }
                if endsTime(at: index, mark: time.mark) || (followsDay(index - 1) && endsAfterDay(at: index, time)) { found[index] = time }
            } else if Lists.hedges.contains(previous) {
                // "by around 430" is a time; a bare "around 150" needs a time word after it.
                let anchored = exact(index, -2).map(Lists.prepositions.contains) ?? false
                let qualifies = anchored
                    ? noQuantityContext(beforeWordAt: index - 2) && endsTime(at: index, mark: time.mark)
                    : noQuantityContext(beforeWordAt: index - 1) && endsTime(at: index, mark: time.mark)
                    && timeWordFollows(index, mark: time.mark)
                if qualifies { found[index] = time }
            } else if previous == "of", followsWeekdayDate(index), endsTime(at: index, mark: time.mark) {
                // "Tuesday the 4th of 1015": "at" heard as "of".
                found[index] = time
            }
        }
        // "at 5 instead of 430", "at 715 rather than 645": a time given in place of another.
        for index in chunks.indices {
            guard let swap = exact(index, 0), let second = Lists.swaps[swap], exact(index, 1) == second,
                  let given = givenTime(before: index), chunk(index, 2) != nil
            else { continue }
            let replaced = index + 2
            let replacedClock = clock(at: replaced)
            guard replacedClock != nil || isWrittenTime(replaced), endsTime(at: replaced, mark: mark(at: replaced)) else { continue }
            var pair: [Int] = []
            if let bare = given.clock, found[given.index] == nil {
                found[given.index] = bare
                pair.append(given.index)
            }
            if let bare = replacedClock, found[replaced] == nil {
                found[replaced] = bare
                pair.append(replaced)
            }
            if pair.count == 2 {
                partner[pair[0]] = pair[1]
                partner[pair[1]] = pair[0]
            }
        }
        // The same digits used another way in the line put the reading in doubt ("room 214 … at 214").
        var changed = true
        while changed {
            changed = false
            for (index, time) in found where found[index] != nil {
                let written = text[time.digits]
                let usedOtherwise = chunks.indices.contains { other in
                    guard other != index, found[other] == nil, chunks[other].line == chunks[index].line else { return false }
                    let raw = text[chunks[other].range]
                    return raw.split(whereSeparator: { !Lists.isDigit($0) }).contains { $0 == time.key }
                        || (written.contains(".") && raw.contains(written))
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

    /// The chunk at `index` as a clock time: 3 or 4 ASCII digits, or "8.30" / "10.15" outside a line
    /// of prices or rates; a valid hour and minute; and at most one closing mark after it.
    private func clock(at index: Int) -> Clock? {
        var body = text[chunks[index].range]
        var mark: Character?
        if let last = body.last, Lists.closingMarks.contains(last) {
            mark = last
            body = body.dropLast()
        }
        let hourDigits: Substring
        let minuteDigits: Substring
        if body.allSatisfy(Lists.isDigit) {
            guard (3 ... 4).contains(body.count) else { return nil }
            hourDigits = body.dropLast(2)
            minuteDigits = body.suffix(2)
        } else {
            // Window 10: "8.30", "10.15": the recognizer's period between hour and minutes.
            let parts = body.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, (1 ... 2).contains(parts[0].count), parts[1].count == 2,
                  parts.allSatisfy({ $0.allSatisfy(Lists.isDigit) }), !decimalLines.contains(chunks[index].line)
            else { return nil }
            hourDigits = parts[0]
            minuteDigits = parts[1]
        }
        guard let hour = Int(hourDigits), let minute = Int(minuteDigits) else { return nil }
        let validHour = hourDigits.count == 1 ? (1 ... 9).contains(hour) : (10 ... 12).contains(hour)
        guard validHour, (1 ... 59).contains(minute) else { return nil }
        return Clock(digits: body.startIndex ..< body.endIndex, hour: hour, minute: minute, mark: mark,
                     key: String(hourDigits) + String(minuteDigits))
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

    /// What follows the number at `index` (with `mark` right after it) ends a time and starts no
    /// other number.
    private func endsTime(at index: Int, mark: Character?) -> Bool {
        if let mark {
            // ". ! ? ;" end the clause; after a comma no list of numbers may follow ("815, 845").
            return mark != "," || !numberFollows(index, from: 1)
        }
        guard let next = chunk(index, 1) else { return true }
        if next.allSatisfy(Lists.closingMarks.contains) { return !numberFollows(index, from: 2) }
        if timeWordFollows(index, mark: mark) { return true }
        guard let word = loose(index, 1), Lists.followers.contains(word) else { return false }
        // "at 815 and 930", "by 230 for 3 …": more than one time, or a count.
        return !numberFollows(index, from: 2)
    }

    /// Window 10: after a day ("Thursday at 345 works better"), a word of `dayFollowers`, for
    /// minutes that are a multiple of five, and no number after it.
    private func endsAfterDay(at index: Int, _ clock: Clock) -> Bool {
        guard clock.mark == nil, clock.minute % 5 == 0, let next = loose(index, 1), Lists.dayFollowers.contains(next) else { return false }
        return !numberFollows(index, from: 2)
    }

    /// Window 10: the word before the preposition at `position` is a day: a weekday, "today",
    /// "tomorrow", "tonight", or a day of the month ("the 6th at", "the sixth at").
    private func followsDay(_ position: Int) -> Bool {
        guard let word = loose(position, -1) else { return false }
        return EnglishNormalizer.weekdays[word] != nil || Lists.relativeDays.contains(word) || Lists.isOrdinalDay(word)
    }

    /// Window 10: "of" before the number at `index` follows a day of the month after a weekday:
    /// "Tuesday the 4th of", "Tuesday, the fourth of", "Tuesday 4th of".
    private func followsWeekdayDate(_ index: Int) -> Bool {
        guard let day = exact(index, -2), Lists.isOrdinalDay(day) else { return false }
        if let word = loose(index, -3), EnglishNormalizer.weekdays[word] != nil { return true }
        guard exact(index, -3) == "the", let word = loose(index, -4) else { return false }
        return EnglishNormalizer.weekdays[word] != nil
    }

    /// Window 10: the time given right before the swap word at `index`: a preposition, then the hour
    /// ("5", "5:30", "530", "8.30", "five", "noon"), perhaps with "p.m." or "o'clock". `clock` is set
    /// when the hour is a bare number this scan may repair. Nil when there is no such time.
    private func givenTime(before index: Int) -> (index: Int, clock: Clock?)? {
        guard let last = loose(index, -1) else { return nil }
        var hour = index - 1
        if Lists.meridiems.contains(last) {
            hour = index - 2
            guard chunk(index, -2) != nil, mark(at: hour) == nil else { return nil }
        } else if let closing = mark(at: hour), closing != "," {
            return nil
        }
        guard let preposition = exact(hour, -1), Lists.prepositions.contains(preposition), chunk(index, hour - index - 1) != nil,
              noQuantityContext(beforeWordAt: hour - 1)
        else { return nil }
        if let bare = clock(at: hour) { return (hour, bare) }
        guard isWrittenTime(hour) else { return nil }
        return (hour, nil)
    }

    /// Window 10: a time already written as one: "5", "12", "5:30", "17:45", "five", "noon".
    private func isWrittenTime(_ index: Int) -> Bool {
        guard let word = loose(index, 0), !word.isEmpty else { return false }
        if Lists.namedTimes.contains(word) { return true }
        if let value = EnglishNormalizer.units[word] ?? EnglishNormalizer.teens[word] { return (1 ... 12).contains(value) }
        if word.allSatisfy(Lists.isDigit) {
            guard !word.hasPrefix("0"), let hour = Int(word) else { return false }
            return (1 ... 12).contains(hour)
        }
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1 ... 2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(Lists.isDigit) }), let hour = Int(parts[0]), let minute = Int(parts[1])
        else { return false }
        return (0 ... 23).contains(hour) && (0 ... 59).contains(minute)
    }

    /// A time word right after the number: "p.m.", "o'clock", "tonight", "Monday", "sharp",
    /// "this morning", "this Friday", "in the evening", "on Friday".
    private func timeWordFollows(_ index: Int, mark: Character?) -> Bool {
        guard mark == nil, let first = loose(index, 1) else { return false }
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

    /// The closing mark right after the chunk at `index` ("430," → ","), if any.
    private func mark(at index: Int) -> Character? {
        guard chunks.indices.contains(index), let last = text[chunks[index].range].last, Lists.closingMarks.contains(last) else { return nil }
        return last
    }

    // MARK: Neighbours (same line only)

    private func chunk(_ index: Int, _ offset: Int) -> Substring? {
        let other = index + offset
        guard chunks.indices.contains(index), chunks.indices.contains(other), chunks[other].line == chunks[index].line else { return nil }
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
