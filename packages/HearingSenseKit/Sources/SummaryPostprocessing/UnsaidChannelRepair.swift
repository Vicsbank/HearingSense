import Foundation

/// Window 10: a channel the recap put on a message that was said without one, taken out of the
/// statement: "A reminder email to all families will be sent" for "I will send a reminder to all
/// families" becomes "A reminder to all families will be sent".
///
/// A general check for unsaid content words would remove every paraphrase; this one is a closed
/// pattern, so that a channel said in other words is never cut:
/// - Form: a message noun of a closed list ("reminder", "confirmation", "invitation", "update",
///   "notice", "notification", "alert", "announcement", "receipt") with a channel noun in the
///   singular right after it ("reminder email", "confirmation call") or, after "the", "a", "this",
///   "their" …, right before it ("the email reminder", "a text confirmation"). Channel nouns:
///   "email", "text", "message", "call", "letter", "voicemail". A channel verb ("will email") is
///   left as it is.
/// - Tied to what was said: the message was said (the noun or its verb, "remind"), and no line
///   that says it, nor the two lines before and after such a line, names any channel at all
///   ("email", "mail", "text", "message", "call", "phone", "letter", "write", "post", "app",
///   "online" …): "text me a reminder" keeps "reminder message", and a message said nowhere keeps
///   its channel too.
/// - Clean edit: after the message noun only before the end, a punctuation mark or a word of a
///   closed list ("to", "on", "will", a weekday …), never "reminder email address"; before it only
///   when the article still fits ("a reminder", "an update"; never "an email reminder").
///
/// Fail closed: anything else stays as it is. Pure and in memory: nothing here is stored or logged.
public enum UnsaidChannelRepair {
    /// `statement` without each channel put on a message that was said without one; every other
    /// character unchanged. The statement itself when nothing qualifies.
    public static func repaired(_ statement: String, transcript: AnalyzedTranscript) -> String {
        let lowered = statement.lowercased()
        guard deletableChannels.contains(where: { lowered.contains($0) }) else { return statement }
        let whole = NSRange(statement.startIndex..., in: statement)
        var deletions: [Range<String.Index>] = []
        // "reminder email": the space and the channel go.
        if let expression = try? NSRegularExpression(pattern: afterPattern, options: [.caseInsensitive]) {
            for match in expression.matches(in: statement, range: whole) {
                guard let noun = Range(match.range(at: 1), in: statement), let gap = Range(match.range(at: 2), in: statement),
                      let channel = Range(match.range(at: 3), in: statement),
                      EditBoundary.endsCleanly(after: channel.upperBound, in: statement, followers: followers),
                      isUnsaid(on: statement[noun].lowercased(), in: transcript)
                else { continue }
                deletions.append(gap.lowerBound ..< channel.upperBound)
            }
        }
        // "the email reminder": the channel and the space after it go.
        if let expression = try? NSRegularExpression(pattern: beforePattern, options: [.caseInsensitive]) {
            for match in expression.matches(in: statement, range: whole) {
                guard let article = Range(match.range(at: 1), in: statement), let channel = Range(match.range(at: 2), in: statement),
                      let gap = Range(match.range(at: 3), in: statement), let noun = Range(match.range(at: 4), in: statement)
                else { continue }
                let word = statement[noun].lowercased()
                let startsWithVowel = word.first.map { "aeiou".contains($0) } ?? false
                switch statement[article].lowercased() {
                case "a": if startsWithVowel { continue }
                case "an": if !startsWithVowel { continue }
                default: break
                }
                guard isUnsaid(on: word, in: transcript) else { continue }
                deletions.append(channel.lowerBound ..< gap.upperBound)
            }
        }
        guard !deletions.isEmpty else { return statement }
        return EditBoundary.removing(deletions, from: statement)
    }

    // MARK: Closed lists (lower-cased)

    /// Message nouns and the words that say the same message ("remind" for "reminder").
    static let messageForms: [String: [String]] = [
        "reminder": ["reminder", "remind"], "confirmation": ["confirmation", "confirm"],
        "invitation": ["invitation", "invite"], "invite": ["invitation", "invite"], "update": ["update"],
        "notice": ["notice"], "notification": ["notification", "notify"], "alert": ["alert"],
        "announcement": ["announcement", "announce"], "receipt": ["receipt"],
    ]
    /// Channel nouns that may be taken out (singular only: "reminder emails" keeps its verb's number).
    static let deletableChannels = ["email", "text", "message", "call", "letter", "voicemail"]
    /// Determiners before "<channel> <message>".
    static let articles = ["the", "a", "an", "this", "that", "their", "his", "her", "its", "our", "your", "my", "one", "each", "every"]
    /// Any word of a line that names a way of sending something: one near the message keeps the channel.
    static let channelWords: Set<String> = [
        "email", "emails", "emailed", "emailing", "mail", "mails", "mailed", "mailing", "text", "texts", "texted", "texting",
        "message", "messages", "messaged", "messaging", "sms", "call", "calls", "called", "calling", "phone", "phones",
        "phoned", "ring", "rang", "letter", "letters", "write", "writes", "wrote", "written", "writing", "post", "posts",
        "posted", "posting", "voicemail", "voicemails", "chat", "chats", "app", "apps", "online", "website", "portal",
        "newsletter", "note", "notes", "flyer", "flyers", "notify", "notified", "notification", "notifications", "whatsapp",
        "dm", "inbox",
    ]
    /// Words that may follow "<message> <channel>" once the channel is gone (also a weekday or a
    /// month): function words and the verbs a message is the subject of. A noun ("address") is not
    /// one of them, so "reminder email address" stays.
    static let followers: Set<String> = [
        "to", "for", "on", "in", "at", "about", "regarding", "with", "from", "by", "before", "after", "and", "or", "but",
        "so", "then", "once", "if", "when", "that", "which", "will", "would", "was", "is", "are", "were", "has", "had",
        "have", "should", "can", "could", "may", "might", "must", "this", "next", "today", "tomorrow", "tonight", "every",
        "each", "goes", "went", "comes", "came", "arrives", "arrived", "says", "said", "asks", "asked", "reminds", "lists",
        "includes", "covers", "confirms", "follows",
    ]
    /// Lines before and after a line that says the message whose channel words count.
    static let reach = 2

    private static let messageAlternatives: String = messageForms.keys.sorted().joined(separator: "|")
    private static let channelAlternatives: String = deletableChannels.joined(separator: "|")
    private static let articleAlternatives: String = articles.joined(separator: "|")
    /// Groups: 1 message noun, 2 space, 3 channel ("reminder email").
    static let afterPattern: String = [
        #"(?<![\p{L}\p{N}'])("#, messageAlternatives, #")(\s+)("#, channelAlternatives, #")(?![\p{L}\p{N}'\-])"#,
    ].joined()
    /// Groups: 1 article, 2 channel, 3 space, 4 message noun, singular ("the email reminders").
    static let beforePattern: String = [
        #"(?<![\p{L}\p{N}'])("#, articleAlternatives, #")\s+("#, channelAlternatives, #")(\s+)("#, messageAlternatives,
        #")s?(?![\p{L}\p{N}'\-])"#,
    ].joined()

    // MARK: The transcript

    /// The message was said, and nothing near any line that says it names a channel.
    static func isUnsaid(on noun: String, in transcript: AnalyzedTranscript) -> Bool {
        guard let forms = messageForms[noun] else { return false }
        let stems = Set(forms.map { Lexicon.stem($0) })
        let lines = transcript.lines
        let said = lines.indices.filter { index in
            lines[index].tokens.contains { $0.kind == .word && stems.contains(Lexicon.stem($0.text)) }
        }
        guard !said.isEmpty else { return false }
        for index in said {
            for nearby in max(0, index - reach) ... min(lines.count - 1, index + reach) where lines[nearby].containsWord(in: channelWords) {
                return false
            }
        }
        return true
    }
}
