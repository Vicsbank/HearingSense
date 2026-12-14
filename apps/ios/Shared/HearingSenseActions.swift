import AppIntents
import IslandPresentation
import IslandViews
import SwiftUI

// The conversation controls of the Live Activity (Window 7). This folder is compiled into the
// app and into its widget extension: a button in a Live Activity names an App Intent type, and
// the type has to exist where the button is drawn (the extension) and where it runs (the app).
//
// `LiveActivityIntent`: iOS runs `perform()` in the app's process, not in the extension. The
// app is alive there, because a listening session keeps it running. In the extension the
// handler below is never set and `perform()` is never called.
//
// None of these intents is offered to Shortcuts, Siri or the Action Button
// (`isDiscoverable == false`): the Action Button switches listening on and off and nothing
// else. They can only be reached from the expanded Dynamic Island and from the app's own buttons.

enum HearingSenseAction: String, Sendable {
    /// Summarize what was transcribed in the last two minutes.
    case summarize
    /// Keep following the conversation after a summary.
    case continueUnderstanding
    /// Stop following the conversation. Listening for sounds goes on.
    case stopUnderstanding
    /// "Got It": the user has seen the warnings on the island; those whose sound has ended leave.
    case acknowledgeAlerts
}

/// Where the intents hand their action to the app. Set once by the app at launch.
@MainActor
enum HearingSenseActionCenter {
    private static var pending: HearingSenseAction?
    static var handler: (@MainActor (HearingSenseAction) -> Void)? {
        didSet {
            if let pending, let handler { self.pending = nil; handler(pending) }
        }
    }

    static func perform(_ action: HearingSenseAction) {
        if let handler { handler(action) } else { pending = action }
    }
}

/// Where a tap on the Live Activity (or its "Open" control) leads in the app.
enum HearingSenseLink {
    static let conversation = URL(string: "hearingsense://conversation")!
    static let home = URL(string: "hearingsense://home")!

    /// The page of one saved summary. An identifier only: no text of the summary is in the link.
    static func summary(_ id: UUID) -> URL {
        URL(string: "hearingsense://summary/\(id.uuidString)")!
    }

    /// The saved summary a link names, if it is such a link.
    static func summaryID(in url: URL) -> UUID? {
        guard url.scheme == "hearingsense", url.host() == "summary" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    /// Where a touch on the island (outside its buttons) leads: the page of the summary it
    /// shows, otherwise the first screen.
    static func destination(for content: IslandContent) -> URL {
        content.conversation?.recordID.map(summary) ?? home
    }
}

struct SummarizeConversationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Summarize the Last Two Minutes"
    static let isDiscoverable = false
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        HearingSenseActionCenter.perform(.summarize)
        return .result()
    }
}

struct ContinueConversationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Continue Understanding"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        HearingSenseActionCenter.perform(.continueUnderstanding)
        return .result()
    }
}

struct StopConversationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Understanding"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        HearingSenseActionCenter.perform(.stopUnderstanding)
        return .result()
    }
}

struct AcknowledgeAlertsIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Acknowledge Warnings"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        HearingSenseActionCenter.perform(.acknowledgeAlerts)
        return .result()
    }
}

/// "Got It" for warnings that stay on the island until the user has seen them
/// (`IslandContent.needsAcknowledgement`). Tinted like the warning.
struct IslandAcknowledgeButton: View {
    let content: IslandContent

    var body: some View {
        Button(intent: AcknowledgeAlertsIntent()) {
            IslandControlPill(title: "Got It", tint: IslandStyle.tint(for: content), isProminent: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Clears the warning from the Dynamic Island.")
    }
}

/// The two buttons along the bottom of the expanded Dynamic Island, in every state:
///
/// | state | left | right |
/// |---|---|---|
/// | listening, summary ready | Summary | Continue |
/// | summary being written | Summarizing… | Continue |
/// | following a conversation | Summary | Stop |
/// | paused, not updating | none | none |
/// | a warning waits for acknowledgement | Got It | Summary |
///
/// - Summary writes a summary of the last two minutes, or brings a followed one up to date.
/// - Continue keeps following the conversation (a summary is written first when there is none).
/// - Stop ends the following; the summary is finished and saved, listening for sounds goes on.
///
/// Equal weight, one row, one height. Each runs its own App Intent; a touch anywhere else on
/// the island opens the app (`HearingSenseLink.destination`). Touching and holding the island
/// only reveals them; nothing is summarized until the user presses one.
struct IslandControls: View {
    let content: IslandContent
    var isStale = false

    var body: some View {
        if isStale || content.mode == .paused {
            EmptyView()
        } else {
            // One row and nothing above it: the island has no height for more
            // (`IslandMetrics.centerMaxHeight`). While a summary is written the button says so
            // itself, also when a warning has the text above it; the elapsed time is in the centre
            // region (`IslandExpandedCenter`).
            let isSummarizing = content.conversation?.phase == .summarizing
            HStack(spacing: IslandMetrics.margin) {
                if content.needsAcknowledgement, content.conversation == nil {
                    IslandAcknowledgeButton(content: content)
                }
                Button(intent: SummarizeConversationIntent()) {
                    pill(isSummarizing ? "Summarizing…" : "Summary", tint: IslandStyle.conversationTint)
                }
                .accessibilityHint(isSummarizing ? "The summary is being written."
                    : "Summarizes what was transcribed in the last two minutes.")
                if content.conversation?.phase == .following {
                    Button(intent: StopConversationIntent()) {
                        pill("Stop", tint: IslandStyle.stopTint)
                    }
                    .accessibilityHint("Stops following the conversation. Hearing Sense keeps listening for sounds.")
                } else if content.needsAcknowledgement, content.conversation == nil {
                    // Two buttons only: Got It takes Continue's place while a warning waits.
                } else {
                    Button(intent: ContinueConversationIntent()) {
                        pill("Continue", tint: IslandStyle.conversationTint)
                    }
                    .accessibilityHint("Keeps following the conversation: captions and a growing summary.")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func pill(_ title: String, tint: Color) -> some View {
        IslandControlPill(title: title, tint: tint)
    }
}

/// Finished summaries put their controls beside the camera, leaving the bottom region for
/// three readable preview lines within the system's 160 pt expanded-height limit.
struct IslandSummaryHeaderControl: View {
    let content: IslandContent
    let isLeading: Bool

    var body: some View {
        Group {
            if isLeading {
                Button(intent: SummarizeConversationIntent()) {
                    IslandControlPill(title: "Summary", tint: IslandStyle.conversationTint)
                }
            } else if content.conversation?.phase == .following {
                Button(intent: StopConversationIntent()) {
                    IslandControlPill(title: "Stop", tint: IslandStyle.stopTint)
                }
            } else {
                Button(intent: ContinueConversationIntent()) {
                    IslandControlPill(title: "Continue", tint: IslandStyle.conversationTint)
                }
            }
        }
        .frame(width: 104)
        .padding(isLeading ? .leading : .trailing, 8)
        // Down from the top margin: the system's mask cut the capsules' top edge and outer corners.
        .padding(.top, IslandMetrics.headerControlTopPadding)
        .buttonStyle(.plain)
    }
}

/// A control of the expanded island: its word in a capsule, and nothing else. Prominent (the one
/// thing asked of the user, "Got It"): black on the full tint. Otherwise the tint on a faint fill.
private struct IslandControlPill: View {
    let title: String
    let tint: Color
    var isProminent = false
    var body: some View {
        Text(title)
            .font(.callout.weight(.semibold))
            .fontDesign(.rounded)
            .lineLimit(1)
            // Far enough for "Summary" in the 104 pt header capsule at the largest text size the
            // island follows; at 0.85 it was cut to "Summ…".
            .minimumScaleFactor(0.75)
            .contentTransition(.interpolate)
            .dynamicTypeSize(...IslandMetrics.largestTextSize)
            // The label shrinks before it reaches the capsule's ends: at the largest text size
            // "Summary" filled the 104 pt header capsule from edge to edge.
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: IslandMetrics.controlHeight)
            .foregroundStyle(isProminent ? Color.black : tint)
            .background(tint.opacity(isProminent ? 1 : 0.24), in: Capsule())
    }
}

/// The trailing region of the expanded Dynamic Island: the session timer. In the summary layout
/// it is part of the small header beside the camera.
struct IslandTrailingControl: View {
    let content: IslandContent
    let sessionStart: Date
    var isStale = false

    var body: some View {
        if !isStale, content.summaryConversation != nil {
            Text(sessionStart, style: .timer)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .dynamicTypeSize(...IslandMetrics.largestTextSize)
                .frame(maxWidth: 52, alignment: .trailing)
                .frame(height: IslandMetrics.headerHeight)
                .padding(.trailing, IslandMetrics.margin)
                .accessibilityHidden(true)
        } else {
            IslandExpandedTrailing(content, sessionStart: sessionStart)
        }
    }
}
