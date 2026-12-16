import Foundation

/// Conservative cleanup that cannot change what a recap says. It only deletes: the narration
/// around a fact, a word said twice in a row, a sentence that says nothing, a last clause that
/// only comments on the conversation itself, an unfinished fragment, and a statement whose every
/// word and value is already in an earlier one. It never adds or replaces a word (the first letter
/// of a de-narrated sentence is capitalized).
public enum SummaryQualityEditor {
    // MARK: Narration and stutters (ported from `RecapText.tidied`, Window 8)

    /// A statement without the two habits that make a recap read like a transcript:
    ///
    /// - narration: "Someone said that the lot reopens on Friday." → "The lot reopens on Friday."
    ///   Only openers that name no one ("someone", "a person", "the speaker", "they"); "Maya said"
    ///   and "It was announced that" stay. Not when fewer than three words would remain.
    /// - a word said twice in a row: "tomorrow, tomorrow, they meet" → "tomorrow, they meet".
    ///   Never numbers ("five five" can be part of a phone number), and without a comma only
    ///   ordinary lower-case words of four letters or more ("Walla Walla" and "had had" stay).
    public static func tidied(_ statement: String) -> String {
        var text = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = text.range(of: narrationOpener, options: [.regularExpression, .caseInsensitive]), match.lowerBound == text.startIndex {
            let rest = text[match.upperBound...]
            if rest.split(separator: " ").count >= 3, let first = rest.first {
                // "Someone said X and that Y" → "X and Y".
                text = (first.uppercased() + rest.dropFirst()).replacingOccurrences(of: " and that ", with: " and ")
            }
        }
        for _ in 0 ..< 4 {
            var changed = false
            for (pattern, minimum) in [(#"\b([A-Za-z']+),\s+\1\b"#, 2), (#"\b([a-z']+)\s+\1\b"#, 4)] {
                guard let expression = try? NSRegularExpression(pattern: pattern, options: pattern.contains("A-Z") ? [.caseInsensitive] : [])
                else { continue }
                let whole = NSRange(text.startIndex..., in: text)
                for match in expression.matches(in: text, range: whole).reversed() {
                    guard let range = Range(match.range, in: text), let wordRange = Range(match.range(at: 1), in: text) else { continue }
                    let word = String(text[wordRange])
                    let lowered = word.lowercased()
                    guard word.count >= minimum, !isNumberWord(lowered), lowered != "one", !keptDoubles.contains(lowered) else { continue }
                    text.replaceSubrange(range, with: word)
                    changed = true
                }
            }
            if !changed { break }
        }
        return text
    }

    private static let narrationOpener =
        #"^(someone|somebody|a person|one person|a speaker|one speaker|the speakers?|one of the speakers|they)\s+(also\s+)?"#
        + #"(said|says|mentioned|mentions|stated|states|noted|added|explained)\s+(that\s+)?"#

    /// Words that are doubled on purpose.
    private static let keptDoubles: Set<String> = ["that", "very", "really", "much", "many", "long", "more", "knock", "bye"]

    private static func isNumberWord(_ word: String) -> Bool {
        EnglishNormalizer.units[word] != nil || EnglishNormalizer.teens[word] != nil || EnglishNormalizer.tensWords[word] != nil
            || word == "hundred" || word == "thousand" || word == "oh"
    }

    // MARK: Filler and fragments

    /// A statement that says nothing about what was said: no value, no name, and every other word
    /// is a stop word or a word about talking ("A few announcements were made.", "They agreed to
    /// do this after this.").
    public static func isFiller(_ statement: AnalyzedText) -> Bool {
        if isTopicOnlyMention(statement) { return true }
        guard statement.values.isEmpty else { return false }
        let words = statement.tokens.filter { $0.kind == .word }
        guard !words.isEmpty else { return true }
        if isSourceCommentary(statement) { return true }
        for token in words {
            if token.isCapitalized, !token.startsSentence, !Lexicon.stopWords.contains(token.text) { return false }
            if Lexicon.stopWords.contains(token.text) { continue }
            let stem = Lexicon.stem(token.text)
            if !Lexicon.fillerVocabulary.contains(token.text), !Lexicon.fillerVocabulary.contains(stem) { return false }
        }
        return true
    }

    /// Content-free status about what the source mentioned, how the discussion closed, or that the
    /// plan stayed as the discussion had it ("The final plan remains unchanged from the initial
    /// discussion."). Requires a source/reporting structure and a bounded generic vocabulary, not
    /// merely negation or a no-change predicate: actual decisions and unresolved facts must survive
    /// ("The plan remains unchanged." without the conversation as its reference stays).
    static func isSourceCommentary(_ statement: AnalyzedText) -> Bool {
        if isTopicOnlyMention(statement) { return true }
        guard statement.values.isEmpty else { return false }
        let words = statement.tokens.filter { $0.kind == .word }
        guard !words.isEmpty,
              !words.contains(where: { $0.isCapitalized && !$0.startsSentence && !Lexicon.stopWords.contains($0.text) })
        else { return false }
        let reporting: Set<String> = ["mentioned", "provided", "stated", "given"]
        let sourceSubjects: Set<String> = ["conversation", "discussion", "dialogue", "chat", "exchange"]
        let closing: Set<String> = ["ended", "concluded", "finished", "closed"]
        // Window 10: "unchanged from the initial discussion" compares the plan with the conversation itself.
        let noChange: Set<String> = ["unchanged", "remain", "remains", "remained"]
        let commentaryVocabulary: Set<String> = [
            "specific", "detail", "details", "name", "names", "time", "times", "date", "dates", "task", "tasks",
            "information", "additional", "provided", "mentioned", "stated", "given", "transcript", "conversation",
            "remain", "remains", "remained", "unchanged", "confirmed", "confirmation", "plan", "plans", "modification",
            "modifications", "change", "changes", "addition", "additions", "no", "nothing", "none", "else",
            "uncertainty", "uncertainties", "question", "questions", "clarification", "clarifications", "further",
            "discussion", "dialogue", "chat", "exchange", "ended", "concluded", "finished", "closed",
            "final", "initial", "original", "earlier", "previous", "overall",
        ]
        let meaningfulModality: Set<String> = ["may", "might", "could", "can", "must", "should", "will", "would",
                                              "if", "whether", "maybe", "perhaps", "probably"]
        guard !words.contains(where: { meaningfulModality.contains($0.text) }),
              words.allSatisfy({ Lexicon.stopWords.contains($0.text) || commentaryVocabulary.contains($0.text) })
        else { return false }
        return words.contains { reporting.contains($0.text) }
            || (words.contains { sourceSubjects.contains($0.text) }
                && words.contains { closing.contains($0.text) || noChange.contains($0.text) })
    }

    /// Window 10: a statement whose only predicate is that something was mentioned, discussed,
    /// brought up, asked about or talked about ("The email about the project was mentioned.",
    /// "Payment for the hall is being discussed.", "A gluten allergy was mentioned for one guest."):
    /// it says no more than that a topic came up. Also with a value or a name in the topic ("A fee
    /// and $15 were mentioned.", "Oscar was mentioned."): what was said about it is not there.
    /// - Predicate: "was/were/is/are (being)" or "has/have/had been", an optional "also", "briefly",
    ///   "again", "only", "just" or "first", then "mentioned", "discussed", "brought up", "asked
    ///   about" or "talked about"; never "will be discussed" (a plan) nor "noted"/"raised" (they
    ///   carry content: "noted as still in effect", "the price was raised").
    /// - Topic before it: a plain noun phrase: no punctuation, no negation ("No other flights were
    ///   mentioned." is an absence claim), no clause word ("that", "which", "who", "if" …) and no
    ///   other verb ("is", "will", "has" …).
    /// - After it: nothing, or one phrase with "for", "by", "in", "during", "at", "on", "with" …
    ///   without punctuation, clause word, "as" or a value ("was discussed at 3:00" names an event
    ///   time and stays). "Priscilla, who was mentioned as a contact, has a key" stays.
    static func isTopicOnlyMention(_ statement: AnalyzedText) -> Bool {
        let tokens = statement.tokens
        guard !statement.isQuestion, !statement.hasNegation else { return false }
        var end = tokens.count
        while end > 0, tokens[end - 1].kind == .punctuation, [".", "!", "?"].contains(tokens[end - 1].text) { end -= 1 }
        func word(_ index: Int) -> String? {
            index >= 0 && index < end && tokens[index].kind == .word ? tokens[index].text : nil
        }
        for start in 1 ..< max(1, end) where word(start) != nil {
            guard let after = mentionPredicateEnd(at: start, word: word) else { continue }
            let subject = tokens[0 ..< start]
            guard subject.contains(where: { $0.kind == .word }),
                  !subject.contains(where: { $0.kind == .punctuation || $0.kind == .symbol }),
                  !subject.contains(where: { $0.kind == .word && (topicStoppers.contains($0.text) || Lexicon.negators.contains($0.text)) })
            else { return false }
            var position = after
            while let adverb = word(position), ["again", "briefly", "too", "also", "earlier", "later"].contains(adverb) { position += 1 }
            guard position < end else { return true }
            guard let preposition = word(position), mentionPhraseOpeners.contains(preposition),
                  !tokens[position ..< end].contains(where: { $0.kind != .word }),
                  !tokens[position ..< end].contains(where: { topicStoppers.contains($0.text) || $0.text == "as" }),
                  !statement.values.contains(where: { $0.tokenRange.lowerBound >= position })
            else { return false }
            return true
        }
        return false
    }

    /// The index after "was mentioned", "is being discussed", "has been brought up" … starting at
    /// `index`; nil when no such predicate starts there.
    private static func mentionPredicateEnd(at index: Int, word: (Int) -> String?) -> Int? {
        var position = index
        switch word(position) ?? "" {
        case "was", "were", "is", "are":
            position += 1
            if word(position) == "being" { position += 1 }
        case "has", "have", "had":
            guard word(position + 1) == "been" else { return nil }
            position += 2
        default:
            return nil
        }
        if let adverb = word(position), ["also", "briefly", "again", "only", "just", "first"].contains(adverb) { position += 1 }
        switch word(position) ?? "" {
        case "mentioned", "discussed": return position + 1
        case "brought": return word(position + 1) == "up" ? position + 2 : nil
        case "asked", "talked": return word(position + 1) == "about" ? position + 2 : nil
        default: return nil
        }
    }

    /// Words that make a topic a clause of its own, or a phrase after the predicate more than a place or a time.
    private static let topicStoppers: Set<String> = [
        "that", "which", "who", "whom", "whose", "where", "when", "whether", "because", "if", "since", "while", "although",
        "though", "unless", "is", "are", "was", "were", "will", "would", "can", "could", "should", "must", "may", "might",
        "has", "have", "had", "does", "did", "do", "shall",
    ]
    /// Words that may open the one phrase after the predicate.
    private static let mentionPhraseOpeners: Set<String> = [
        "for", "by", "in", "during", "at", "on", "with", "to", "from", "regarding", "about", "among", "between", "over",
    ]

    /// Window 10: a statement without a last clause that only comments on the conversation itself:
    /// "The lot closes at 6, and the conversation ended without further changes to the plan." →
    /// "The lot closes at 6." Only a clause after ", and", ", but", ", with" or ";" (with or without
    /// "and"/"but") that is source commentary on its own (`isSourceCommentary`: no value, no name,
    /// no modal, nothing but generic words about the source) is cut, and only when at least three
    /// words remain and they do not stop on a dangling word. The statement's final ". ! ?" stays;
    /// nothing is added. The statement itself when nothing qualifies.
    public static func withoutTrailingCommentary(_ statement: String, normalizer: EnglishNormalizer = EnglishNormalizer()) -> String {
        let text = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let expression = try? NSRegularExpression(pattern: #"(?:,\s*(?:and|but|with)\s+|;\s*(?:(?:and|but)\s+)?)"#,
                                                        options: [.caseInsensitive])
        else { return statement }
        let closing = String(text.reversed().prefix(while: { ".!?".contains($0) }).reversed())
        let body = text.dropLast(closing.count)
        // The earliest joint whose whole rest is commentary: everything after it goes at once.
        for joint in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(joint.range, in: text), range.upperBound <= body.endIndex else { continue }
            let rest = String(body[range.upperBound...])
            guard !rest.isEmpty, isSourceCommentary(AnalyzedText(rest, normalizer: normalizer)) else { continue }
            let head = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard SummaryText.words(in: head).count >= 3, !isIncompleteFragment(head) else { continue }
            return head + closing
        }
        return statement
    }

    /// An unfinished statement: fewer than two words, or one that stops on a word that cannot
    /// end a sentence ("The meeting is on the", "Bring the forms and").
    public static func isIncompleteFragment(_ statement: String) -> Bool {
        let words = SummaryText.words(in: statement)
        guard words.count >= 2, let last = words.last else { return true }
        return danglingEnds.contains(last)
    }

    private static let danglingEnds: Set<String> = ["and", "or", "but", "the", "a", "an", "of", "is", "are", "was", "were", "will", "would", "which", "whose", "because", "than"]

    // MARK: Remarks on the recording (Window 10, rule of 2026-11-09)

    /// Window 10, rule of 2026-11-09, narrowed to fixed shapes (the student's decision of
    /// 2026-12-15): the statement as written is only a remark on the recording, which a recap never
    /// shows. (The app's own caveats, `ConversationRecapEngine.caveats`, say that the beginning is
    /// missing when listening began during the conversation, and how much speech could not be
    /// transcribed when that reaches the policy's notice threshold; otherwise nothing is shown.)
    /// Matched as a whole, in its `commentaryForm` (lowercased, and only the typography taken off: a
    /// list marker, "*", the quotes or brackets around it, a final "." "!" or "…"; never a "?"):
    /// after at most one frame ("The transcript shows that …", `commentaryFrame`), it is one of
    /// `commentaryShapes`, or two or three of them joined by ", and", " and" or ";". Every slot is a
    /// closed list: one other word (a name, a person, a possessive, a plan, a fact), a question, a
    /// reworded remark, and it is not one. A remark left in is accepted; a fact left out is not.
    /// Not when a shape names the recording, the transcript, the audio or the conversation and one
    /// utterance of `spokenLines` has a word of `talkedAbout` for it ("'s" taken off): the speakers
    /// were talking about a recording, a video, a call, a chat … The speech, words and lines have no
    /// such exemption. `spokenLines` is evaluated only when the statement has the shapes.
    public static func isTranscriptCommentary(_ statement: String, spokenLines: @autoclosure () -> [String]) -> Bool {
        let text = commentaryForm(of: statement)
        guard text.range(of: commentaryPattern, options: .regularExpression) != nil else { return false }
        let frame = text.range(of: "^" + commentaryFrame, options: .regularExpression)
        let shapes = SummaryText.words(in: String(text[(frame?.upperBound ?? text.startIndex)...]))
        let triggers = shapes.reduce(into: Set<String>()) { $0.formUnion(talkedAbout[$1] ?? []) }
        guard !triggers.isEmpty else { return true }
        return !spokenLines().contains { line in
            SummaryText.words(in: line).contains { triggers.contains($0.hasSuffix("'s") ? String($0.dropLast(2)) : $0) }
        }
    }

    /// The statement as the shapes are matched, with only its typography changed (Window 10: as a
    /// model writes a list, or quotes a remark): lowercased; the apostrophes U+2019, U+2018 and U+02BC
    /// read as "'"; every "*" taken out ("**…**", a "* " list marker); spaces collapsed; at the front
    /// one `listMarker`, then opening quotes and brackets; at the end closing quotes and brackets with
    /// the final ".", "!" or "…". Never a "?", so a question stays one, and nothing inside the
    /// statement, so the rest must still be one complete shape (a quote after "Ben says that", or
    /// "… is missing (for Ben).", stays what it is).
    private static func commentaryForm(of statement: String) -> String {
        var text = statement.lowercased()
        for apostrophe in ["\u{2019}", "\u{2018}", "\u{02BC}"] { text = text.replacingOccurrences(of: apostrophe, with: "'") }
        text = text.replacingOccurrences(of: "*", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let marker = text.range(of: listMarker, options: .regularExpression) { text.removeSubrange(marker) }
        while let first = text.first, " \"'\u{201C}([".contains(first) { text.removeFirst() }
        while let last = text.last, " \"'\u{201D})].!\u{2026}".contains(last) { text.removeLast() }
        return text
    }

    /// One list marker and its space: "- ", "• ", "– ", "— ", or one or two digits with "." or ")"
    /// ("1. ", "2) "). Without the space it is no marker ("-12 seconds …").
    private static let listMarker = "^(?:[-\u{2022}\u{2013}\u{2014}]|[0-9]{1,2}[.)]) "

    /// Per noun of a shape, the words of an utterance that show the speakers were talking about it.
    private static let talkedAbout: [String: Set<String>] = {
        let media: Set<String> = [
            "video", "videos", "clip", "clips", "footage", "voicemail", "voicemails", "memo", "memos", "tape", "tapes", "podcast",
            "podcasts", "sound", "recorded", "record", "recorder", "captions", "subtitles", "transcription",
        ]
        return [
            "recording": media.union(["recording", "recordings"]), "transcript": media.union(["transcript", "transcripts"]),
            "audio": media.union(["audio", "audios"]),
            "conversation": ["chat", "chats", "thread", "email", "emails", "message", "messages", "call", "calls", "text", "texts"],
        ]
    }()
    /// At most one, in front of the shapes.
    private static let commentaryFrame = #"the (?:transcript|recording) (?:mentions|notes|says|indicates|shows) that "#
    /// Every apostrophe is "'" by then (`commentaryForm`). Only before "transcribed": the present
    /// "cannot be" / "can't be" is a remark there ("Some speech cannot be transcribed."), but before
    /// "heard" or "understood" it says what someone can hear or follow now, a fact ("Some words can't
    /// be heard."), so shape U takes only the past there (`notMadeOutPast`).
    private static let notMadeOut = #"(?:\#(notMadeOutPast)|cannot be|can't be)"#
    /// "Could not be", "was not" …: the past only.
    private static let notMadeOutPast = #"(?:could not be|couldn't be|was not|were not|wasn't|weren't)"#
    private static let seconds =
        #"(?:about )?(?:\d{1,3}|a few|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|"#
        + #"sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty) seconds? of"#
    /// The fixed shapes, each a sequence of closed slots.
    private static let commentaryShapes: [String] = [
        // A part of the conversation or the recording missing: "The beginning of the conversation is missing.",
        // "… was cut off." or "… was cut-off."
        #"(?:(?:the )?(?:beginning|start|first part|end|ending|last part|rest|middle)|part|parts|a part|some) of (?:the|this) "#
            + #"(?:conversation|transcript|recording|audio) (?:is|was|are|were) (?:missing|cut[ -]off|not included)"#,
        // Speech that could not be made out: "Some speech could not be transcribed.", "Part of the recording was inaudible."
        // The speech or words only after "some" or a length ("part of the speech" is mostly a toast or a talk).
        // "Cannot be" / "can't be" only before "transcribed" ("Some words can't be heard." is a fact).
        #"(?:(?:some|\#(seconds)) (?:speech|words|audio|conversation|recording)|(?:part of the|parts of the|some of the) "#
            + #"(?:audio|conversation|recording)) (?:\#(notMadeOut) transcribed|\#(notMadeOutPast) (?:heard|understood)|"#
            + #"(?:was|were) (?:inaudible|unintelligible|garbled))"#,
        // The last line unclear and not transcribed: "The last line is unclear and could not be transcribed."
        // ("The last sentence is unclear." alone is not one: a line of a contract may be unclear.)
        #"the (?:last|final|first) (?:line|sentence|part) (?:is|was|contains|has) unclear "#
            + #"(?:speech(?: (?:that|and) \#(notMadeOut) transcribed)?|(?:that|and) \#(notMadeOut) transcribed)"#,
        #"the (?:last|final) line \#(notMadeOut) transcribed"#,
    ]
    private static let commentaryPattern: String = {
        let shape = "(?:" + commentaryShapes.joined(separator: "|") + ")"
        return "^(?:" + commentaryFrame + ")?" + shape + "(?:(?:, and |; | and )" + shape + "){0,2}$"
    }()

    // MARK: Duplicates

    /// What a statement claims, for duplicate tests: its content stems and relation words, its
    /// values, whether it denies something, and its length.
    public struct Signature: Hashable, Sendable {
        public let stems: Set<String>
        public let values: [NormalizedValue]
        public let isNegative: Bool
        public let wordCount: Int
    }

    static let relationWords: Set<String> = [
        "like", "likes", "liked", "love", "loves", "loved", "want", "wants", "wanted", "must", "should", "can", "could",
        "will", "may", "might", "before", "after", "until", "till", "only", "every", "each", "all", "both", "either", "or",
        "more", "less", "most", "least", "earlier", "later",
    ]

    public static func signature(of statement: AnalyzedText) -> Signature {
        var stems = statement.contentStemSet
        for token in statement.tokens where token.kind == .word && relationWords.contains(token.text) {
            stems.insert("~" + token.text)
        }
        let words = statement.tokens.filter { $0.kind == .word }.map(\.text)
        let negative = words.contains { Lexicon.negators.contains($0) } || words.contains { Lexicon.isNegativeImplying($0) }
        return Signature(stems: stems, values: statement.values, isNegative: negative, wordCount: SummaryText.words(in: statement.text).count)
    }

    /// `statement` adds nothing to `other`: every content word, relation word and value of it is
    /// in `other`, and both affirm or both deny.
    public static func isCovered(_ statement: Signature, by other: Signature) -> Bool {
        guard !statement.stems.isEmpty || !statement.values.isEmpty else { return false }
        guard statement.isNegative == other.isNegative else { return false }
        guard statement.values.allSatisfy({ value in other.values.contains { $0.isCompatible(with: value) } }) else { return false }
        return statement.stems.isSubset(of: other.stems)
    }
}
