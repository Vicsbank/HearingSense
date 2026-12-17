import Foundation

// Window 10: who said, does or owns what.
//
// The app has one microphone and no speaker labels, and the recap model cannot tell from an
// unlabeled transcript who said or owns what: a name said to address someone ("Almost, <name>.
// I fly out on …") was read as the subject of the next sentence, and every plan of one person was
// given to the other; without the names the model wrote "the speaker" and "the listener" and still
// merged two people (synthetic Mac evidence, `results/window10_summary_attribution/README.md`,
// section "Speaker attribution"). Decision of the student (2026-11-09): a recap does not state which
// of the conversation's participants said, does, owns or is related to what; every fact, time,
// place, number and name of a person talked about stays. Better to say less than to say it wrong.
//
// Two parts, both deterministic fixed tables (no tagger, see `Lexicon`), pure and in memory:
// - `SpeakerAddressTerms`: names the transcript uses only to address someone, taken out of the
//   text the model and the checks read;
// - `SpeakerAttributionGuard`: a statement that names such a participant, a speaker role ("the
//   speaker", "the listener", "the other person"), says "I", "you" or "we", or continues one of
//   these with "he" or "she", is restated without the person, kept without its parts that say who
//   (Window 10, 2026-12-16: `withoutReferringParts`), or left out (`SummaryPostprocessor`).

// MARK: - Address terms in the transcript

/// Names the transcript uses only to address someone (a participant of the conversation), and the
/// transcript without them.
///
/// An address term is one of these (closed lists, English only). The name is one capitalized word
/// that is no stop word, title, day, month, time word, greeting, kinship or role word ("Mom",
/// "Doc"), number or abbreviation:
/// - after a greeting or an answer that opens the sentence, before a comma or the end of the
///   sentence: "Hi <name>, …", "Hey, <name>, …", "Yes, <name>, could you …", "Almost, <name>.",
///   "Okay, thanks, <name>!";
/// - at the end of a clause after a courtesy word: "Happy to help, <name>.", "See you then,
///   <name>.", "Thank you, <name>, for …"; at the end of a question after a plain word, with no
///   article, possessive or name among its last words: "Are you all set, <name>?";
/// - at the start of a sentence before a request or a question: "<name>, can you …", "<name>,
///   please …", "<name>, what time should I arrive?" (a question word only when the question ends
///   the sentence with no further comma); not before a short aside ("<name>, I think, takes …"),
///   a third-person pronoun ("<name>, he always …") or anything else.
/// Never an address: a name right after a "who …?" or "which …?" question (the answer names a
/// person), and "No, <name>." right after a question ("No, <name> does").
///
/// A participant name is a name every occurrence of which (in any case, also with "'s") is an
/// address term. A name also said in any other position ("<name> does the count", "<name>'s key",
/// "the bus will leave" for "Will") is a person talked about and stays everywhere.
///
/// Fail closed: a missed address term only leaves a name with the model and the output guard
/// sees fewer names (as before Window 10); a false one would take a true fact from the recap, so
/// every rule is narrow.
///
/// Removal takes out the name and the separator before it ("Hi <name>, are you set?" → "Hi, are
/// you set?"; "Almost, <name>. I fly" → "Almost. I fly"; "Happy to help, <name>." → "Happy to
/// help."), or the name and its comma at the start of a sentence ("<name>, what time" → "what
/// time"). Every other character stays as it was (line breaks too). Removing one name can leave
/// another in an address position ("Thanks <a>, <b>." → "Thanks, <b>."), so the search repeats
/// until nothing changes: a second call changes nothing. Pure and in memory: nothing here is
/// stored or logged.
public enum SpeakerAddressTerms {
    public struct Result: Hashable, Sendable {
        /// The texts without the address terms of `participants`, in the same order.
        public var lines: [String]
        /// The participant names found, lower-cased.
        public var participants: Set<String>

        public init(lines: [String], participants: Set<String>) {
            self.lines = lines
            self.participants = participants
        }
    }

    /// `texts` in reading order (utterances, or a text of several lines followed by utterances):
    /// the participants are found in all of them together.
    public static func removingAddressTerms(from texts: [String]) -> Result {
        var lines = texts
        var participants: Set<String> = []
        for _ in 0 ..< 8 {
            let scan = AddressTermScan(texts: lines)
            let found = scan.participants().subtracting(participants)
            guard !found.isEmpty else { break }
            participants.formUnion(found)
            lines = scan.removing(found)
        }
        return Result(lines: lines, participants: participants)
    }

    /// The participant names of `texts` (lower-cased).
    public static func participantNames(in texts: [String]) -> Set<String> {
        removingAddressTerms(from: texts).participants
    }
}

/// One search over the texts: every address term, and the characters its removal takes out.
private struct AddressTermScan {
    struct Context {
        /// The sentence before asks "who …?" or "which …?": a name now may be its answer.
        var afterWhoQuestion: Bool
        /// The sentence before is a question.
        var afterQuestion: Bool
    }

    let texts: [String]
    let tokens: [[SpeakerToken]]
    /// Per text: token index of each address term → the characters its removal takes out.
    let terms: [[Int: Range<String.Index>]]

    init(texts: [String]) {
        self.texts = texts
        let tokens = texts.map { SpeakerScan.tokens(in: $0) }
        self.tokens = tokens
        // Sentences in reading order over all texts, one utterance after the other.
        var sentence = -1
        var asksWho: [Bool] = []
        var isQuestion: [Bool] = []
        var sentenceOf: [[Int]] = []
        for list in tokens {
            var ids: [Int] = []
            for token in list {
                if sentence < 0 || (token.isWord && token.startsSentence) {
                    sentence += 1
                    asksWho.append(false)
                    isQuestion.append(false)
                }
                ids.append(sentence)
                if token.isWord, SpeakerWords.whoWords.contains(token.lowered) { asksWho[sentence] = true }
                if token.kind == .mark, token.original == "?" { isQuestion[sentence] = true }
            }
            sentenceOf.append(ids)
        }
        var terms: [[Int: Range<String.Index>]] = []
        for (position, list) in tokens.enumerated() {
            var found: [Int: Range<String.Index>] = [:]
            for index in list.indices where SpeakerWords.isAddressCandidate(list[index]) {
                let id = sentenceOf[position][index]
                let context = Context(afterWhoQuestion: id > 0 && asksWho[id - 1] && isQuestion[id - 1],
                                      afterQuestion: id > 0 && isQuestion[id - 1])
                if let span = Self.addressSpan(at: index, in: list, context: context) { found[index] = span }
            }
            terms.append(found)
        }
        self.terms = terms
    }

    /// Names every occurrence of which is an address term (lower-cased).
    func participants() -> Set<String> {
        var total: [String: Int] = [:]
        var address: [String: Int] = [:]
        for (position, list) in tokens.enumerated() {
            for (index, token) in list.enumerated() where token.isWord {
                total[token.plain, default: 0] += 1
                if terms[position][index] != nil { address[token.lowered, default: 0] += 1 }
            }
        }
        return Set(address.filter { total[$0.key] == $0.value }.keys)
    }

    /// The texts without the address terms of `names`; every other character unchanged.
    func removing(_ names: Set<String>) -> [String] {
        texts.indices.map { position -> String in
            let text = texts[position]
            let spans = terms[position].filter { names.contains(tokens[position][$0.key].lowered) }.values
                .sorted { $0.lowerBound < $1.lowerBound }
            guard !spans.isEmpty else { return text }
            var result = ""
            var cursor = text.startIndex
            for span in spans where span.lowerBound >= cursor {
                result.append(contentsOf: text[cursor ..< span.lowerBound])
                cursor = span.upperBound
            }
            result.append(contentsOf: text[cursor...])
            return result
        }
    }

    // MARK: Rules

    static func addressSpan(at index: Int, in list: [SpeakerToken], context: Context) -> Range<String.Index>? {
        let name = list[index]
        func word(_ position: Int) -> SpeakerToken? {
            guard list.indices.contains(position), list[position].isWord, list[position].line == name.line else { return nil }
            return list[position]
        }
        func mark(_ position: Int) -> String? {
            guard list.indices.contains(position), list[position].kind == .mark, list[position].line == name.line else { return nil }
            return list[position].original
        }
        let following = mark(index + 1)
        let endsLine = !list.indices.contains(index + 1) || list[index + 1].line != name.line
        let closes = endsLine || following.map { SpeakerWords.closingMarks.contains($0) } == true
        if closes, !context.afterWhoQuestion {
            // After a greeting or an answer that opens the sentence: "Hi <name>,", "Almost, <name>."
            let at = mark(index - 1) == "," ? index - 2 : index - 1
            if let opener = word(at), opensAddress(at, in: list) {
                // "No, <name>." right after a question may answer it ("No, <name> does").
                let answers = following != "," && context.afterQuestion && SpeakerWords.denials.contains(opener.lowered)
                if !answers { return opener.range.upperBound ..< name.range.upperBound }
            }
            // At the end of a clause after a courtesy word ("Happy to help, <name>."), or at the
            // end of a plain question ("Are you all set, <name>?").
            if mark(index - 1) == ",", let before = word(index - 2),
               SpeakerWords.courtesyWords.contains(before.lowered) || EnglishNormalizer.weekdays[before.lowered] != nil
               || (following == "?" && isPlainQuestion(endingAt: index - 2, in: list))
            {
                return before.range.upperBound ..< name.range.upperBound
            }
        }
        // At the start of a sentence, before a request or a question: "<name>, can you …".
        if !context.afterWhoQuestion, startsSentence(index, in: list), mark(index + 1) == ",",
           let next = word(index + 2), isRequest(startingAt: index + 2, in: list)
        {
            return name.range.lowerBound ..< next.range.lowerBound
        }
        return nil
    }

    /// The word at `position` (with the word before it, for "thank you", "see you" …) is a
    /// greeting or an answer, and only such words stand before it in its sentence.
    static func opensAddress(_ position: Int, in list: [SpeakerToken]) -> Bool {
        let word = list[position]
        if SpeakerWords.addressOpeners.contains(word.lowered) { return opensClause(position, in: list) }
        let previous = position - 1
        if previous >= 0, list[previous].isWord, list[previous].line == word.line,
           SpeakerWords.openerPairs.contains(list[previous].lowered + " " + word.lowered)
        {
            return opensClause(previous, in: list)
        }
        return false
    }

    /// Only greetings, answers and fillers (each perhaps with a comma) stand before `position` in its sentence.
    static func opensClause(_ position: Int, in list: [SpeakerToken]) -> Bool {
        var current = position
        while !list[current].startsSentence {
            var previous = current - 1
            if previous >= 0, list[previous].kind == .mark, list[previous].original == ",", list[previous].line == list[current].line {
                previous -= 1
            }
            guard previous >= 0, list[previous].isWord, list[previous].line == list[current].line,
                  SpeakerWords.addressOpeners.contains(list[previous].lowered) || Lexicon.leadingFillers.contains(list[previous].lowered)
            else { return false }
            current = previous
        }
        return true
    }

    /// The word at `position` starts its sentence, perhaps after fillers ("And <name>, …").
    static func startsSentence(_ position: Int, in list: [SpeakerToken]) -> Bool {
        var current = position
        while !list[current].startsSentence {
            let previous = current - 1
            guard previous >= 0, list[previous].isWord, list[previous].line == list[current].line,
                  Lexicon.leadingFillers.contains(list[previous].lowered)
            else { return false }
            current = previous
        }
        return true
    }

    /// No article, possessive or name among the last words before the comma ("are you all set,
    /// <name>?"); "did you call my vet, <name>?" may name the vet.
    static func isPlainQuestion(endingAt position: Int, in list: [SpeakerToken]) -> Bool {
        var current = position
        var words = 0
        while current >= 0, words < 4, list[current].line == list[position].line {
            let token = list[current]
            if token.kind == .mark {
                if SpeakerWords.sentenceEnds.contains(token.original) { break }
            } else {
                if SpeakerWords.determiners.contains(token.lowered) || token.lowered.hasSuffix("'s") { return false }
                if token.isCapitalized, !token.startsSentence, token.lowered != "i" { return false }
                words += 1
            }
            current -= 1
        }
        return true
    }

    /// The words after "<name>," ask that person something or ask them to do something.
    static func isRequest(startingAt position: Int, in list: [SpeakerToken]) -> Bool {
        let first = list[position]
        var words = 0
        var end: String?
        var current = position
        while current < list.count, list[current].line == first.line {
            if list[current].kind == .mark {
                end = list[current].original
                break
            }
            words += 1
            current += 1
        }
        // A short aside: "<name>, I think, takes …", "<name>, you know."
        if SpeakerWords.asidePronouns.contains(first.lowered), words <= 3, end != "?" { return false }
        if SpeakerWords.requestOpeners.contains(first.lowered) { return true }
        guard SpeakerWords.questionWords.contains(first.lowered) else { return false }
        // A question to that person: it ends the sentence, with no comma before its question mark
        // ("<name>, when he lands, will …" is about the person).
        current = position
        while current < list.count, list[current].line == first.line {
            let token = list[current]
            if token.kind == .mark {
                if token.original == "?" { return true }
                if token.original == "," || SpeakerWords.sentenceEnds.contains(token.original) { return false }
            }
            current += 1
        }
        return false
    }
}

// MARK: - The output guard

/// What the model is asked to restate for a statement that said who did something.
public struct SpeakerRestatementRequest: Hashable, Sendable {
    /// The statement as the draft has it (the key of its restatement in `restatements`).
    public var statement: String
    /// The statement with every reference to a participant replaced by "someone" or "someone's",
    /// so that the model is never shown who it was (a restatement may not keep the stand-in).
    /// Speech-derived: in memory only, never logged or stored.
    public var prompt: String

    public init(statement: String, prompt: String) {
        self.statement = statement
        self.prompt = prompt
    }
}

/// Keeps a recap from saying which participant of the conversation said, does, owns or is
/// related to what: the transcript has no speaker labels, so that can never be checked.
///
/// A statement refers to a participant (`Reference`) when it has
/// - a participant name (`SpeakerAddressTerms`), written as a name (capitalized, also with "'s");
/// - a speaker role: "speaker(s)", "listener(s)", "user", "participant(s)", "interlocutor",
///   "addressee", "questioner", "respondent", "hearer", "narrator" (with the words before it that
///   pick one: "the other speaker", "one of the speakers", "both speakers"), "the other/first/
///   second person", "the other party", "both parties", "person A"; Window 10: "the person", "this
///   person", "that person", "another person", "the other one". Not when the transcript itself
///   uses the word or phrase ("our guest speaker starts at nine": the speaker of a talk, or a
///   loudspeaker; "the person at the front desk");
/// - "I", "me", "my", "you", "your", "we", "us", "our", "let's" and their contractions ("a thank
///   you note" and "the US" excepted): a recap is read by someone who was not part of the
///   conversation, and the transcript cannot show whose "I" it was. Window 10 (2026-12-16): not a
///   "we" or "our" that only passes on what one spoken sentence said in those words (`isRelayed`:
///   "we will be back at school by three" for "And we'll be back at school by three."): it says
///   no more about who than the speech did. "I", "you", "us" and "let's" never are;
/// - "he", "she", "his", "her" … with no named person before it in the statement, unless the
///   statements before it last named a person talked about (`afterAttribution` false): with the
///   participant's name or role taken out, such a pronoun still points at one of the people
///   talking, and the reader can see whether they were a man and a woman.
///
/// Kept as they are: names of people talked about in the third person ("<name> needs to
/// approve", "text <name>"), "they", "someone" (it picks out nobody; a restatement may still not keep
/// it as a stand-in, `restatementProblem`), "he"/"she" after such a name (in the statement
/// or last named before it), and any word right after a title ("Dr. <name>", also when the
/// recognizer wrote the name as "Dr. Her dad"; a participant's name there is a reference, and its
/// statement is left out, never turned into "Dr. someone"). A missed reference (a role word not listed, a pronoun
/// after a person talked about that in fact meant a participant) only leaves the statement as
/// before Window 10. Codes only leave this type (`Reference`); the texts are in memory only.
public struct SpeakerAttributionGuard: Hashable, Sendable {
    /// Why a statement refers to a participant. Codes only.
    public enum Reference: String, Hashable, Sendable, CaseIterable {
        case participantName = "participant_name"
        case speakerRole = "speaker_role"
        case firstOrSecondPerson = "first_or_second_person"
        case unresolvedPronoun = "unresolved_pronoun"
    }

    /// The participant names (lower-cased).
    public let participantNames: Set<String>
    /// Names the transcript uses in the third person (lower-cased): what a pronoun may refer to.
    let mentionedNames: Set<String>
    /// The words of each transcript line (lower-cased), for the role words the conversation itself uses.
    let spokenLines: [[String]]
    let spokenWords: Set<String>
    /// Window 10 (2026-12-16): the spoken sentences that say "we" or "our" and ask nothing, for
    /// `isRelayed`. Speech-derived: in memory only.
    let relaySentences: [RelaySentence]

    /// A spoken sentence with "we" or "our": its words lower-cased with "we'll", "won't" … spelled
    /// out, and the sentence as the grounding reads it.
    struct RelaySentence: Hashable, Sendable {
        let words: [String]
        let text: AnalyzedText
    }

    /// - Parameter transcriptLines: the lines the recap is checked against (already without the
    ///   address terms).
    public init(participantNames: Set<String>, transcriptLines: [String]) {
        let participants = Set(participantNames.map { $0.lowercased() })
        self.participantNames = participants
        var lines: [[String]] = []
        var inside: Set<String> = []
        var capitalized: Set<String> = []
        var lowercase: Set<String> = []
        for text in transcriptLines {
            var line: [String] = []
            var number = 0
            for token in SpeakerScan.tokens(in: text) where token.isWord {
                if token.line != number {
                    lines.append(line)
                    line = []
                    number = token.line
                }
                line.append(token.lowered)
                if SpeakerWords.isNameLike(token) {
                    capitalized.insert(token.plain)
                    if !token.startsSentence { inside.insert(token.plain) }
                } else if !token.isCapitalized {
                    lowercase.insert(token.plain)
                }
            }
            lines.append(line)
        }
        spokenLines = lines
        spokenWords = Set(lines.joined())
        // A capitalized word that also starts sentences counts when it is never written in lower case.
        mentionedNames = inside.union(capitalized.subtracting(lowercase)).subtracting(participants)
        var relay: [RelaySentence] = []
        for text in transcriptLines {
            let tokens = SpeakerScan.tokens(in: text)
            for sentence in Self.sentences(in: tokens) {
                let words = tokens[sentence].filter(\.isWord).flatMap { Self.spelledOut($0.lowered) }
                guard words.contains(where: SpeakerWords.relayedWords.contains) else { continue }
                let span = tokens[sentence.lowerBound].range.lowerBound ..< tokens[sentence.upperBound - 1].range.upperBound
                let analyzed = AnalyzedText(String(text[span]), isSpeech: true)
                guard !analyzed.isQuestion else { continue }
                relay.append(RelaySentence(words: words, text: analyzed))
            }
        }
        relaySentences = relay
    }

    /// How `statement` refers to a participant; nil when it does not.
    /// - Parameter afterAttribution: the statements before it did not last name a person talked
    ///   about (they referred to a participant, or to nobody): then "he"/"she" without a named
    ///   person before it in the statement refers to a participant. False: it may refer to that
    ///   named person.
    public func reference(in statement: String, afterAttribution: Bool = false) -> Reference? {
        let found = mentions(in: statement, tokens: SpeakerScan.tokens(in: statement), strictPronouns: afterAttribution)
        return Reference.allCases.first { kind in found.contains { $0.reference == kind } }
    }

    /// `statement` names a person the transcript talks about (not a participant): a pronoun after
    /// it refers to that person.
    public func mentionsNamedPerson(_ statement: String) -> Bool {
        SpeakerScan.tokens(in: statement).contains { $0.isWord && isNamedPerson($0) }
    }

    /// `statement` with every reference to a participant replaced by "someone" or "someone's"
    /// (for the restating model, which then writes the fact without a person). Every other
    /// character unchanged; a statement without references is returned as it is. nil when a
    /// participant's name stands right after a title ("Dr. <name>"): that is never turned into
    /// "Dr. someone", and the statement is left out instead.
    public func neutralized(_ statement: String) -> String? {
        let tokens = SpeakerScan.tokens(in: statement)
        let found = mentions(in: statement, tokens: tokens, strictPronouns: true)
        guard !found.isEmpty else { return statement }
        guard !found.contains(where: \.isAfterTitle) else { return nil }
        var result = ""
        var cursor = statement.startIndex
        for mention in found {
            let first = tokens[mention.tokens.lowerBound], last = tokens[mention.tokens.upperBound - 1]
            guard first.range.lowerBound >= cursor else { continue }
            var replacement = self.replacement(for: mention, in: tokens)
            if first.startsSentence, let initial = replacement.first { replacement = initial.uppercased() + replacement.dropFirst() }
            result.append(contentsOf: statement[cursor ..< first.range.lowerBound])
            result.append(replacement)
            cursor = last.range.upperBound
        }
        result.append(contentsOf: statement[cursor...])
        return result
    }

    /// Why `candidate` cannot stand in for `original`, a statement that referred to a participant;
    /// nil when it can. It may refer to no participant (and every "he"/"she" in it needs a named
    /// person before it); it may not keep the stand-in "someone"/"somebody" unless that word was
    /// said; it may not give the participant's action to someone else (`agentChanged`); and it
    /// has to pass `PrivacyCopyFilter.restatementProblem`, except that the words that said who it
    /// was are no content it has to keep.
    public func restatementProblem(_ candidate: String, of original: String, filter: PrivacyCopyFilter = PrivacyCopyFilter(),
                                   normalizer: EnglishNormalizer = EnglishNormalizer()) -> ReasonCode?
    {
        if reference(in: candidate, afterAttribution: true) != nil { return .unverifiableSpeaker }
        // The stand-in leaks into the recap ("a volunteer like someone's brother") and invites
        // the model to make up a relation around it.
        let words = SpeakerScan.tokens(in: candidate).filter(\.isWord)
        if words.contains(where: { SpeakerWords.placeholders.contains($0.lowered) && !spokenWords.contains($0.lowered) }) {
            return .restatementPlaceholder
        }
        if agentChanged(candidate, of: original) { return .restatementChangedAgent }
        guard let problem = filter.restatementProblem(candidate, of: original, normalizer: normalizer) else { return nil }
        guard problem == .restatementLostContent else { return problem }
        let tokens = SpeakerScan.tokens(in: original)
        var attribution = Set<Int>()
        for mention in mentions(in: original, tokens: tokens, strictPronouns: true) { attribution.formUnion(mention.tokens) }
        let content = Set(tokens.indices.filter { tokens[$0].isWord && !attribution.contains($0) && !Lexicon.stopWords.contains(tokens[$0].lowered) }
            .map { Lexicon.stem(tokens[$0].lowered) })
        guard !content.isEmpty else { return nil }
        let kept = Set(SpeakerScan.tokens(in: candidate).filter(\.isWord).map { Lexicon.stem($0.lowered) })
        let share = Double(content.count(where: kept.contains)) / Double(content.count)
        return share < filter.configuration.restatementKeeps ? .restatementLostContent : nil
    }

    /// Narrow and fail closed: the first verb a participant was the subject of in `original` has,
    /// in `candidate`, a person talked about as its subject ("<name> will email …", "<name> has
    /// emailed …"), or no subject of its own after "and", "but", "or", "so", "then" or a comma,
    /// which hands it to the subject before ("<name> must approve it, and plans to email …"). A
    /// passive ("… will be emailed") or another noun before it is accepted. Only the verb right
    /// after the participant (auxiliaries skipped) is followed, by its stem; a person talked about
    /// who does that same verb elsewhere in the candidate also rejects it.
    func agentChanged(_ candidate: String, of original: String) -> Bool {
        let tokens = SpeakerScan.tokens(in: original)
        var verbs: Set<String> = []
        for mention in mentions(in: original, tokens: tokens, strictPronouns: true) where isSubject(mention, in: tokens) {
            var position = mention.tokens.upperBound
            while position < tokens.count, tokens[position].isWord, SpeakerWords.auxiliaries.contains(tokens[position].lowered) {
                position += 1
            }
            guard position < tokens.count, tokens[position].isWord else { continue }
            let verb = tokens[position].lowered
            guard verb.allSatisfy(\.isLetter), !Lexicon.stopWords.contains(verb) else { continue }
            verbs.insert(Lexicon.stem(verb))
        }
        guard !verbs.isEmpty else { return false }
        let words = SpeakerScan.tokens(in: candidate)
        for (index, token) in words.enumerated() where token.isWord && verbs.contains(Lexicon.stem(token.lowered)) {
            var position = index - 1
            while position >= 0, words[position].isWord, SpeakerWords.modalsAndAdverbs.contains(words[position].lowered) { position -= 1 }
            guard position >= 0 else { continue }
            let before = words[position]
            if before.isWord {
                if SpeakerWords.passiveMarkers.contains(before.lowered) { continue }
                if SpeakerWords.elisionJoiners.contains(before.lowered) || isNamedPerson(before) { return true }
            } else if before.original == "," || before.original == ";" {
                return true
            }
        }
        return false
    }

    /// The mention is the subject of what follows it: "I", "we", "he", "she" (and their
    /// contractions), or a name, role or "you" that opens the statement or a clause.
    private func isSubject(_ mention: Mention, in tokens: [SpeakerToken]) -> Bool {
        let first = tokens[mention.tokens.lowerBound], last = tokens[mention.tokens.upperBound - 1]
        if last.kind == .mark || last.lowered.hasSuffix("'s") || SpeakerWords.objectsAndPossessives.contains(last.lowered) { return false }
        if SpeakerWords.subjectPronouns.contains(last.lowered) || first.startsSentence { return true }
        let before = mention.tokens.lowerBound - 1
        guard before >= 0 else { return true }
        let previous = tokens[before]
        return previous.isWord ? SpeakerWords.clauseJoiners.contains(previous.lowered) : [",", ";", ":"].contains(previous.original)
    }

    // MARK: Finding references

    struct Mention: Hashable, Sendable {
        /// The tokens that refer to the participant (a role with the words that pick it).
        let tokens: Range<Int>
        let reference: Reference
        /// A participant's name right after a title ("Dr. <name>"): not replaceable.
        var isAfterTitle = false
    }

    /// Every reference to a participant, in order. `tokens` are those of `statement`.
    /// `strictPronouns`: "he"/"she" … with no named person before it in the statement is one.
    func mentions(in statement: String, tokens: [SpeakerToken], strictPronouns: Bool) -> [Mention] {
        var result: [Mention] = []
        var named = false
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            guard token.isWord else {
                index += 1
                continue
            }
            if Self.followsTitle(index, in: tokens) {
                // Part of a name, never a pronoun, a role or "I"/"you" ("Dr. Her dad" is how the
                // recognizer wrote a name). A participant's name there still says who it was.
                if participantNames.contains(token.plain) {
                    result.append(Mention(tokens: index ..< index + 1, reference: .participantName, isAfterTitle: true))
                } else {
                    named = true
                }
            } else if token.isCapitalized, participantNames.contains(token.plain) {
                result.append(Mention(tokens: index ..< index + 1, reference: .participantName))
            } else if let role = roleMention(at: index, in: tokens) {
                result.append(role)
                index = role.tokens.upperBound
                continue
            } else if isFirstOrSecondPerson(at: index, in: tokens) {
                if !isRelayed(at: index, in: tokens, statement: statement) {
                    result.append(Mention(tokens: index ..< index + 1, reference: .firstOrSecondPerson))
                }
            } else if strictPronouns, !named, SpeakerWords.genderedPronouns.contains(token.lowered) {
                result.append(Mention(tokens: index ..< index + 1, reference: .unresolvedPronoun))
            } else if isNamedPerson(token) {
                named = true
            }
            index += 1
        }
        return result
    }

    private func roleMention(at index: Int, in tokens: [SpeakerToken]) -> Mention? {
        let token = tokens[index]
        var stop: Int?
        if SpeakerWords.roleNouns.contains(token.plain), !spokenWords.contains(token.lowered), !spokenWords.contains(token.plain) {
            stop = index + 1
        } else if token.plain == "person", index + 1 < tokens.count, tokens[index + 1].isWord,
                  SpeakerWords.personLabels.contains(tokens[index + 1].original)
        {
            stop = index + 2
        } else {
            for phrase in SpeakerWords.personPhrases where Self.matches(phrase, at: index, in: tokens) {
                // Said in the conversation itself ("the first person to arrive"): not a role.
                if spokenLines.contains(where: { SummaryText.isRun(phrase, in: $0) }) { break }
                stop = index + phrase.count
                break
            }
            // Window 10: "the person", "this person", "that person", unless the conversation says it.
            if stop == nil, token.plain == "person", index > 0, tokens[index - 1].isWord,
               SpeakerWords.personDeterminers.contains(tokens[index - 1].lowered)
            {
                let phrase = [tokens[index - 1].lowered, "person"]
                if !spokenLines.contains(where: { SummaryText.isRun(phrase, in: $0) }) { stop = index + 1 }
            }
        }
        guard let found = stop else { return nil }
        var end = found
        // "the speakers'": the apostrophe belongs to it.
        if end < tokens.count, tokens[end].kind == .mark, tokens[end].original == "'" || tokens[end].original == "\u{2019}",
           tokens[end].range.lowerBound == tokens[end - 1].range.upperBound
        {
            end += 1
        }
        // The words before it that only pick which one: "the other", "both", "one of the".
        var start = index
        while start > 0, tokens[start - 1].isWord, SpeakerWords.roleDeterminers.contains(tokens[start - 1].lowered) { start -= 1 }
        if start >= 2, tokens[start - 1].isWord, tokens[start - 1].lowered == "of", tokens[start - 2].isWord,
           SpeakerWords.partitives.contains(tokens[start - 2].lowered)
        {
            start -= 2
        }
        return Mention(tokens: start ..< end, reference: .speakerRole)
    }

    /// The word right after a title: "Dr. <word>", "Ms. <word>", or a capitalized "Dr <Word>".
    static func followsTitle(_ index: Int, in tokens: [SpeakerToken]) -> Bool {
        guard index >= 1, tokens[index].isWord else { return false }
        let previous = tokens[index - 1]
        if previous.isWord { return previous.isCapitalized && tokens[index].isCapitalized && SpeakerWords.prefixTitles.contains(previous.lowered) }
        guard previous.original == ".", index >= 2, tokens[index - 2].isWord,
              tokens[index - 2].range.upperBound == previous.range.lowerBound
        else { return false }
        return SpeakerWords.prefixTitles.contains(tokens[index - 2].lowered)
    }

    private static func matches(_ phrase: [String], at index: Int, in tokens: [SpeakerToken]) -> Bool {
        guard index + phrase.count <= tokens.count else { return false }
        for (offset, word) in phrase.enumerated() {
            let token = tokens[index + offset]
            guard token.isWord, token.plain == word || token.lowered == word else { return false }
        }
        return true
    }

    private func isFirstOrSecondPerson(at index: Int, in tokens: [SpeakerToken]) -> Bool {
        let token = tokens[index]
        guard SpeakerWords.firstOrSecondPerson.contains(token.lowered) else { return false }
        if token.lowered == "us", token.original == "US" { return false }
        if token.lowered == "you", index > 0, tokens[index - 1].isWord, tokens[index - 1].lowered == "thank" { return false }
        return true
    }

    // MARK: A "we" passed on (Window 10, 2026-12-16)

    /// The "we" or "our" at `index` passes on what one spoken sentence said in those words, so it
    /// says no more about who than the speech did. Narrow and fail closed, all of these:
    /// - it is "we" (also "we'll", "we're", "we've", "we'd") or "our"; never "I", "you", "us",
    ///   "let's" or "ours";
    /// - its clause (`clauseRange`) asks nothing, and one spoken sentence that asks nothing holds
    ///   every content word and every value of it; every hedge or condition word of that sentence
    ///   ("if", "maybe", "might", "think" …, `SpeakerWords.relayQualifiers`) is in the clause too;
    /// - that sentence has the same word, with the same words after it up to and including the
    ///   first that is no auxiliary (`verbGroup`), contractions spelled out: "we will be back" for
    ///   "we'll be back", but not for "we might be back" or "we will not be back"; "our bus" for "our
    ///   bus", not for "your bus".
    /// Two sentences never make one ("we" from one and the rest from another). Whether the clause
    /// is true is not decided here: the grounding checks it like any statement.
    private func isRelayed(at index: Int, in tokens: [SpeakerToken], statement: String) -> Bool {
        guard !relaySentences.isEmpty, SpeakerWords.relayedForms.contains(tokens[index].lowered) else { return false }
        let clause = Self.clauseRange(around: index, in: tokens)
        var words: [String] = []
        var position = 0
        for current in clause where tokens[current].isWord {
            if current == index { position = words.count }
            words += Self.spelledOut(tokens[current].lowered)
        }
        guard position < words.count, SpeakerWords.relayedWords.contains(words[position]) else { return false }
        let word = words[position]
        let group = Self.verbGroup(after: position, in: words)
        guard !group.isEmpty else { return false }
        let span = tokens[clause.lowerBound].range.lowerBound ..< tokens[clause.upperBound - 1].range.upperBound
        let text = AnalyzedText(String(statement[span]))
        guard !text.isQuestion else { return false }
        let present = Set(words)
        return relaySentences.contains { sentence in
            guard text.contentStemSet.isSubset(of: sentence.text.contentStemSet),
                  text.values.allSatisfy({ value in sentence.text.values.contains { $0.isCompatible(with: value) } }),
                  sentence.words.allSatisfy({ !SpeakerWords.relayQualifiers.contains($0) || present.contains($0) })
            else { return false }
            return sentence.words.indices.contains { at in
                sentence.words[at] == word && Self.verbGroup(after: at, in: sentence.words) == group
            }
        }
    }

    /// The clause around `index`: between ",", ";", ":", sentence ends, brackets and dashes, and
    /// "and", "but", "or", "so", "yet", within its sentence.
    static func clauseRange(around index: Int, in tokens: [SpeakerToken]) -> Range<Int> {
        func isBoundary(_ position: Int) -> Bool {
            let token = tokens[position]
            if token.kind == .mark { return SpeakerWords.clauseMarks.contains(token.original) && !isDecimalPoint(at: position, in: tokens) }
            return SpeakerWords.coordinators.contains(token.lowered)
        }
        var start = index
        while start > 0, !(tokens[start].isWord && tokens[start].startsSentence), !isBoundary(start - 1) { start -= 1 }
        var end = index + 1
        while end < tokens.count, !(tokens[end].isWord && tokens[end].startsSentence), !isBoundary(end) { end += 1 }
        return start ..< end
    }

    /// The words after `position` up to and including the first that is no auxiliary ("will",
    /// "be", "not", "never" …): "we will be back" → "will", "be", "back"; "our bus" → "bus".
    static func verbGroup(after position: Int, in words: [String]) -> [String] {
        var group: [String] = []
        var next = position + 1
        while next < words.count {
            group.append(words[next])
            if !SpeakerWords.auxiliaries.contains(words[next]) { break }
            next += 1
        }
        return group
    }

    /// A word lower-cased, with a contraction spelled out ("we'll" → "we", "will"; "won't" →
    /// "will", "not").
    static func spelledOut(_ word: String) -> [String] {
        SpeakerWords.relayedContractions[word] ?? EnglishNormalizer.expandedContraction(word)
    }

    /// The sentences of a text (token ranges): a new one at each word that opens a sentence.
    static func sentences(in tokens: [SpeakerToken]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        for index in tokens.indices where index > 0 {
            guard index > start, tokens[index].isWord, tokens[index].startsSentence, !isDecimalPoint(at: index - 1, in: tokens) else { continue }
            result.append(start ..< index)
            start = index
        }
        if start < tokens.count { result.append(start ..< tokens.count) }
        return result
    }

    /// The mark at `position` is the point of a number written with digits ("2.5"): no sentence or
    /// clause ends there.
    static func isDecimalPoint(at position: Int, in tokens: [SpeakerToken]) -> Bool {
        guard position > 0, position + 1 < tokens.count, tokens[position].kind == .mark, tokens[position].original == "." else { return false }
        let before = tokens[position - 1], after = tokens[position + 1]
        return before.isWord && after.isWord && before.original.allSatisfy(\.isNumber) && after.original.allSatisfy(\.isNumber)
            && before.range.upperBound == tokens[position].range.lowerBound && tokens[position].range.upperBound == after.range.lowerBound
    }

    // MARK: The parts without the person (Window 10, 2026-12-16)

    /// `statement` without its parts that refer to a participant, when what is left stands as a
    /// sentence of its own; nil when nothing can be kept that way (then the statement is restated
    /// or left out, as before). "The room is booked for Saturday; the other person has the data on
    /// a laptop, but the graphs are not finished." → "The room is booked for Saturday; the graphs
    /// are not finished."
    ///
    /// Narrow and fail closed:
    /// - a part ends at ";", at the end of a sentence, or before a "but", "yet" or ", and" that
    ///   joins two clauses (`joinsClauses`); a part that holds a reference goes whole, with the
    ///   word that joined it;
    /// - a part that goes may not hold a hedge or a condition ("not sure", "think", "if" …,
    ///   `SpeakerWords.qualifyingWords`): what is kept could depend on it;
    /// - every part kept has at least three words, opens with a subject of its own and has a verb
    ///   (`opensClause`), and has no word that may point into a part that went ("it", "they",
    ///   "she", "this", "also", "instead" …, `SpeakerWords.anaphoric`) and no bracket or quote;
    /// - the parts kept are joined with "; " in their order, with the first letter and the closing
    ///   mark of the statement; the result refers to no participant (`reference`, strict) and is no
    ///   fragment.
    /// Deletions only, apart from that "; " and the case of a first letter. Whether the rest is true
    /// is not decided here: the caller checks it like any statement.
    /// - Parameter afterAttribution: as for `reference`.
    public func withoutReferringParts(_ statement: String, afterAttribution: Bool = true) -> String? {
        let tokens = SpeakerScan.tokens(in: statement)
        let found = mentions(in: statement, tokens: tokens, strictPronouns: afterAttribution)
        guard !found.isEmpty, !found.contains(where: \.isAfterTitle) else { return nil }
        // Where each part starts, and where its own words start (after a joining word).
        var bounds: [(start: Int, words: Int)] = [(0, 0)]
        for index in tokens.indices {
            let token = tokens[index]
            if token.kind == .mark {
                let endsSentence = SpeakerWords.sentenceEnds.contains(token.original) && index + 1 < tokens.count
                    && tokens[index + 1].isWord && tokens[index + 1].startsSentence && !Self.isDecimalPoint(at: index, in: tokens)
                if token.original == ";" || endsSentence { bounds.append((index + 1, index + 1)) }
            } else if Self.joinsClauses(at: index, in: tokens) {
                bounds.append((index, index + 1))
            }
        }
        var parts: [Range<Int>] = []
        for (position, bound) in bounds.enumerated() {
            var lower = bound.words
            var upper = position + 1 < bounds.count ? bounds[position + 1].start : tokens.count
            while lower < upper, tokens[lower].kind == .mark, SpeakerWords.closingMarks.contains(tokens[lower].original) { lower += 1 }
            while upper > lower, tokens[upper - 1].kind == .mark, SpeakerWords.closingMarks.contains(tokens[upper - 1].original) { upper -= 1 }
            if lower < upper { parts.append(lower ..< upper) }
        }
        let referring = parts.map { part in found.contains { $0.tokens.overlaps(part) } }
        guard referring.contains(true), referring.contains(false) else { return nil }
        var kept: [String] = []
        for (part, refers) in zip(parts, referring) {
            let words = tokens[part].filter(\.isWord)
            if refers {
                if words.contains(where: { SpeakerWords.qualifyingWords.contains($0.lowered) }) { return nil }
                continue
            }
            guard words.count >= 3, Self.opensClause(at: part.lowerBound, in: tokens, before: part.upperBound),
                  !tokens[part].contains(where: { $0.kind == .mark && SpeakerWords.enclosingMarks.contains($0.original) }),
                  !part.contains(where: { Self.isAnaphoric(at: $0, in: tokens) })
            else { return nil }
            var text = String(statement[tokens[part.lowerBound].range.lowerBound ..< tokens[part.upperBound - 1].range.upperBound])
            // A later part that opened a sentence ("The graphs …") goes on after "; " in lower case.
            if !kept.isEmpty, Lexicon.stopWords.contains(words[0].lowered), let initial = text.first {
                text = initial.lowercased() + text.dropFirst()
            }
            kept.append(text)
        }
        var result = kept.joined(separator: "; ")
        if statement.first?.isUppercase == true, let initial = result.first { result = initial.uppercased() + result.dropFirst() }
        if let last = tokens.last, last.kind == .mark, SpeakerWords.sentenceEnds.contains(last.original) { result += last.original }
        guard reference(in: result, afterAttribution: true) == nil, !SummaryQualityEditor.isIncompleteFragment(result) else { return nil }
        return result
    }

    /// The "but" or "yet", or "and" after a comma, at `index` joins two clauses: a verb
    /// (`SpeakerWords.finiteVerbs`) stands before it since the last ";" or sentence end, and a
    /// clause with a subject of its own follows (`opensClause`).
    static func joinsClauses(at index: Int, in tokens: [SpeakerToken]) -> Bool {
        let token = tokens[index]
        guard token.isWord, index > 0, index + 1 < tokens.count else { return false }
        let afterComma = tokens[index - 1].kind == .mark && tokens[index - 1].original == ","
        guard token.lowered == "but" || token.lowered == "yet" || (token.lowered == "and" && afterComma) else { return false }
        var back = index - 1
        while back >= 0 {
            let previous = tokens[back]
            if previous.kind == .mark, previous.original == ";" || SpeakerWords.sentenceEnds.contains(previous.original) { return false }
            if previous.isWord, previous.startsSentence, !SpeakerWords.finiteVerbs.contains(previous.lowered) { return false }
            if previous.isWord, SpeakerWords.finiteVerbs.contains(previous.lowered) { break }
            back -= 1
        }
        guard back >= 0 else { return false }
        return opensClause(at: index + 1, in: tokens, before: tokens.count)
    }

    /// The words from `position` open a clause with a subject of its own: a first word that can
    /// begin a subject ("the", "there", "no", a noun, a name, a number; no verb, no auxiliary), then
    /// a verb (`SpeakerWords.finiteVerbs`) among the next five words, with no mark between.
    static func opensClause(at position: Int, in tokens: [SpeakerToken], before end: Int) -> Bool {
        guard position < end, tokens[position].isWord else { return false }
        let first = tokens[position].lowered
        guard !SpeakerWords.finiteVerbs.contains(first), !SpeakerWords.auxiliaries.contains(first),
              SpeakerWords.subjectOpeners.contains(first) || !Lexicon.stopWords.contains(first)
        else { return false }
        var next = position + 1
        while next < min(end, position + 6) {
            guard tokens[next].isWord else { return false }
            if SpeakerWords.finiteVerbs.contains(tokens[next].lowered) { return true }
            next += 1
        }
        return false
    }

    /// The word at `index` may point at something said in another part: "it", "they", "she",
    /// "this", "also", "instead" … (`SpeakerWords.anaphoric`), and "there" unless "is", "are" …
    /// follow it ("there is no cafeteria").
    static func isAnaphoric(at index: Int, in tokens: [SpeakerToken]) -> Bool {
        let token = tokens[index]
        guard token.isWord else { return false }
        if token.lowered == "there" {
            let next = index + 1 < tokens.count && tokens[index + 1].isWord ? tokens[index + 1].lowered : ""
            return !SpeakerWords.existentialVerbs.contains(next)
        }
        return SpeakerWords.anaphoric.contains(token.lowered)
    }

    /// A name of a person talked about: capitalized and name-like, not a participant, and inside
    /// its sentence or known from the transcript as a name.
    private func isNamedPerson(_ token: SpeakerToken) -> Bool {
        guard SpeakerWords.isNameLike(token), !participantNames.contains(token.plain) else { return false }
        return !token.startsSentence || mentionedNames.contains(token.plain)
    }

    private func replacement(for mention: Mention, in tokens: [SpeakerToken]) -> String {
        let last = tokens[mention.tokens.upperBound - 1]
        switch mention.reference {
        case .participantName, .speakerRole:
            // Also for "both speakers": one stand-in, which a restatement may not keep.
            let possessive = last.lowered.hasSuffix("'s") || last.kind == .mark
            return possessive ? "someone's" : "someone"
        case .firstOrSecondPerson:
            return SpeakerWords.personReplacements[last.lowered] ?? "someone"
        case .unresolvedPronoun:
            if last.lowered == "her" {
                let next = mention.tokens.upperBound
                let possessive = next < tokens.count && tokens[next].isWord && !SpeakerWords.followsObject(tokens[next])
                return possessive ? "someone's" : "someone"
            }
            return SpeakerWords.pronounReplacements[last.lowered] ?? "someone"
        }
    }
}

// MARK: - Words and marks

/// A word or a mark of a text, where it stands, and whether it opens a sentence. In memory only.
struct SpeakerToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case word, mark }

    let kind: Kind
    let range: Range<String.Index>
    /// As written.
    let original: String
    /// Lower-cased, with a typographic apostrophe written "'".
    let lowered: String
    /// The first word of the text, of a line, or after ".", "!" or "?" (not after a title or an initial).
    let startsSentence: Bool
    /// The line of the text it stands in (0-based).
    let line: Int

    var isWord: Bool { kind == .word }
    var isCapitalized: Bool { original.first?.isUppercase ?? false }
    /// Lower-cased without a possessive "'s".
    var plain: String { lowered.hasSuffix("'s") ? String(lowered.dropLast(2)) : lowered }
}

enum SpeakerScan {
    /// Words (letters and digits, with an apostrophe inside: "Ruth's", "can't") and single marks.
    static func tokens(in text: String) -> [SpeakerToken] {
        var tokens: [SpeakerToken] = []
        var line = 0
        var atSentenceStart = true
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character.isNewline {
                line += 1
                atSentenceStart = true
                index = text.index(after: index)
            } else if character.isWhitespace {
                index = text.index(after: index)
            } else if character.isLetter || character.isNumber {
                var end = text.index(after: index)
                while end < text.endIndex {
                    let next = text[end]
                    if next.isLetter || next.isNumber {
                        end = text.index(after: end)
                    } else if next == "'" || next == "\u{2019}", text.index(after: end) < text.endIndex, text[text.index(after: end)].isLetter {
                        end = text.index(after: text.index(after: end))
                    } else {
                        break
                    }
                }
                let original = String(text[index ..< end])
                tokens.append(SpeakerToken(kind: .word, range: index ..< end, original: original,
                                           lowered: original.lowercased().replacingOccurrences(of: "\u{2019}", with: "'"),
                                           startsSentence: atSentenceStart, line: line))
                atSentenceStart = false
                index = end
            } else {
                let end = text.index(after: index)
                let original = String(character)
                if SpeakerWords.sentenceEnds.contains(original) {
                    // A period after a title ("Dr.") or an initial does not end the sentence.
                    let isAbbreviation = original == "." && tokens.last.map { previous in
                        previous.isWord && (Lexicon.titles.contains(previous.lowered)
                            || (previous.lowered.count == 1 && previous.lowered.first?.isLetter == true))
                    } == true
                    if !isAbbreviation { atSentenceStart = true }
                }
                tokens.append(SpeakerToken(kind: .mark, range: index ..< end, original: original, lowered: original,
                                           startsSentence: false, line: line))
                index = end
            }
        }
        return tokens
    }
}

/// The closed word lists of `SpeakerAddressTerms` and `SpeakerAttributionGuard` (lower-cased).
enum SpeakerWords {
    static let closingMarks: Set<String> = [",", ".", "!", "?", ";", ":"]
    static let sentenceEnds: Set<String> = [".", "!", "?"]
    static let whoWords: Set<String> = ["who", "whom", "whose", "which", "who's"]
    static let denials: Set<String> = ["no", "nope", "nah"]

    /// Greetings and answers after which a name addresses someone ("Hi <name>,", "Almost, <name>.").
    static let addressOpeners: Set<String> = [
        "hi", "hey", "hello", "hiya", "howdy", "morning", "afternoon", "evening", "night", "goodnight", "bye", "goodbye",
        "thanks", "cheers", "welcome", "congratulations", "congrats", "sorry", "please", "yes", "yeah", "yep", "yup", "no",
        "nope", "nah", "sure", "okay", "ok", "alright", "right", "almost", "absolutely", "definitely", "certainly",
        "exactly", "correct", "great", "perfect", "fine", "good", "cool", "nice", "awesome", "excellent", "wonderful",
        "done", "deal", "oh", "ah", "wow", "hmm", "um", "uh", "well", "true", "totally", "indeed", "agreed", "listen", "look",
    ]
    static let openerPairs: Set<String> = [
        "thank you", "see you", "got it", "will do", "of course", "excuse me", "no problem", "not yet", "all right",
        "sounds good", "take care", "good luck", "never mind", "you too",
    ]
    /// Words after which ", <name>" at the end of a clause addresses someone ("Happy to help,
    /// <name>."): no person can stand in apposition to them.
    static let courtesyWords: Set<String> = [
        "you", "me", "it", "that", "this", "them", "us", "too", "then", "there", "here", "now", "later", "soon", "tomorrow",
        "tonight", "today", "again", "anyway", "though", "please", "thanks", "much", "lot", "help", "sense", "works",
        "fine", "good", "great", "perfect", "okay", "ok", "alright", "sorry", "done", "deal", "course", "problem",
        "morning", "afternoon", "evening", "night", "bye", "goodbye", "care", "luck", "yet", "in", "up", "on", "out",
        "almost", "absolutely", "welcome", "hi", "hey", "hello", "cheers",
    ]
    static let determiners: Set<String> = [
        "the", "a", "an", "my", "your", "his", "her", "our", "their", "its", "this", "that", "these", "those", "some", "any",
        "each", "every", "no",
    ]
    /// First words of a short aside after "<name>," ("I think", "you know", "he said").
    static let asidePronouns: Set<String> = ["i", "you", "he", "she", "we", "they", "it", "i'm", "it's", "you're", "we're", "they're", "he's", "she's"]
    /// First words after "<name>," that address that person: auxiliaries, "I"/"you"/"we",
    /// imperatives and courtesies. ("he", "she", "they", "it" are not among them: "<name>, he
    /// always …" is about the person.)
    static let requestOpeners: Set<String> = [
        "can", "could", "would", "will", "do", "does", "did", "are", "is", "have", "has", "should", "shall", "may", "might",
        "must", "can't", "won't", "don't", "didn't", "isn't", "aren't", "haven't", "hasn't", "wouldn't", "couldn't",
        "shouldn't", "i", "you", "we", "i'm", "i'll", "i've", "i'd", "you're", "you'll", "you've", "you'd", "we're", "we'll",
        "we've", "we'd", "let's", "please", "thanks", "thank", "sorry", "listen", "look", "wait", "hold", "remember", "come",
        "tell", "call", "text", "bring", "take", "make", "give", "check", "grab", "meet", "send", "let", "keep", "stop", "try",
        "put", "pick", "go", "get", "hey", "hi", "hello",
    ]
    static let questionWords: Set<String> = ["what", "when", "where", "why", "how", "which", "who", "whose", "whom"]
    /// Capitalized words that are never taken for a name: greetings and answers, times of day,
    /// groups, kinship and role words people are addressed with, exclamations.
    static let notNames: Set<String> = [
        "hi", "hey", "hello", "hiya", "howdy", "yes", "yeah", "yep", "yup", "no", "nope", "nah", "sure", "okay", "ok",
        "alright", "right", "thanks", "thank", "cheers", "bye", "goodbye", "sorry", "please", "welcome", "congratulations",
        "congrats", "great", "perfect", "fine", "good", "cool", "nice", "awesome", "excellent", "wonderful", "done", "deal",
        "almost", "absolutely", "definitely", "certainly", "exactly", "correct", "indeed", "agreed", "totally", "true",
        "wow", "oops", "hmm", "um", "uh", "oh", "ah", "well", "listen", "look", "wait", "morning", "afternoon", "evening",
        "night", "goodnight", "today", "tonight", "tomorrow", "yesterday", "noon", "midnight", "weekend", "everyone",
        "everybody", "all", "guys", "folks", "team", "class", "kids", "children", "boys", "girls", "ladies", "gentlemen",
        "friends", "friend", "buddy", "dude", "man", "bro", "sis", "mate", "pal", "honey", "sweetie", "sweetheart",
        "darling", "dear", "babe", "baby", "love", "mom", "mum", "mommy", "mummy", "mama", "dad", "daddy", "papa",
        "grandma", "grandpa", "granny", "nana", "grandmother", "grandfather", "auntie", "aunt", "uncle", "sir", "madam",
        "maam", "doc", "doctor", "nurse", "coach", "boss", "chief", "captain", "officer", "sergeant", "teacher",
        "professor", "god", "lord", "jesus", "christ", "gosh", "goodness", "heaven", "heavens", "anyway", "again",
        "then", "there", "here", "now", "later", "soon",
    ]

    /// Words for the people taking part in a conversation.
    static let roleNouns: Set<String> = [
        "speaker", "speakers", "listener", "listeners", "user", "interlocutor", "interlocutors", "addressee", "addressees",
        "questioner", "respondent", "hearer", "narrator", "participant", "participants",
    ]
    /// Words before a role that only pick which one ("the other speaker", "both speakers").
    static let roleDeterminers: Set<String> = [
        "the", "a", "an", "one", "each", "either", "neither", "another", "both", "two", "other", "first", "second",
        "former", "latter", "same", "this", "that",
    ]
    static let partitives: Set<String> = ["one", "both", "either", "neither", "each", "none", "any"]
    static let personPhrases: [[String]] = [
        ["other", "person"], ["first", "person"], ["second", "person"], ["other", "party"], ["both", "parties"],
        ["either", "party"], ["each", "party"], ["two", "parties"], ["person", "speaking"], ["person", "talking"],
        // Window 10: written by the completion step ("the other one handles the cake", "another person …").
        ["other", "one"], ["another", "person"],
    ]
    /// Window 10: "the person", "this person", "that person": one of the people picked out without a name.
    static let personDeterminers: Set<String> = ["the", "this", "that"]
    /// "Person A", "person 2".
    static let personLabels: Set<String> = ["A", "B", "C", "1", "2", "3"]
    static let firstOrSecondPerson: Set<String> = [
        "i", "me", "my", "mine", "myself", "you", "your", "yours", "yourself", "yourselves", "we", "us", "our", "ours",
        "ourselves", "i'm", "i'll", "i've", "i'd", "you're", "you'll", "you've", "you'd", "we're", "we'll", "we've", "we'd",
        "let's", "y'all",
    ]
    static let genderedPronouns: Set<String> = [
        "he", "him", "his", "himself", "she", "her", "hers", "herself", "he's", "she's", "he'll", "she'll", "he'd", "she'd",
    ]
    /// The stand-ins `neutralized` writes; a restatement may not keep one unless it was said.
    static let placeholders: Set<String> = ["someone", "someone's", "somebody", "somebody's"]
    /// Titles before a name ("Dr. <name>"); the word after one is part of the name.
    static let prefixTitles: Set<String> = ["mr", "mrs", "ms", "miss", "dr", "prof", "professor"]
    /// One stand-in for every reference, singular or plural ("both speakers", "we"): a
    /// restatement has to write the fact without a person.
    static let personReplacements: [String: String] = [
        "i": "someone", "me": "someone", "myself": "someone", "you": "someone", "yourself": "someone", "yourselves": "someone",
        "my": "someone's", "mine": "someone's", "your": "someone's", "yours": "someone's", "we": "someone", "us": "someone",
        "our": "someone's", "ours": "someone's", "ourselves": "someone", "i'm": "someone is", "you're": "someone is",
        "we're": "someone is", "i'll": "someone will", "you'll": "someone will", "we'll": "someone will", "i've": "someone has",
        "you've": "someone has", "we've": "someone has", "i'd": "someone would", "you'd": "someone would",
        "we'd": "someone would", "let's": "someone will", "y'all": "someone",
    ]
    // `SpeakerAttributionGuard.agentChanged`.
    /// Words between a subject and its verb that are skipped to find the verb.
    static let auxiliaries: Set<String> = [
        "will", "would", "should", "can", "could", "must", "may", "might", "shall", "is", "are", "was", "were", "am", "be",
        "been", "has", "have", "had", "do", "does", "did", "also", "still", "just", "already", "really", "not", "never",
        "always", "now", "won't", "can't", "don't", "doesn't", "didn't", "isn't", "aren't", "wasn't", "weren't", "wouldn't",
        "shouldn't", "couldn't", "haven't", "hasn't", "hadn't",
    ]
    /// The same without the forms of "be" (which before a participle make a passive).
    static let modalsAndAdverbs: Set<String> = auxiliaries.subtracting(passiveMarkers)
    static let passiveMarkers: Set<String> = ["be", "been", "being", "is", "are", "was", "were", "am", "get", "gets", "got", "getting"]
    /// Before a verb with no subject of its own, these hand it the subject of the clause before.
    static let elisionJoiners: Set<String> = ["and", "but", "or", "so", "then"]
    /// Words after which a name, role or "you" starts a clause (as its subject).
    static let clauseJoiners: Set<String> = [
        "and", "but", "or", "so", "because", "while", "if", "when", "that", "since", "although", "though", "until",
        "before", "after", "then", "once", "as", "where", "whereas", "unless",
    ]
    static let subjectPronouns: Set<String> = [
        "i", "we", "he", "she", "i'm", "i'll", "i've", "i'd", "we're", "we'll", "we've", "we'd", "he's", "she's", "he'll",
        "she'll", "he'd", "she'd", "let's",
    ]
    static let objectsAndPossessives: Set<String> = [
        "me", "us", "him", "her", "them", "my", "your", "our", "his", "their", "mine", "yours", "ours", "hers", "theirs",
        "myself", "yourself", "yourselves", "ourselves", "himself", "herself",
    ]
    static let pronounReplacements: [String: String] = [
        "he": "someone", "she": "someone", "him": "someone", "himself": "someone", "herself": "someone", "his": "someone's",
        "hers": "someone's", "he's": "someone is", "she's": "someone is", "he'll": "someone will", "she'll": "someone will",
        "he'd": "someone would", "she'd": "someone would",
    ]
    /// Words after which "her" is an object ("email her today"), not a possessive ("her sister").
    private static let objectFollowers: Set<String> = [
        "today", "tonight", "tomorrow", "yesterday", "now", "later", "again", "too", "back", "soon", "first", "last",
        "next", "home", "there", "here", "know",
    ]

    // `SpeakerAttributionGuard.isRelayed` (Window 10, 2026-12-16).
    /// The forms of "we" and "our" a recap may pass on from the speech.
    static let relayedForms: Set<String> = ["we", "we'll", "we're", "we've", "we'd", "our"]
    /// The same, spelled out.
    static let relayedWords: Set<String> = ["we", "our"]
    static let relayedContractions: [String: [String]] = [
        "we'll": ["we", "will"], "we're": ["we", "are"], "we've": ["we", "have"], "we'd": ["we", "would"],
    ]
    /// Words of a spoken sentence that make what it says less than certain or conditional: the
    /// clause that passes it on has to keep them.
    static let relayQualifiers: Set<String> = Lexicon.modalHedgeWords.union(["may", "whether", "should", "hope", "hopefully"])
    /// Marks that end a clause.
    static let clauseMarks: Set<String> = [",", ";", ":", ".", "!", "?", "(", ")", "[", "]", "\u{2014}", "\u{2013}"]
    /// Words that join two clauses.
    static let coordinators: Set<String> = ["and", "but", "or", "so", "yet"]

    // `SpeakerAttributionGuard.withoutReferringParts` (Window 10, 2026-12-16).
    /// Words of a part that goes which may make what is kept less than certain or conditional.
    static let qualifyingWords: Set<String> = Lexicon.modalHedgeWords.union(Lexicon.epistemicWords).union([
        "may", "whether", "should", "doubt", "doubts", "wonder", "wonders", "wondered", "believe", "believes", "hope", "hopes",
        "hoped", "assume", "assumes", "suppose", "supposes", "unclear", "unless",
    ])
    /// Verbs that show a part is a clause: forms of "be", "have", "do", the modals, and a few verbs
    /// recaps use for times and places. A part with another verb only is not kept on its own.
    static let finiteVerbs: Set<String> = [
        "is", "are", "was", "were", "am", "has", "have", "had", "does", "do", "did", "will", "would", "can", "could", "must",
        "should", "may", "might", "shall", "cannot", "isn't", "aren't", "wasn't", "weren't", "hasn't", "haven't", "hadn't",
        "doesn't", "don't", "didn't", "won't", "wouldn't", "can't", "couldn't", "shouldn't", "mustn't", "it's", "there's",
        "that's", "they're", "they'll", "it'll", "needs", "goes", "comes", "happens", "begins", "arrives", "meets", "leaves",
        "starts", "opens", "closes", "costs", "lasts", "takes", "ends",
    ]
    /// Words that can begin a subject although they are stop words.
    static let subjectOpeners: Set<String> = [
        "the", "a", "an", "there", "there's", "some", "no", "each", "every", "all", "any", "most", "many", "everyone",
        "everybody", "nobody", "nothing", "everything", "one",
    ]
    /// Words that may point at something said in another part.
    static let anaphoric: Set<String> = [
        "it", "its", "it's", "itself", "they", "them", "their", "theirs", "they're", "they'll", "they've", "they'd",
        "themselves", "he", "him", "his", "she", "her", "hers", "he's", "she's", "he'll", "she'll", "he'd", "she'd",
        "himself", "herself", "this", "these", "those", "such", "same", "also", "too", "either", "neither", "both", "other",
        "another", "others", "then", "instead", "again", "former", "latter", "rest",
    ]
    /// Words after which "there" says that something exists ("there is no cafeteria").
    static let existentialVerbs: Set<String> = [
        "is", "are", "was", "were", "will", "won't", "isn't", "aren't", "wasn't", "weren't", "has", "have", "had", "may",
        "might", "must", "should", "could", "would", "can", "can't",
    ]
    /// Brackets and quotes: a part that holds one is not kept on its own.
    static let enclosingMarks: Set<String> = ["(", ")", "[", "]", "\"", "\u{201C}", "\u{201D}"]

    static func followsObject(_ token: SpeakerToken) -> Bool {
        Lexicon.stopWords.contains(token.lowered) || objectFollowers.contains(token.lowered)
            || EnglishNormalizer.weekdays[token.plain] != nil || EnglishNormalizer.months[token.plain] != nil
    }

    /// A capitalized word that can be a person's name: no stop word, title, day, month, number,
    /// greeting, kinship, role or pronoun, no digits, not all capitals ("OK", "TV").
    static func isNameLike(_ token: SpeakerToken) -> Bool {
        guard token.isWord, token.original.count >= 2, let first = token.original.first, first.isLetter, first.isUppercase,
              token.original != token.original.uppercased()
        else { return false }
        let plain = token.plain
        guard plain.allSatisfy({ $0.isLetter || $0 == "'" }) else { return false }
        return !Lexicon.stopWords.contains(plain) && !Lexicon.stopWords.contains(token.lowered) && !Lexicon.titles.contains(plain)
            && EnglishNormalizer.weekdays[plain] == nil && EnglishNormalizer.months[plain] == nil && !notNames.contains(plain)
            && !roleNouns.contains(plain) && !firstOrSecondPerson.contains(token.lowered) && !genderedPronouns.contains(token.lowered)
            && EnglishNormalizer.units[plain] == nil && EnglishNormalizer.teens[plain] == nil && EnglishNormalizer.tensWords[plain] == nil
    }

    /// A name that may stand in an address term: name-like and letters only (no "'s").
    static func isAddressCandidate(_ token: SpeakerToken) -> Bool {
        isNameLike(token) && token.original.allSatisfy(\.isLetter)
    }
}
