import ModelDelivery
import SwiftUI

/// Settings > Summary Model: which on-device model writes summaries, and the download of the
/// larger one (Qwen3.5-4B) with its progress. Deleting it frees the storage; summaries are then
/// written by Apple's on-device model.
struct SummaryModelSettingsView: View {
    @State private var model = SummaryModelController.shared
    @State private var asksAboutCellular = false
    @State private var confirmsDelete = false

    var body: some View {
        HSForm {
            Section {
                LabeledContent("Summaries Written By", value: currentWriter)
            } footer: {
                Text("Summaries are written on this iPhone. Nothing is sent anywhere.")
                    .hsFooter()
            }

            if SummaryModelController.deviceCanRunModel {
                Section {
                    LabeledContent("Qwen3.5-4B", value: model.totalBytes.formattedAsFileSize)
                    if model.snapshot.phase != .idle || model.snapshot.completedBytes > 0 {
                        SummaryModelStatusView(model: model)
                    }
                    actions
                } header: {
                    Text("Downloadable Model")
                } footer: {
                    Text("An open model (Apache 2.0) that runs on this iPhone. It is downloaded from Hugging Face, its public host; "
                        + "only the request for the files is sent. Without it, summaries are written by Apple Intelligence when that is available.")
                        .hsFooter()
                }
            } else {
                Section {
                    Text("The downloadable summary model needs more memory than this iPhone has.")
                        .foregroundStyle(HSColor.inkSecondary)
                }
            }

            #if DEBUG
            Section("Developer") {
                NavigationLink("Server API") { ServerSummarySettingsView() }
                    .accessibilityIdentifier("summaryModel.server")
            }
            #endif
        }
        .navigationTitle("Summary Model")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("You are not on Wi-Fi", isPresented: $asksAboutCellular, titleVisibility: .visible) {
            Button("Download Now") { model.start(allowCellular: true) }
            Button("Wait for Wi-Fi") { model.start(allowCellular: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The download is \(model.remainingBytes.formattedAsFileSize) and may count against your data plan.")
        }
        .confirmationDialog("Delete the downloaded model?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Model", role: .destructive) { Task { await model.delete() } }
        } message: {
            Text("This frees \(model.totalBytes.formattedAsFileSize). You can download it again.")
        }
    }

    private var currentWriter: String {
        if model.isInstalled { return "Qwen3.5-4B" }
        return model.appleModelIsAvailable ? "Apple Intelligence" : "Not Available"
    }

    @ViewBuilder private var actions: some View {
        if model.isInstalled {
            Button("Delete Model", role: .destructive) { confirmsDelete = true }
                .accessibilityIdentifier("summaryModel.delete")
        } else if model.isActive || model.isRequested {
            Button("Pause Download") { model.pause() }
                .accessibilityIdentifier("summaryModel.pause")
        } else {
            Button(model.snapshot.completedBytes > 0 ? "Continue Download" : "Download") {
                Task {
                    if await model.connectionForDownload() == .metered { asksAboutCellular = true } else { model.start(allowCellular: false) }
                }
            }
            .accessibilityIdentifier("summaryModel.download")
            if model.snapshot.completedBytes > 0 {
                Button("Delete Partial Download", role: .destructive) { Task { await model.delete() } }
            }
        }
    }
}
