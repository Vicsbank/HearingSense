import Foundation
import SummaryPostprocessing

/// A summary the user asked for, as it is kept in the app's history (Window 6).
///
/// It holds the summary and nothing else of the conversation: no transcript. The audio of the
/// speech it was written from is kept beside it, in `SummaryAudioArchive`, under the record's id
/// (speaker-diarization feature), and is deleted with it.
public struct ConversationRecord: Identifiable, Hashable, Sendable, Codable {
    public enum Status: String, Hashable, Sendable, Codable {
        /// The user is still following this conversation; the summary may be extended.
        case continuing
        case completed
    }

    public var id: UUID
    public var title: String
    public var summary: String
    public var keyPoints: [String]
    public var caveats: [String]
    public var createdAt: Date
    public var updatedAt: Date
    public var status: Status
    /// The user changed the title or the text. Their wording is never overwritten afterwards.
    public var isUserEdited: Bool
    /// The time span of the speech the summary covers.
    public var coveredFrom: Date?
    public var coveredTo: Date?
    /// False when no summary could be written (too little speech, or no language model).
    public var isSummary: Bool
    /// Window 9: the engine(s) that wrote the summary ("Qwen (Qwen3.5-4B-MLX-4bit)", "Apple on-device model");
    /// nil for records saved before engines were recorded. A name only.
    public var engineLabel: String?
    /// Window 9: why the preferred engine (Qwen) was not used for this summary — a code such as
    /// "qwen_model_not_installed" or "timeout"; nil when it was used.
    public var fallbackReason: String?
    /// Speaker-diarization feature: statements of the summary with the speakers ("Speaker 1") who
    /// said the lines that support them. nil or empty: not known (older records, no usable audio,
    /// or nothing could be attributed with certainty).
    public var speakerStatements: [AttributedStatement]?

    public init(id: UUID = UUID(), title: String, summary: String, keyPoints: [String] = [], caveats: [String] = [],
                createdAt: Date, updatedAt: Date? = nil, status: Status = .completed, isUserEdited: Bool = false,
                coveredFrom: Date? = nil, coveredTo: Date? = nil, isSummary: Bool = true)
    {
        self.id = id
        self.title = title
        self.summary = summary
        self.keyPoints = keyPoints
        self.caveats = caveats
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.status = status
        self.isUserEdited = isUserEdited
        self.coveredFrom = coveredFrom
        self.coveredTo = coveredTo
        self.isSummary = isSummary
    }

    public init(recap: ConversationRecap, id: UUID = UUID(), at date: Date, status: Status) {
        self.init(id: id, title: recap.title, summary: recap.summary, keyPoints: recap.keyPoints, caveats: recap.caveats,
                  createdAt: date, status: status, coveredFrom: recap.coveredFrom, coveredTo: recap.coveredTo,
                  isSummary: recap.isSummary)
        engineLabel = recap.engineLabel
        fallbackReason = recap.fallbackReason
        speakerStatements = recap.speakerStatements.isEmpty ? nil : recap.speakerStatements
    }

    /// Takes over a newer recap of the same session. Once the user has edited the record, their
    /// title and text stay; only new key points are added below them.
    public mutating func apply(_ recap: ConversationRecap, at date: Date, status: Status) {
        if isUserEdited {
            for point in recap.keyPoints where !keyPoints.contains(point) { keyPoints.append(point) }
        } else {
            title = recap.title
            summary = recap.summary
            keyPoints = recap.keyPoints
            isSummary = recap.isSummary
            speakerStatements = recap.speakerStatements.isEmpty ? nil : recap.speakerStatements
        }
        caveats = recap.caveats
        if let label = recap.engineLabel { engineLabel = label }
        if recap.fallbackReason != nil { fallbackReason = recap.fallbackReason }
        coveredFrom = coveredFrom ?? recap.coveredFrom
        coveredTo = recap.coveredTo ?? coveredTo
        updatedAt = date
        self.status = status
    }

    public mutating func edit(title: String, summary: String, at date: Date) {
        let newTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard newTitle != self.title || newSummary != self.summary else { return }
        self.title = newTitle.isEmpty ? ConversationRecapEngine.untitled : newTitle
        if newSummary != self.summary {
            // The user's own wording was not checked against who said what: only attributions of
            // key points (which cannot be edited) stay.
            speakerStatements = speakerStatements?.filter(\.isKeyPoint)
            if speakerStatements?.isEmpty == true { speakerStatements = nil }
        }
        self.summary = newSummary
        isUserEdited = true
        updatedAt = date
    }

    /// Everything that can be searched and copied.
    public var fullText: String {
        var parts = [title, summary]
        if !keyPoints.isEmpty { parts.append(keyPoints.map { "• " + $0 }.joined(separator: "\n")) }
        let said = SpeakerStatementText.lines(speakerStatements ?? [])
        if !said.isEmpty { parts.append((["Who said what"] + said).joined(separator: "\n")) }
        if !caveats.isEmpty { parts.append(caveats.map { "Note: " + $0 }.joined(separator: "\n")) }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Lower-cased and without diacritics, for search.
    public var searchText: String { Self.fold(fullText) }

    /// True when every word of the query occurs somewhere in the record.
    public func matches(_ query: String) -> Bool {
        let terms = Self.fold(query).split(whereSeparator: \.isWhitespace)
        let text = searchText
        return terms.allSatisfy { text.contains($0) }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// How attributed statements are shown: "Speaker 1", "Speakers 1 and 2".
public enum SpeakerStatementText {
    public static func label(_ speakers: [Int]) -> String {
        let numbers = speakers.sorted().map(String.init)
        switch numbers.count {
        case 0: return ""
        case 1: return "Speaker " + numbers[0]
        case 2: return "Speakers " + numbers[0] + " and " + numbers[1]
        default: return "Speakers " + numbers.dropLast().joined(separator: ", ") + " and " + numbers[numbers.count - 1]
        }
    }

    /// The statements grouped by who said them, in order of first appearance: summary statements
    /// first; a key point only when no summary statement of the same speakers says the same text.
    public static func groups(_ statements: [AttributedStatement]) -> [(label: String, statements: [String])] {
        var order: [[Int]] = []
        var grouped: [[Int]: [String]] = [:]
        for statement in statements.filter({ !$0.isKeyPoint }) + statements.filter(\.isKeyPoint) where !statement.speakers.isEmpty {
            let key = statement.speakers.sorted()
            if grouped[key] == nil { order.append(key) }
            if grouped[key]?.contains(statement.statement) != true { grouped[key, default: []].append(statement.statement) }
        }
        return order.sorted { $0.count != $1.count ? $0.count < $1.count : $0.lexicographicallyPrecedes($1) }
            .map { (label($0), grouped[$0] ?? []) }
    }

    /// Shown above the key points whose speaker the audio did not clearly show.
    public static let unclearLabel = "Someone (voice not clear)"

    /// The key points no speaker is named for: said by somebody, the audio does not clearly show
    /// by whom (people talking at once, a change of voice inside the lines it rests on, or more
    /// voices than are named). Empty when nothing at all is attributed: there is then no
    /// "Who said what" to complete.
    public static func unclear(keyPoints: [String], statements: [AttributedStatement]) -> [String] {
        let named = Set(statements.filter { !$0.speakers.isEmpty }.map(\.statement))
        guard !named.isEmpty else { return [] }
        var seen: Set<String> = []
        return keyPoints.filter { !named.contains($0) && seen.insert($0).inserted }
    }

    /// One line per statement: "Speaker 1: …".
    public static func lines(_ statements: [AttributedStatement]) -> [String] {
        groups(statements).flatMap { group in group.statements.map { group.label + ": " + $0 } }
    }
}

/// Where requested summaries are kept. The app's implementation stores them on the device only
/// (SwiftData, file protection); tests use `InMemoryConversationHistory`.
public protocol ConversationHistoryStoring {
    /// Newest first.
    func all() throws -> [ConversationRecord]
    func record(_ id: UUID) throws -> ConversationRecord?
    /// Inserts, or replaces the record with the same id.
    func save(_ record: ConversationRecord) throws
    func delete(_ id: UUID) throws
    func deleteAll() throws
}

extension ConversationHistoryStoring {
    public func search(_ query: String) throws -> [ConversationRecord] {
        let records = try all()
        return query.trimmingCharacters(in: .whitespaces).isEmpty ? records : records.filter { $0.matches(query) }
    }

    /// Records left in `continuing` by a session that ended without finalizing (the app was
    /// terminated): they are completed the next time the store is opened.
    public func completeInterrupted(at date: Date) throws {
        for var record in try all() where record.status == .continuing {
            record.status = .completed
            try save(record)
        }
    }
}

public final class InMemoryConversationHistory: ConversationHistoryStoring {
    private var records: [UUID: ConversationRecord] = [:]

    public init() {}

    public func all() -> [ConversationRecord] { records.values.sorted { $0.createdAt > $1.createdAt } }
    public func record(_ id: UUID) -> ConversationRecord? { records[id] }
    public func save(_ record: ConversationRecord) { records[record.id] = record }
    public func delete(_ id: UUID) { records[id] = nil }
    public func deleteAll() { records.removeAll() }
}
