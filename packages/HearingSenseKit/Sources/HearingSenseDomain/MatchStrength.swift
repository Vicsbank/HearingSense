import Foundation

/// Coarse strength of the classifier's match for the sound shown. Ordinal; derived from an
/// uncalibrated score. Not a probability that the label is correct.
///
/// Separate from `EventQuality`, whose `strong` needs three supporting windows: events confirm on
/// one or two, so a level taken from the quality could never say "strong" when a sound is first
/// shown. This level uses the peak score and the window count only. Both only grow for one event,
/// so the level never falls while the event lasts.
public enum MatchStrength: Int, Hashable, Comparable, Sendable, Codable, CaseIterable {
    case faint = 1, moderate = 2, strong = 3

    public static func < (lhs: MatchStrength, rhs: MatchStrength) -> Bool { lhs.rawValue < rhs.rawValue }

    /// strong: peak ≥ 0.7. moderate: peak ≥ 0.5, or at least 3 supporting windows. Otherwise faint.
    /// The two score constants are those of `EventQuality.assess`; they are provisional and not
    /// tuned on a device.
    public static func assess(_ evidence: EventEvidence) -> MatchStrength {
        let peak = evidence.peakScore.rawValue
        if peak >= 0.7 { return .strong }
        if peak >= 0.5 || evidence.supportingWindows >= 3 { return .moderate }
        return .faint
    }

    /// Visible text and VoiceOver value. Words only: the level is never shown as a number.
    public var displayName: String {
        switch self {
        case .faint: "Faint match"
        case .moderate: "Moderate match"
        case .strong: "Strong match"
        }
    }

    /// Lit segments of three.
    public var level: Int { rawValue }

    public static let accessibilityHint = "Match strength is a score level, not a probability."

    /// The classifier's own speech kind. Speech never gets a match level, also when this kind is
    /// the sound on display: the attention engine handles it as speech, not as a sound
    /// (`AttentionConfiguration.speechKindID`, the same id), and the icon channel and the home
    /// screen follow it. Other kinds of the speech category (shouting) are sounds and get one.
    public static let speechKindID = "speech"

    /// Decodes the raw value and clamps it into 1...3, so that a content state written by another
    /// build still decodes.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(Int.self)
        self = MatchStrength(rawValue: min(max(raw, 1), 3)) ?? .faint
    }
}
