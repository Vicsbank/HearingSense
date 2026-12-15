import HearingSenseDomain
import IslandPresentation
import SwiftUI

// The pieces of the Live Activity, shared by the widget extension (which places them in the
// Dynamic Island regions and on the Lock Screen) and the app (which previews them). They draw
// `IslandContent` and decide nothing.
//
// Presentations:
// - compact / minimal: icons only, for every mode.
// - expanded (touch and hold): the current sound and the listening status with the acoustic
//   scene; text for attention episodes; the state of a summary the user asked for; and the
//   controls the widget extension puts into the bottom region (Summarize, Continue, Stop).
// - Lock Screen: icon-focused for every mode and priority; no event text, no speech text.

/// Sizes of the expanded presentation: one row height for the icon, the text and the timer, so
/// that their centres line up, and one margin for the bottom region.
public enum IslandMetrics {
    public static let rowHeight: CGFloat = 44
    public static let iconSize: CGFloat = 24
    public static let margin: CGFloat = 8
    public static let spacing: CGFloat = 8
    /// Height of a control in the bottom region.
    public static let controlHeight: CGFloat = 44
    /// The system draws the expanded island's content through a mask that lies inside the island's
    /// edge: 13 pt on every side with corners of about 35 pt (measured on the iPhone 17, iOS 27). It
    /// does not follow the content margins, so what lies in the outer 13 pt is cut off, and a capsule
    /// that touches the mask's straight edges still loses its outer corners. The paddings below
    /// keep the controls and the text inside it (pixel checks: UI test IslandWarningLayoutTests).
    ///
    /// Below the controls of the bottom region, on top of the 8 pt bottom margin: their bottom
    /// edge is then 18 pt above the island's edge, 5 pt inside the mask.
    public static let controlBottomPadding: CGFloat = 10
    /// Beside the controls of the bottom region, on top of the 12 pt side margin: 19 pt from the
    /// island's edge. With `controlBottomPadding` a 44 pt capsule's corner clears the mask's corner.
    public static let controlSidePadding: CGFloat = 7
    /// Below and beside the preview text of the summary layout, on top of the margins: the text's
    /// box is then 7 pt above the mask's bottom edge and 12 pt inside its sides. Less, and the
    /// mask's bottom corners cut the first and the last letter of the third line ("graphs" read
    /// "raphs"). More at the bottom, and three lines at the largest text size the island follows
    /// pass its 160 pt limit.
    public static let previewBottomPadding: CGFloat = 12
    public static let previewSidePadding: CGFloat = 13
    /// Above the controls beside the camera in the summary layout, on top of the 8 pt top margin:
    /// their top edge is then 17 pt below the island's edge and their outer corners clear the mask's.
    public static let headerControlTopPadding: CGFloat = 9
    /// The most the centre region may grow. The expanded island is at most 160 pt tall; the centre
    /// region begins below the 37 pt sensor housing, and the gap to the controls (8 pt), the
    /// controls (44 pt), `controlBottomPadding` and the bottom margin need 70 pt. Text in the centre
    /// scales down or is shortened rather than push the controls out of the mask.
    public static let centerMaxHeight: CGFloat = 52
    /// Width of the session timer beside the camera: "59:59" at the largest size the island follows;
    /// a longer session's "1:00:00" scales down into it.
    public static let timerWidth: CGFloat = 44
    /// Height of the header beside the camera in the summary layout: its label and its one
    /// small control (Open, Stop).
    public static let headerHeight: CGFloat = 20
    /// Lines of preview text under the summary's title.
    public static let previewLines = 3
    /// Shared width for preview selection and expanded-island rendering: the text has 325 pt on
    /// the iPhone 17 (the island's 373 pt less the side margins and `previewSidePadding` on either
    /// side). A preview measured for a wider line can need a fourth line here.
    public static let previewWidth: CGFloat = 324
    /// The summary layout follows the user's text size up to here. Beyond it the island's fixed
    /// height would cut the text; the full summary in the app follows every size.
    public static let largestTextSize = DynamicTypeSize.xLarge

    // Match strength (`IslandMatchRing`). The ring takes the outer 2.5 pt of the icon's 44 pt frame,
    // so its outline is that of the disc without a ring and nothing moves towards the system's mask.
    public static let ringLitWidth: CGFloat = 2.5
    public static let ringUnlitWidth: CGFloat = 1.5
    /// Between the ring and the disc inside it.
    public static let ringGap: CGFloat = 1.5
    /// `rowHeight` less the ring and the gap on either side.
    public static let ringedDiscDiameter: CGFloat = 36
    /// The expanded icon inside the smaller disc: wide and custom glyphs stay within it.
    public static let ringedIconSize: CGFloat = 22
    public static let lockScreenRingedIconSize: CGFloat = 24
    /// Whether the compact island shows the level as dots under an ordinary sound's icon. Off until
    /// the dots have been judged on a physical iPhone: under a 15 pt icon they may not be countable.
    public static let compactShowsMatch = false
}

extension IslandContent {
    /// The summary layout applies: a summary is ready or a conversation is followed, and no
    /// attention episode or pause has the island. Then the expanded presentation is a small
    /// header beside the camera (what this is, and one small control) and one full-width column
    /// of text below it — title and preview on one leading edge — instead of icon, text and
    /// control in three regions that the system sizes independently.
    public var summaryConversation: IslandConversation? {
        guard mode != .attention, mode != .paused, let conversation,
              conversation.phase == .summaryReady || conversation.phase == .following else { return nil }
        return conversation
    }
}

public enum IslandStyle {
    /// Colour by channel and priority. Never the only carrier of meaning: attention episodes
    /// also get a mark (`IslandPriorityMark`) and an accessibility label.
    public static func tint(for content: IslandContent) -> Color {
        switch content.mode {
        case .listening, .paused: .white.opacity(0.75)
        case .ambient: ambientTint
        case .attention: tint(for: content.priority ?? .normal)
        }
    }

    // The island's own colours, on its black: two cool ones for what is merely heard or said, three
    // warm ones for what needs attention. Each is bright enough to carry black text when it fills a
    // control or the icon's disc.
    /// Ordinary sounds.
    public static let ambientTint = Color(red: 0.17, green: 0.96, blue: 0.75)
    /// A requested summary and a followed conversation.
    public static let conversationTint = Color(red: 0.36, green: 0.78, blue: 1.0)

    public static func tint(for priority: AttentionPriority) -> Color {
        switch priority {
        case .urgent: Color(red: 1.0, green: 0.27, blue: 0.33)
        case .high: Color(red: 1.0, green: 0.58, blue: 0.16)
        case .normal: Color(red: 1.0, green: 0.82, blue: 0.25)
        case .low, .ambient: ambientTint
        }
    }

    /// Whether the expanded icon is drawn in black on a disc of the full tint: high and urgent
    /// episodes. The others get the tinted icon on a faint disc.
    public static func fillsIconDisc(for content: IslandContent) -> Bool {
        content.mode == .attention && (content.priority ?? .normal) >= .high
    }

    /// "Stop" (following a conversation).
    public static let stopTint = tint(for: .high)

    /// Unlit segments of the match ring: about 3.4:1 on the island's black (calculated, not measured).
    public static let matchTrack = Color.white.opacity(0.38)

    /// Behind the Lock Screen presentation.
    public static let lockScreenBackground = Color(red: 0.03, green: 0.04, blue: 0.09).opacity(0.72)
}

/// The app's own glyph, shown while it listens and nothing is recognized: the six bars of the app
/// icon (`tools/make_app_icon.swift`). It takes its size from the font and its colour from the
/// foreground style, like a symbol image.
public struct IslandBrandMark: View {
    /// Bar heights as fractions of the glyph's side.
    private static let heights: [CGFloat] = [0.27, 0.59, 1.0, 0.45, 0.75, 0.34]

    public init() {}

    public var body: some View {
        // An invisible symbol of the same font gives the drawing the size a symbol would have.
        Image(systemName: "circle")
            .hidden()
            .overlay {
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    let width = side * 0.11
                    HStack(spacing: (side - width * CGFloat(Self.heights.count)) / CGFloat(Self.heights.count - 1)) {
                        ForEach(Self.heights.indices, id: \.self) { index in
                            Capsule().frame(width: width, height: side * Self.heights[index])
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
    }
}

/// The one icon of the current content.
public struct IslandIcon: View {
    let content: IslandContent
    var isStale: Bool
    /// Drawn in black, for a disc of the full tint behind it.
    var isOnTint: Bool

    public init(_ content: IslandContent, isStale: Bool = false, isOnTint: Bool = false) {
        self.content = content
        self.isStale = isStale
        self.isOnTint = isOnTint
    }

    public var body: some View {
        Group {
            if !isStale, content.symbolName == IslandSymbol.listening {
                IslandBrandMark()
            } else {
                SoundSymbolImage(isStale ? IslandSymbol.stale : content.symbolName)
                    .symbolRenderingMode(.hierarchical)
                    .fontWeight(content.mode == .attention ? .bold : .medium)
                    .contentTransition(.symbolEffect(.replace))
                    // A new episode's icon arrives with one bounce. (A Live Activity animates when its
                    // content changes and at no other time.)
                    .symbolEffect(.bounce, value: content.mode == .attention ? content.since : nil)
            }
        }
        .foregroundStyle(isStale ? Color.white.opacity(0.5) : isOnTint ? Color.black : IslandStyle.tint(for: content))
        .accessibilityLabel(isStale ? "Hearing Sense is not updating" : content.spokenLabel)
    }
}

/// Priority as a level, so that it does not depend on colour: three rising bars, of which one
/// (normal), two (high) or all three (urgent) are lit.
public struct IslandPriorityMark: View {
    let priority: AttentionPriority

    public init(_ priority: AttentionPriority) {
        self.priority = priority
    }

    public var body: some View {
        let level = priority == .urgent ? 3 : priority == .high ? 2 : 1
        // 12 pt wide and no wider: in the expanded island it stands beside the timer, and every point
        // of the trailing region is a point of gap between the icon and the title on the other side.
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(IslandStyle.tint(for: priority).opacity(index < level ? 1 : 0.28))
                    .frame(width: 3, height: 6 + 4 * CGFloat(index))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(priority.displayName) priority")
    }
}

// MARK: - Compact and minimal (icons only)

/// Left of the camera. Listening and ordinary sounds: the app's glyph. Attention: the episode's icon.
public struct IslandCompactLeading: View {
    let content: IslandContent
    var isStale: Bool

    public init(_ content: IslandContent, isStale: Bool = false) {
        self.content = content
        self.isStale = isStale
    }

    public var body: some View {
        Group {
            if !isStale, content.mode != .attention, content.mode != .paused, let conversation = content.conversation,
               conversation.isActive
            {
                // A summary is being written or a conversation is followed: said by a bubble
                // here, while the sound's icon keeps its place on the other side.
                Image(systemName: conversation.symbolName)
                    .foregroundStyle(IslandStyle.conversationTint)
                    .accessibilityLabel(conversation.title)
            } else if content.mode == .ambient, !isStale {
                IslandBrandMark()
                    .foregroundStyle(.white.opacity(0.6))
                    .accessibilityLabel("Hearing Sense is listening")
            } else {
                IslandIcon(content, isStale: isStale)
            }
        }
        .font(.system(size: 15))
        .padding(.leading, 2)
    }
}

/// Right of the camera. Ordinary sound: its icon. Attention: the priority mark. Otherwise empty.
public struct IslandCompactTrailing: View {
    let content: IslandContent
    var isStale: Bool
    /// Match strength as dots under an ordinary sound's icon (`IslandMetrics.compactShowsMatch`).
    var showsMatch: Bool

    public init(_ content: IslandContent, isStale: Bool = false, showsMatch: Bool = IslandMetrics.compactShowsMatch) {
        self.content = content
        self.isStale = isStale
        self.showsMatch = showsMatch
    }

    public var body: some View {
        Group {
            if isStale {
                EmptyView()
            } else if content.mode == .ambient {
                let strength = showsMatch ? content.shownMatchStrength() : nil
                IslandIcon(content).font(.system(size: 15))
                    .accessibilityValue(strength?.displayName ?? "")
                    // An overlay 2 pt below the icon: the icon keeps its vertical centre and the
                    // side gets no wider.
                    .overlay(alignment: .bottom) {
                        if let strength {
                            IslandMatchDots(strength, tint: IslandStyle.tint(for: content)).fixedSize().offset(y: 6)
                        }
                    }
            } else if content.mode == .attention, let priority = content.priority {
                IslandPriorityMark(priority)
            }
        }
        .padding(.trailing, 2)
    }
}

/// The single icon shown when another activity shares the island.
public struct IslandMinimal: View {
    let content: IslandContent
    var isStale: Bool

    public init(_ content: IslandContent, isStale: Bool = false) {
        self.content = content
        self.isStale = isStale
    }

    public var body: some View {
        IslandIcon(content, isStale: isStale).font(.system(size: 14))
    }
}

// MARK: - Expanded

public struct IslandExpandedLeading: View {
    let content: IslandContent
    var isStale: Bool

    public init(_ content: IslandContent, isStale: Bool = false) {
        self.content = content
        self.isStale = isStale
    }

    public var body: some View {
        if !isStale, let conversation = content.summaryConversation {
            // Summary layout (the app's own picture of the island; the widget puts a control here).
            Text(conversation.phase == .following ? "Following" : "Summary")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(IslandStyle.conversationTint)
            .lineLimit(1)
            .fixedSize()
            .dynamicTypeSize(...IslandMetrics.largestTextSize)
            .frame(height: IslandMetrics.headerHeight)
            .padding(.leading, IslandMetrics.margin)
        } else {
            let fills = !isStale && IslandStyle.fillsIconDisc(for: content)
            if let strength = content.shownMatchStrength(isStale: isStale) {
                // Match strength: a smaller disc with the ring around it, in the same 44 pt frame.
                // The ring lies on black outside the disc, so a disc of the full tint needs no
                // special case.
                IslandIcon(content, isOnTint: fills)
                    .font(.system(size: IslandMetrics.ringedIconSize))
                    .accessibilityValue(strength.displayName)
                    .frame(width: IslandMetrics.ringedDiscDiameter, height: IslandMetrics.ringedDiscDiameter)
                    .background(IslandStyle.tint(for: content).opacity(fills ? 1 : 0.2), in: Circle())
                    .frame(width: IslandMetrics.rowHeight, height: IslandMetrics.rowHeight)
                    .overlay { IslandMatchRing(strength, tint: IslandStyle.tint(for: content)) }
                    .padding(.leading, IslandMetrics.margin / 2)
            } else {
                IslandIcon(content, isStale: isStale, isOnTint: fills)
                    .font(.system(size: IslandMetrics.iconSize))
                    .frame(width: IslandMetrics.rowHeight, height: IslandMetrics.rowHeight)
                    .background(IslandStyle.tint(for: content).opacity(fills ? 1 : 0.2), in: Circle())
                    .padding(.leading, IslandMetrics.margin / 2)
            }
        }
    }
}

public struct IslandExpandedTrailing: View {
    let content: IslandContent
    let sessionStart: Date

    public init(_ content: IslandContent, sessionStart: Date) {
        self.content = content
        self.sessionStart = sessionStart
    }

    public var body: some View {
        HStack(spacing: 3.5) {
            if content.mode == .attention, let priority = content.priority {
                IslandPriorityMark(priority)
            }
            // Counts up without any update from the app.
            // A fixed width and one line: with a flexible width the system squeezed the trailing
            // region and the timer wrapped ("0:1" / "0"); `fixedSize` is no answer, a timer's ideal
            // width is unbounded and it broke the whole row.
            Text(timerStart, style: .timer)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: IslandMetrics.timerWidth, alignment: .trailing)
                .accessibilityHidden(true)
                .accessibilityIdentifier("island.session-timer") // Layout test (IslandWarningLayoutTests).
        }
        .fontDesign(.rounded)
        .dynamicTypeSize(...IslandMetrics.largestTextSize)
        .frame(height: IslandMetrics.rowHeight, alignment: .center)
        // 2 pt and no more: the region ends 12 pt from the island's edge and the system's mask 13 pt
        // from it, so a timer that fills its width would lose a point of its last digit. The system
        // gives the leading region the trailing region's width, and every further point here is a
        // gap between the icon and the title on the other side.
        .padding(.trailing, 2)
    }

    /// What the timer counts from: a warning's first appearance, the request for a summary that is
    /// being written, otherwise the session's start.
    private var timerStart: Date {
        if content.mode == .attention { return content.since }
        if content.mode != .paused, let conversation = content.conversation, conversation.phase == .summarizing {
            return conversation.since
        }
        return sessionStart
    }
}

/// The text of the expanded presentation. Ordinary sounds get no text of their own: the
/// expanded island then says that the app is listening, or shows the latest speech summary.
public struct IslandExpandedCenter: View {
    let content: IslandContent
    var isStale: Bool

    public init(_ content: IslandContent, isStale: Bool = false) {
        self.content = content
        self.isStale = isStale
    }

    public var body: some View {
        if !isStale, content.summaryConversation != nil {
            // Summary layout: title and text are in the bottom region, across the full width.
            EmptyView()
        } else {
            text
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isStale {
                Text("Not Updating").font(.headline)
                secondary("Open Hearing Sense")
            } else if content.mode == .attention, let headline = content.headline {
                if addsMatchLine {
                    // The match word is the one case that adds a line where there was none: a
                    // headline of two lines keeps its second line and the word is left out. (The
                    // ring and the icon's accessibility value still carry the level.)
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            attentionHeadline(headline)
                            attentionDetail
                        }
                        attentionHeadline(headline)
                    }
                } else {
                    attentionHeadline(headline)
                    attentionDetail
                }
            } else if content.mode != .paused, let conversation = content.conversation {
                switch conversation.phase {
                case .summarizing:
                    Text("Summarizing…").font(.headline).lineLimit(1)
                    // How long it has taken counts up in the trailing region
                    // (`IslandExpandedTrailing`), without an update from the app.
                    secondary("The last two minutes")
                case .summaryReady, .following:
                    // Only while an attention episode has the island (see `summaryConversation`),
                    // and then the branch above is taken; kept for completeness.
                    Text(conversation.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                case .notice:
                    Text(conversation.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    if let message = conversation.message { secondary(message, lines: 2) }
                }
            } else if content.mode != .paused, let recent = content.recentSummary {
                // The episode is over or gave way to an ordinary sound; its summary stays readable
                // for a short while. Speech-derived: hidden wherever the system redacts content.
                Text("“\(recent)”")
                    .privacySensitive()
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                recentCaption
            } else {
                // The current sound by name (the icon's label), or that nothing is recognized.
                Text(content.mode == .paused ? "Paused" : content.mode == .ambient ? content.spokenLabel : "Listening")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Match strength of an ordinary sound and the acoustic scene, as far as there are any.
                if content.mode != .paused { ambientDetail }
            }
        }
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, minHeight: IslandMetrics.rowHeight, maxHeight: IslandMetrics.centerMaxHeight,
               alignment: .leading)
        .dynamicTypeSize(...IslandMetrics.largestTextSize)
    }

    private func attentionHeadline(_ headline: String) -> some View {
        headlineText(headline)
            .font(.headline)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            // A new warning's words come in; the old ones go out.
            .id(headline)
            .transition(.blurReplace)
    }

    /// Whether the warning's second line exists only for the match word.
    private var addsMatchLine: Bool {
        content.caption == nil && !content.isUncertain && content.additionalCount == 0
            && content.shownMatchStrength() != nil
    }

    /// Below an ordinary sound's name: "Strong match · Traffic nearby". The word alone when both
    /// do not fit on the line or there is no scene; the scene alone when there is no level.
    @ViewBuilder
    private var ambientDetail: some View {
        switch (content.shownMatchStrength()?.displayName, content.sceneTitle) {
        case let (word?, scene?):
            ViewThatFits(in: .horizontal) {
                // Not scaled down: a line that does not fit gives way to the word alone.
                Text("\(word) · \(scene)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                secondary(word)
            }
        case let (word?, nil): secondary(word)
        case let (nil, scene?): secondary(scene)
        case (nil, nil): EmptyView()
        }
    }

    /// The warning's second line: its caption and that it is uncertain, in words; on the right, how
    /// many further episodes wait behind it. One line inside the centre region, so the controls
    /// below keep their place in the island.
    @ViewBuilder
    private var attentionDetail: some View {
        let note: String? = switch (content.caption, content.isUncertain) {
        case let (caption?, true): "\(caption), not certain"
        case let (caption?, false): caption
        // Without a caption the line names the match strength. Never "Strong match, not certain":
        // an uncertain episode says so, and names the level only when that is faint too.
        case (nil, true): content.shownMatchStrength() == .faint ? "Faint match, not certain" : "Not certain"
        case (nil, false): content.shownMatchStrength()?.displayName
        }
        if note != nil || content.additionalCount > 0 {
            HStack(spacing: 6) {
                if let note {
                    Text(note).foregroundStyle(.secondary).minimumScaleFactor(0.9)
                }
                Spacer(minLength: 0)
                if content.additionalCount > 0 {
                    Text("+\(content.additionalCount) more")
                        .fontWeight(.semibold)
                        .foregroundStyle(IslandStyle.tint(for: content))
                        .contentTransition(.numericText())
                        .accessibilityLabel("\(content.additionalCount) more events")
                }
            }
            .font(.footnote.weight(.medium))
            .lineLimit(1)
        }
    }

    /// The quieter second line. Medium weight: light text is hard to read on the island.
    private func secondary(_ text: String, lines: Int = 1) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(lines)
            .minimumScaleFactor(0.9)
    }

    /// "Nearby speech, 40 sec ago": the age counts up without an update from the app.
    @ViewBuilder
    private var recentCaption: some View {
        Group {
            if let date = content.recentSummaryDate {
                Text("Nearby speech, \(Text(date, style: .relative)) ago")
            } else {
                Text("Nearby speech, a moment ago")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private func headlineText(_ headline: String) -> some View {
        if content.headlineIsSpeech {
            // Speech-derived: hidden by the system wherever content is redacted for privacy.
            Text("“\(headline)”").privacySensitive()
        } else {
            Text(headline)
        }
    }
}

/// The bottom region: the controls, and in the summary layout the preview text above them.
///
/// The controls are given by the caller, because a button in a Live Activity runs an App
/// Intent and the intents are the app's and its extension's (`apps/ios/Shared`); this module
/// only reserves their place.
public struct IslandExpandedBottom<Controls: View>: View {
    let content: IslandContent
    let controls: Controls

    public init(_ content: IslandContent, @ViewBuilder controls: () -> Controls) {
        self.content = content
        self.controls = controls()
    }

    public var body: some View {
        // A warning's details ("+1 more", uncertain, the background sound) are on the centre
        // region's second line, not here: a row above the controls pushed them past the island's
        // 160 pt limit. The paddings keep controls and text inside the system's mask
        // (`IslandMetrics.controlBottomPadding`): at 2 pt the bottom edge and the outer corners of
        // Got It and Summary were cut off on the iPhone 17.
        let hasPreview = content.summaryConversation != nil
        VStack(spacing: 4) {
            if let conversation = content.summaryConversation {
                // The preview: whole sentences chosen and measured in the app
                // (`IslandSummaryPreview`), so nothing here is cut off in the middle. Speech-derived: hidden by the system wherever content is
                // redacted for privacy. The full summary is one touch away ("Open").
                Group {
                    if let preview = conversation.detail {
                        Text(preview)
                            .accessibilityIdentifier("island.summary-preview")
                            .privacySensitive()
                            .lineLimit(IslandMetrics.previewLines)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(conversation.phase == .following ? "Live captions and a growing summary are in Hearing Sense."
                            : "Saved. Touch here to read it in Hearing Sense.")
                            .foregroundStyle(.secondary)
                            .lineLimit(IslandMetrics.previewLines)
                    }
                }
                // Body: 17 points at the default text size. No title of its own and nothing
                // scaled down: the preview is already made to fit these lines.
                .font(.body)
                .frame(maxWidth: IslandMetrics.previewWidth, alignment: .leading)
                .dynamicTypeSize(...IslandMetrics.largestTextSize)
            }
            // (Controls below a preview: only in the app's own picture of the island.)
            controls.padding(.horizontal, hasPreview ? 8 : 0)
        }
        .padding(.horizontal, hasPreview ? IslandMetrics.previewSidePadding : IslandMetrics.controlSidePadding)
        .padding(.bottom, hasPreview ? IslandMetrics.previewBottomPadding : IslandMetrics.controlBottomPadding)
    }
}

extension IslandExpandedBottom where Controls == EmptyView {
    /// Without controls (previews of the layout).
    public init(_ content: IslandContent) {
        self.init(content) { EmptyView() }
    }
}

// MARK: - Lock Screen

/// Icon-focused for every mode and priority: the current icon, the app's name and the session
/// timer. No event title and no speech text, whatever the priority.
public struct IslandLockScreenView: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let content: IslandContent
    let sessionStart: Date
    var isStale: Bool

    public init(_ content: IslandContent, sessionStart: Date, isStale: Bool = false) {
        self.content = content
        self.sessionStart = sessionStart
        self.isStale = isStale
    }

    public var body: some View {
        HStack(spacing: 12) {
            // Match strength: the ring only, never a word. The icon is smaller only while the ring
            // is drawn, so that it stays inside it.
            let strength = content.shownMatchStrength(isStale: isStale)
            IslandIcon(content, isStale: isStale)
                .font(.system(size: strength == nil ? 28 : IslandMetrics.lockScreenRingedIconSize))
                .accessibilityValue(strength?.displayName ?? "")
                .frame(width: 44, height: 44)
                .overlay {
                    if let strength { IslandMatchRing(strength, tint: IslandStyle.tint(for: content)) }
                }
            VStack(alignment: .leading, spacing: 1) {
                // Generic words only: a requested summary is named by its state, never by its text.
                Text(isStale ? "Not updating" : content.mode == .paused ? "Paused"
                    : content.conversation.flatMap { $0.isActive ? $0.title : nil } ?? "Listening")
                    .font(.headline)
                    .contentTransition(.interpolate)
                Text("Hearing Sense").font(.subheadline).foregroundStyle(.secondary)
            }
            .fontDesign(.rounded)
            Spacer(minLength: 8)
            if !isStale, content.mode == .attention, let priority = content.priority {
                IslandPriorityMark(priority)
            }
            // On the Always-On display the system replaces a running timer with coarse words
            // ("<1 minute", "12 minutes"): room for those, and the text shrinks before it is cut.
            if !isStale, content.mode != .paused {
                Text(sessionStart, style: .timer)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 88, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // Always-On display: the system dims the activity; keep it calm there.
        .opacity(isLuminanceReduced ? 0.8 : 1)
    }
}
