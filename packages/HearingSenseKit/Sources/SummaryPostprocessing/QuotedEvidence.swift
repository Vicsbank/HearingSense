import Foundation

/// A statement of a "quote first" recap with the words of the transcript the model copied for it
/// (`RecapStyle.quoted`). Speech-derived: in memory only, never logged or stored.
public struct QuotedEvidence: Hashable, Sendable {
    /// The statement exactly as it stands in the draft's summary.
    public var statement: String
    /// The words of the transcript the model gave as its source.
    public var quote: String

    public init(statement: String, quote: String) {
        self.statement = statement
        self.quote = quote
    }
}

/// A statement's quote, found again in the transcript by the checks themselves.
struct QuoteContext: Hashable, Sendable {
    /// The transcript lines that hold the quote (grounder line indices): one line, or two in a row.
    let lines: [Int]
    /// The quote as analyzed speech.
    let text: AnalyzedText
}

/// What the quote of a "quote first" statement answers, and what it does not (2026-12-21).
///
/// The checks after the model were written for a narrative recap, whose statements have nothing
/// behind them, and hold a statement against every line of the transcript. A quoted statement
/// names the words it rests on. Where a check's question is "does the transcript say this
/// here?", the quote, once found again in the transcript, is the place to ask:
///
/// - a clock time that the quote's line says as a bare number next to another clock time
///   ("twelve thirty to one"), or that the recognizer wrote as one number ("from 12 to 1230"), is
///   said (`saysTime`);
/// - a word the statement asserts that other lines deny is not a flipped denial when the quote
///   denies nothing, or when the statement still carries the quote's denial (`keepsPolarity`);
///   a word the statement denies is not a flipped requirement when the quote denies it too;
/// - a value that a later line replaced was replaced for the statement only when the line that
///   held the old value, or the line that replaced it, is the quote's line or shares words with
///   it (`isAbout`).
///
/// What the quote does not answer stays as it was: copies of what was said and the limits on
/// them, who said or does something, values and names that are not in the transcript, duplicates
/// and filler. A statement whose quote is not found again gets every check as before. Nothing
/// here can know that the recognizer misheard a line: a statement is only ever held to the words
/// of the transcript.
enum QuotedEvidenceCheck {
    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }

    /// The lines that hold the quote: at least `minimumShare` of its words are in one line, or
    /// in two lines in a row (then both, when each holds a word of it the other does not).
    /// Empty: the quote was not said. Quotes of one word are never looked up.
    static func lines(of quote: String, in lines: [String], minimumShare: Double = 0.75) -> [Int] {
        let wanted = words(quote)
        guard wanted.count >= 2, !lines.isEmpty else { return [] }
        let spoken = lines.map(words)
        func share(_ text: [String]) -> Double {
            var available: [String: Int] = [:]
            for word in text { available[word, default: 0] += 1 }
            var found = 0
            for word in wanted where (available[word] ?? 0) > 0 {
                available[word]! -= 1
                found += 1
            }
            return Double(found) / Double(wanted.count)
        }
        let single = spoken.map(share)
        if let best = single.indices.max(by: { single[$0] < single[$1] }), single[best] >= minimumShare { return [best] }
        let pairs = spoken.indices.dropLast().map { share(spoken[$0] + spoken[$0 + 1]) }
        if let best = pairs.indices.max(by: { pairs[$0] < pairs[$1] }), pairs[best] >= minimumShare { return [best, best + 1] }
        return []
    }

    /// One context per statement whose quote is found in `lines`. A statement listed twice with
    /// quotes on different lines has no context (which quote it rests on cannot be told).
    static func contexts(for evidence: [QuotedEvidence], lines: [String], normalizer: EnglishNormalizer) -> [String: QuoteContext] {
        var found: [String: QuoteContext] = [:]
        var ambiguous: Set<String> = []
        for item in evidence {
            let key = item.statement.trimmingCharacters(in: .whitespacesAndNewlines)
            let place = Self.lines(of: item.quote, in: lines)
            guard !key.isEmpty, !place.isEmpty else { continue }
            if let known = found[key], known.lines != place { ambiguous.insert(key); continue }
            found[key] = QuoteContext(lines: place, text: AnalyzedText(item.quote, normalizer: normalizer, isSpeech: true))
        }
        for key in ambiguous { found[key] = nil }
        return found
    }

    static let hourWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
    static let clockPrepositions: Set<String> = ["at", "to", "from", "until", "till", "by", "before", "after", "around", "about"]

    /// `value` is a clock time that a line of the quote says in a form the value parser does not
    /// read as that time:
    /// - with minutes, written by the recognizer as one number next to a preposition of time
    ///   ("from 12 to 1230", "1230 to one");
    /// - on the full hour, said as a bare number in a line that has a clock time of its own, read
    ///   or written in that form ("from twelve thirty to one").
    static func saysTime(_ value: NormalizedValue, quote: QuoteContext, transcript: AnalyzedTranscript) -> Bool {
        let times: [(hour: Int, minute: Int)] = value.readings.compactMap { reading in
            if case let .time(hour, minute, _) = reading, (1 ... 12).contains(hour), (0 ... 59).contains(minute) { return (hour, minute) }
            return nil
        }
        guard !times.isEmpty else { return false }
        return quote.lines.contains { index in
            guard transcript.lines.indices.contains(index) else { return false }
            let line = transcript.lines[index]
            let said = words(line.text)
            /// "1230" next to "to", "at", "from" …: hour and minute.
            func compact(_ position: Int) -> (hour: Int, minute: Int)? {
                let word = said[position]
                guard word.count == 3 || word.count == 4, word.allSatisfy(\.isASCII), let number = Int(word),
                      (1 ... 12).contains(number / 100), (0 ... 59).contains(number % 100) else { return nil }
                let before = position > 0 ? said[position - 1] : "", after = position + 1 < said.count ? said[position + 1] : ""
                guard clockPrepositions.contains(before) || clockPrepositions.contains(after) else { return nil }
                return (number / 100, number % 100)
            }
            let written = said.indices.compactMap(compact)
            let hasClockTime = !written.isEmpty
                || line.values.contains { $0.readings.contains { if case .time = $0 { return true } else { return false } } }
            return times.contains { time in
                if time.minute > 0 { return written.contains { $0 == time } }
                return hasClockTime && (said.contains(hourWords[time.hour - 1]) || said.contains(String(time.hour)))
            }
        }
    }

    /// Words with which a statement can carry a denial, a ban, a limit or a correction without a "not".
    static let carriers: Set<String> = [
        "not", "no", "never", "nobody", "none", "nothing", "neither", "nor", "without", "cannot", "only",
        "unable", "unavailable", "undecided", "banned", "ban", "prohibited", "forbidden", "closed", "instead", "rather", "avoid",
        "avoided", "except", "excluding", "excluded", "exclude", "broken", "full", "cancelled", "canceled", "refused", "declined",
        "until", "before", "must", "missing", "pending",
    ]

    /// The statement asserts a word that other lines of the transcript deny. The quote answers it
    /// when it denies nothing itself, or when the statement still shows the quote's denial.
    static func keepsPolarity(_ statement: AnalyzedText, quote: QuoteContext) -> Bool {
        guard quote.text.hasNegation || words(quote.text.text).contains(where: { $0.hasSuffix("n't") }) else { return true }
        return words(statement.text).contains { carriers.contains($0) || $0.hasSuffix("n't") }
    }

    static let countedKinds: Set<ValueKind> = [.number, .money, .percent, .duration]

    /// The correction (old value on `oldLine`, replaced on `newLine`) is about what the quote says.
    /// Unknown old line: it is (fail closed). It is not when
    /// - neither line is a line of the quote and the line with the old value shares no content
    ///   word with the quote's lines (the same value said elsewhere, about something else); or
    /// - the old value is on the quote's line, the replacing line comes more than two lines later
    ///   and a line between them holds a value of the new value's sort ("a four person tent" …
    ///   "is thirty dollars each okay?" "make it twenty": the twenty replaces the thirty).
    static func isAbout(_ correction: Correction, quote: QuoteContext, transcript: AnalyzedTranscript) -> Bool {
        let lines = transcript.lines
        guard let oldLine = correction.oldLine, lines.indices.contains(oldLine), lines.indices.contains(correction.newLine)
        else { return true }
        if quote.lines.contains(correction.newLine) { return true }
        if quote.lines.contains(oldLine) {
            guard correction.newLine - oldLine > 2 else { return true }
            let new = correction.newValue
            let nearer = (oldLine + 1 ..< correction.newLine).contains { index in
                !quote.lines.contains(index) && lines[index].values.contains { value in
                    value.sharesKind(with: new)
                        || (!value.kinds.isDisjoint(with: countedKinds) && !new.kinds.isDisjoint(with: countedKinds))
                }
            }
            return !nearer
        }
        let own = quote.lines.filter(lines.indices.contains).reduce(into: Set<String>()) { $0.formUnion(lines[$1].contentStemSet) }
        return !own.isDisjoint(with: lines[oldLine].contentStemSet)
    }

    /// A statement of the same recap says `value` was changed, on the evidence of `earlier`. The
    /// quote of this statement says the value on a later line: it was said again after the change.
    static func saysAgain(_ value: NormalizedValue, quote: QuoteContext, after earlier: QuoteContext, transcript: AnalyzedTranscript) -> Bool {
        guard let first = quote.lines.min(), let last = earlier.lines.max(), first > last else { return false }
        return quote.lines.contains { index in
            transcript.lines.indices.contains(index) && transcript.lines[index].values.contains { $0.isCompatible(with: value) }
        }
    }

    // MARK: Contested by the reply (2026-12-21, second change)

    /// Words a reply opens with when it turns down or replaces what was just said.
    static let rejectionOpeners: Set<String> = ["no", "nope", "not", "actually", "wait", "sorry"]
    static let unavailableWords: Set<String> = ["taken", "full", "closed", "broken", "booked", "cancelled", "canceled", "unavailable", "gone"]
    static let continuingOpeners: Set<String> = ["and", "also", "plus", "then", "so", "but", "i'll", "i", "we'll", "okay", "ok", "fine", "good", "right",
                                                 "yes", "yeah", "sure", "great"]
    static let fillerOpeners: Set<String> = ["oh", "well", "hmm", "um", "uh"]

    /// The line that answers the quote: the first line after it that is more than a back-channel
    /// ("Mm, sure.", "Okay."): at least four words, or a value, or a negation. At most three lines on.
    static func reply(to quote: QuoteContext, transcript: AnalyzedTranscript) -> Int? {
        guard let last = quote.lines.max() else { return nil }
        for index in (last + 1) ..< min(transcript.lines.count, last + 4) {
            let line = transcript.lines[index]
            if line.isMissingSpeechMarker { continue }
            if words(line.text).count >= 4 || !line.values.isEmpty || line.hasNegation { return index }
        }
        return nil
    }

    private static func sameSort(_ one: NormalizedValue, _ other: NormalizedValue) -> Bool {
        let amounts: Set<ValueKind> = [.number, .money]
        return one.sharesKind(with: other) || (!one.kinds.isDisjoint(with: amounts) && !other.kinds.isDisjoint(with: amounts))
    }

    /// "No," as an answer of its own ("No, not Friday.", "No. Make it eight."), not the "no" of a
    /// ban or of "no problem" ("No driving home alone for her").
    static func opensWithNo(_ text: String) -> Bool {
        text.range(of: #"^\W*(?:(?:oh|well|hmm|um|uh)\W+)*(?:no|nope)\s*(?:[,.!;:]|$|\s+(?:not|wait)\b)"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The statement gives as standing what the line after its quote turned down or replaced. A
    /// quoted fact is taken from one line; whether the next speaker accepted it is not in that
    /// line. The recognizer often drops the question mark of "Is thirty dollars each okay?" and
    /// the words of a correction ("our stand" heard as one unknown word), so the reply is read
    /// for a few plain shapes instead:
    ///
    /// - it opens with a rejection ("No", "Not", "Actually", "Wait", "Sorry", "Make it") and gives
    ///   another value of the sort the statement took from the quote's line ("Make it twenty"); after
    ///   "Wait" / "Actually" the value may come one or two lines later ("Wait, I thought it was
    ///   moved." ... "Stand twenty three now.");
    /// - it opens with "No" / "Not" and denies a word of the quote's line that the statement
    ///   asserts ("at my place" - "Not your place, at the school lot");
    /// - it repeats a value of the statement and calls it unavailable ("Room 204 is taken on Fridays").
    ///
    /// Not when the statement already has a denial or the new value (it reports the change), and
    /// not when the reply says the same value again. Returns the line that contests it.
    static func contestingLine(for statement: AnalyzedText, quote: QuoteContext, transcript: AnalyzedTranscript) -> Int? {
        guard let replyIndex = reply(to: quote, transcript: transcript) else { return nil }
        let lines = transcript.lines
        let reply = lines[replyIndex]
        let own = quote.lines.filter(lines.indices.contains)
        // What the statement took from the quote's lines.
        let taken = statement.values.filter { value in own.contains { lines[$0].values.contains { $0.isCompatible(with: value) } } }
        var opening = words(reply.text)
        while let first = opening.first, fillerOpeners.contains(first), opening.count > 1 { opening.removeFirst() }
        let makesIt = opening.count >= 2 && opening[0] == "make" && opening[1] == "it"
            || opening.count >= 3 && opening[0] == "let's" && opening[1] == "make" && opening[2] == "it"
        let saysNo = opensWithNo(reply.text)
        let rejects = makesIt || saysNo || (opening.first.map { $0 != "no" && $0 != "nope" && rejectionOpeners.contains($0) } == true)
        let hasCarrier = statement.hasNegation || words(statement.text).contains { carriers.contains($0) || $0.hasSuffix("n't") }

        if rejects, !taken.isEmpty {
            // "Wait" and "Actually" announce a correction that may come a line or two later.
            let waits = opening.first == "wait" || opening.first == "actually"
            let reach = waits ? min(lines.count - 1, replyIndex + 2) : replyIndex
            for index in replyIndex ... reach {
                let later = lines[index].values
                for value in taken where !later.contains(where: { $0.isCompatible(with: value) }) {
                    guard let new = later.first(where: { sameSort($0, value) }) else { continue }
                    if statement.values.contains(where: { $0.isCompatible(with: new) }) { continue }
                    return index
                }
            }
        }
        // A short sentence of the reply that gives another value of the same sort, while the reply
        // does not say the statement's value again ("Thirty of them." - "Twenty is plenty.";
        // "sixty dollars for the day" - "It went up, it's seventy five now."). Not a sentence that
        // agrees or goes on to something else ("And the permit is eight dollars.", "Okay, and bring 12 pens.").
        if !taken.isEmpty, !hasCarrier {
            let normalizer = EnglishNormalizer()
            let ownValues = own.flatMap { lines[$0].values }
            for piece in reply.text.split(whereSeparator: { ".!".contains($0) }) {
                // A question back ("Wasn't it planned for the Tuesday?") replaces nothing.
                if piece.contains("?") { continue }
                let sentence = words(String(piece))
                guard (2 ... 7).contains(sentence.count), let first = sentence.first, !continuingOpeners.contains(first),
                      !continuingOpeners.contains(sentence[1]) else { continue }
                let values = AnalyzedText(String(piece), normalizer: normalizer, isSpeech: true).values
                for value in taken where !reply.values.contains(where: { $0.isCompatible(with: value) }) {
                    guard let new = values.first(where: { sameSort($0, value) }) else { continue }
                    if statement.values.contains(where: { $0.isCompatible(with: new) }) { continue }
                    // A value the quote's own line already gave is an echo, not a replacement.
                    if ownValues.contains(where: { $0.isCompatible(with: new) }) { continue }
                    return replyIndex
                }
            }
        }
        if !hasCarrier, saysNo || opening.first == "not" {
            let quoted = own.reduce(into: Set<String>()) { $0.formUnion(lines[$1].contentStemSet) }
            let denied = reply.negatedStems.intersection(quoted).intersection(statement.contentStemSet)
            if !denied.isEmpty, denied.isDisjoint(with: statement.negatedStems) { return replyIndex }
        }
        if !hasCarrier, !reply.hasNegation, words(reply.text).contains(where: unavailableWords.contains),
           taken.contains(where: { value in reply.values.contains { $0.isCompatible(with: value) } })
        {
            return replyIndex
        }
        return nil
    }
}
