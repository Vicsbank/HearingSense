import SwiftUI
import ConversationUnderstanding

/// A request has a page before it has a saved record. No empty History rows are inserted.
struct SummaryRequestView: View {
    @Environment(ListeningController.self) private var controller
    let requestID: UUID
    @State private var savedID: UUID?

    var body: some View {
        let conversation = controller.conversation
        Group {
            if let id = savedID ?? conversation.requestRecords[requestID] {
                ConversationRecordView(id: id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: HSSpacing.xl) {
                        if conversation.isSummaryWorking, conversation.summaryRequestID == requestID {
                            SummaryProgress(stage: conversation.summaryStage, startedAt: conversation.summaryStartedAt)
                        } else {
                            Label(conversation.requestNotices[requestID] ?? "This summary is no longer available.",
                                  systemImage: "info.circle")
                                .font(.body)
                                .accessibilityIdentifier("summary.notice")
                        }
                        if let error = conversation.storageError {
                            Label(error, systemImage: "externaldrive.badge.exclamationmark")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                        }
                        if let recap = conversation.recap {
                            VStack(alignment: .leading, spacing: HSSpacing.s) {
                                Text(conversation.isSummaryWorking ? "Last completed summary" : "Summary")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                                SummaryArticle(title: recap.title, summary: recap.summary,
                                               keyPoints: recap.keyPoints, caveats: recap.caveats)
                            }
                        }
                        VStack(alignment: .leading, spacing: HSSpacing.s) {
                            ConversationButtons(conversation: conversation) { }
                            NavigationLink {
                                ConversationLiveView()
                            } label: {
                                Label("Live Captions", systemImage: "captions.bubble")
                                    .frame(maxWidth: .infinity, minHeight: HSLayout.minimumHitTarget)
                            }
                        }
                    }
                    .padding(.horizontal, HSLayout.margin)
                    .padding(.top, HSSpacing.m)
                    .padding(.bottom, HSSpacing.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle("Summary")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: conversation.requestRecords[requestID], initial: true) { _, id in
            if let id { savedID = id }
        }
    }
}

/// "Writing the summary…" with the time it has taken so far. Writing takes seconds to tens of
/// seconds on the iPhone, so the page says what is happening and for how long.
struct SummaryProgress: View {
    let stage: String
    let startedAt: Date?

    var body: some View {
        HStack(alignment: .center, spacing: HSSpacing.m) {
            ProgressView()
                .controlSize(.large)
            VStack(alignment: .leading, spacing: HSSpacing.xxs) {
                Text(stage)
                    .font(.headline)
                    .accessibilityIdentifier("summary.progress")
                if let startedAt {
                    HStack(spacing: HSSpacing.xxs) {
                        Text("Elapsed")
                        Text(startedAt, style: .timer).monospacedDigit()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(HSSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: HSRadius.card, style: .continuous))
    }
}

/// A summary as text to read: when, the title, the summary itself, then its key points and the
/// notes the postprocessing attached. The same view for a pending request and a saved record.
struct SummaryArticle: View {
    let title: String
    let summary: String
    let keyPoints: [String]
    let caveats: [String]
    /// The day and the span of speech the summary covers.
    var when: String? = nil
    var savedAt: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: HSSpacing.l) {
            VStack(alignment: .leading, spacing: HSSpacing.xs) {
                if let when {
                    Text(when)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.hsDisplay(.title))
                    .accessibilityAddTraits(.isHeader)
                Text(summary)
                    .font(.title3)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("summary.body")
                    #if DEBUG
                    // Fixed-fixture UI acceptance measures save-to-visible latency without
                    // exporting text or adding a diagnostic control to the screen.
                    .accessibilityValue(Window9StabilitySelfTest.arguments.contains("--hs-w9-ui-fixture")
                        ? savedAt.map { String($0.timeIntervalSince1970) } ?? "" : "")
                    #endif
            }
            if !keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: HSSpacing.xs) {
                    Text("Key points")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(keyPoints, id: \.self) { point in
                        Text(point)
                            .font(.body)
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, HSSpacing.m)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tint).frame(width: 3)
                }
            }
            if !caveats.isEmpty {
                VStack(alignment: .leading, spacing: HSSpacing.xs) {
                    ForEach(caveats, id: \.self) { caveat in
                        Label(caveat, systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
