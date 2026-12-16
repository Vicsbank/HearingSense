import AVFoundation
import ConversationUnderstanding
import SpeakerDiarization
import SummaryPostprocessing
import SwiftUI

/// "Who said what": statements of a saved summary under the speakers who said the lines they rest
/// on. Speakers are numbers of the voices heard, never names.
struct SpeakerStatementsSection: View {
    let statements: [AttributedStatement]
    /// The summary's key points: those without a clear voice are listed under "Someone".
    var keyPoints: [String] = []

    var body: some View {
        let unclear = SpeakerStatementText.unclear(keyPoints: keyPoints, statements: statements)
        let groups = SpeakerStatementText.groups(statements)
            + (unclear.isEmpty ? [] : [(label: SpeakerStatementText.unclearLabel, statements: unclear)])
        if !groups.isEmpty {
            Section {
                ForEach(groups, id: \.label) { group in
                    VStack(alignment: .leading, spacing: HSSpacing.xxs) {
                        Text(group.label).font(.subheadline.weight(.semibold))
                        ForEach(group.statements, id: \.self) { Text($0).textSelection(.enabled) }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Who said what")
            } footer: {
                Text("Voices are told apart on this iPhone from the recording of this conversation and numbered in the order they were heard. A speaker is named only where the voice was clear, and \"Someone\" stands where it was not; a named speaker can still be wrong when people talk at the same time.")
                    .hsFooter()
            }
            .accessibilityIdentifier("summary.speakers")
        }
    }
}

/// The recording a saved summary was written from: its length, and play / stop.
struct SummaryAudioSection: View {
    let manifest: SummaryAudioManifest
    let files: [URL]
    @State private var player: AVQueuePlayer?
    @State private var observer: NSObjectProtocol?

    var body: some View {
        Section {
            LabeledContent("Length", value: Duration.seconds(manifest.duration.rounded()).formatted(.time(pattern: .minuteSecond)))
            if manifest.speakerCount > 0 { LabeledContent("Voices heard", value: "\(manifest.speakerCount)") }
            Button {
                player == nil ? play() : stop()
            } label: {
                Label(player == nil ? "Play Recording" : "Stop", systemImage: player == nil ? "play.fill" : "stop.fill")
            }
            .accessibilityIdentifier("summary.audio.play")
        } header: {
            Text("Recording")
        } footer: {
            Text("The audio this summary was written from, saved on this iPhone only and deleted with the summary. Audio that was not summarized is never saved.")
                .hsFooter()
        }
        .onDisappear { stop() }
    }

    private func play() {
        let items = files.map { AVPlayerItem(url: $0) }
        guard let last = items.last else { return }
        let queue = AVQueuePlayer(items: items)
        observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: last, queue: .main) { _ in
            Task { @MainActor in stop() }
        }
        player = queue
        queue.play()
    }

    private func stop() {
        player?.pause()
        player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}
