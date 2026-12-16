import SwiftUI

/// Public pages of the app (App Store Guideline 5.1.1: the privacy policy is reachable from inside
/// the app as well as from the store listing). Served by GitHub Pages from `site/` in the
/// repository; see `docs/appstore/README.md`. Change both here and in App Store Connect together.
enum AppLinks {
    static let privacyPolicy = URL(string: "https://vicsbank.github.io/HearingSense/privacy/")!
    static let support = URL(string: "https://vicsbank.github.io/HearingSense/support/")!
}

/// Licences of the open-source code linked into the app (MIT and Apache-2.0 ask for their text to
/// travel with the binary). The text is `Resources/Acknowledgements.txt`, written by
/// `tools/generate_acknowledgements.py`.
struct AcknowledgementsView: View {
    @State private var paragraphs: [String] = []

    var body: some View {
        // About 100 KB of text: one lazily built Text per paragraph keeps scrolling smooth.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(paragraphs.indices, id: \.self) { index in
                    let paragraph = paragraphs[index]
                    if paragraph.hasPrefix("## ") {
                        Text(paragraph.dropFirst(3))
                            .font(.headline)
                            .padding(.top, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        // Licence files wrap at a fixed width; let the screen wrap them instead.
                        Text(paragraph.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                            .joined(separator: " "))
                            .font(.footnote)
                            .foregroundStyle(HSColor.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding()
        }
        .hsScreen()
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard paragraphs.isEmpty else { return }
            paragraphs = Self.load()
        }
    }

    private static func load() -> [String] {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else {
            return ["The acknowledgements could not be loaded."]
        }
        return contents.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.isEmpty }
    }
}
