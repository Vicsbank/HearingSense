import SwiftUI
import UIKit
import XCTest

/// Layout of the expanded Dynamic Island in every state that has controls: nothing may be cut off.
///
/// The system draws the expanded content through a mask that lies inside the island's edge
/// (13 pt on every side, corners of about 35 pt; iPhone 17, iOS 27) and that does not follow the
/// content margins. A control can therefore lie inside the island by its frame and still lose its
/// bottom edge and its outer corners. So the checks here are made on the pixels of a screenshot:
/// the island's edges are found in the picture, every control and text has to lie inside the mask,
/// and each capsule's outline has to show the capsule's own colour all the way round.
///
/// Synthetic demo scenes and sample conversation states, microphone off. A screenshot of each
/// state and the frames are attached to the result bundle (`xcrun xcresulttool export attachments`).
/// Run at the Simulator's current text size (`xcrun simctl ui booted content_size`): the island
/// must fit at the sizes the app follows.
///
/// Runs on the Simulator and on an iPhone (`-destination id=<UDID>`; the test runner needs a
/// development profile, so Xcode has to hold an Apple ID).
final class IslandWarningLayoutTests: XCTestCase {
    /// How far inside the island's edge the system's content mask lies, and its corner radius.
    private static let maskInset: CGFloat = 13
    private static let maskCornerRadius: CGFloat = 35
    /// The system's height limit for the expanded presentation.
    private static let heightLimit: CGFloat = 160

    /// A screenshot's pixels, addressed in screen points.
    private struct Bitmap {
        let width: Int, height: Int
        let scale: CGFloat
        private let bytes: [UInt8]

        init?(png: Data, screenWidth: CGFloat) {
            guard let image = UIImage(data: png)?.cgImage, screenWidth > 0 else { return nil }
            width = image.width
            height = image.height
            scale = CGFloat(image.width) / screenWidth
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                              bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard drawn else { return nil }
            bytes = buffer
        }

        func color(x: CGFloat, y: CGFloat) -> (r: Int, g: Int, b: Int)? {
            let column = Int((x * scale).rounded(.down)), row = Int((y * scale).rounded(.down))
            guard column >= 0, column < width, row >= 0, row < height else { return nil }
            let index = (row * width + column) * 4
            return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
        }

        /// The island's own black.
        func isBlack(x: CGFloat, y: CGFloat) -> Bool {
            guard let color = color(x: x, y: y) else { return false }
            return max(color.r, color.g, color.b) <= 8
        }
    }

    /// What the expanded island showed.
    private struct Capture {
        var expanded = false
        var buttons: [String: CGRect] = [:]
        var texts: [String: CGRect] = [:]
        var present: Set<String> = []
        var screenWidth: CGFloat = 0
        var picture: Data?
    }

    /// Launches the demo, sends the app off screen so the activity reaches the island, expands the
    /// island and reads it. `buttons` are found by their titles, `texts` by label or identifier;
    /// `absent` are only looked for.
    @MainActor private func expandedIsland(arguments: [String], settle: TimeInterval, buttons: [String], texts: [String],
                                           absent: [String] = []) -> Capture
    {
        let app = XCUIApplication()
        app.launchArguments = arguments + ["--hs-assume-unlocked", "--hs-demo-key-at", "2"]
        app.terminate()
        app.launch()
        // The activity is requested while the app is on screen: a cold start on the iPhone takes a
        // moment, and a request from the background is refused.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app comes to the foreground")
        _ = app.staticTexts.firstMatch.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: settle) // The scene's warnings arrive and end.

        // A short hold, as a finger's: the island expands about half a second in and stays
        // expanded after a release that follows at once. (After a hold of a second or more an
        // iPhone collapses it on release, like a preview; the Simulator keeps it either way, and
        // now and then needs the longer hold to expand at all.)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let island = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04))
        var capture = Capture()
        guard let first = buttons.first else { return capture }
        island.press(forDuration: 0.7)
        capture.expanded = springboard.buttons[first].waitForExistence(timeout: 4)
        if !capture.expanded {
            island.press(forDuration: 1.2)
            capture.expanded = springboard.buttons[first].waitForExistence(timeout: 4)
        }
        if !capture.expanded { capture.picture = springboard.screenshot().pngRepresentation } // What was there instead.
        if capture.expanded {
            Thread.sleep(forTimeInterval: 0.5) // The settled expansion, not its mask animation.
            // The picture first, then the frames, before the expansion goes away by itself.
            capture.picture = springboard.screenshot().pngRepresentation
            capture.screenWidth = springboard.frame.width
            for title in buttons where springboard.buttons[title].exists { capture.buttons[title] = springboard.buttons[title].frame }
            for name in texts where springboard.staticTexts[name].exists { capture.texts[name] = springboard.staticTexts[name].frame }
            for name in absent where springboard.buttons[name].exists || springboard.staticTexts[name].exists { capture.present.insert(name) }
        }
        return capture
    }

    /// The island's edges in the picture. Left and right on a row below the top corners; top and
    /// bottom on the screen's centre column, which is the sensor housing at the top and the gap
    /// between the two controls (or below the text) further down, and so the island's own black
    /// from `lowest` to its edge.
    private func islandEdges(in bitmap: Bitmap, screenWidth: CGFloat, lowest: CGFloat)
        -> (left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat)?
    {
        let step = 1 / bitmap.scale, row: CGFloat = 70
        var left: CGFloat?, right: CGFloat?
        var x: CGFloat = 0
        while x < screenWidth / 2 {
            if bitmap.isBlack(x: x, y: row), bitmap.isBlack(x: x + 3, y: row), bitmap.isBlack(x: x + 6, y: row) { left = x; break }
            x += step
        }
        x = screenWidth - step
        while x > screenWidth / 2 {
            if bitmap.isBlack(x: x, y: row), bitmap.isBlack(x: x - 3, y: row), bitmap.isBlack(x: x - 6, y: row) { right = x + step; break }
            x -= step
        }
        var y = lowest + step
        while y < lowest + 80, bitmap.isBlack(x: screenWidth / 2, y: y) { y += step }
        var top: CGFloat = 40
        while top > 0, bitmap.isBlack(x: screenWidth / 2, y: top - step) { top -= step }
        guard let left, let right else { return nil }
        return (left, right, top, y)
    }

    /// Whether the capsule in `frame` shows its own colour along its whole outline: points 1.5 pt
    /// inside the top and bottom edges and the four corner arcs, compared with a point of the fill
    /// beside the label. A capsule cut by the island's mask shows the island's black there.
    private func cutPoints(ofCapsule frame: CGRect, in bitmap: Bitmap) -> [String] {
        let radius = frame.height / 2, inside = radius - 1.5
        guard let fill = bitmap.color(x: frame.minX + 4, y: frame.midY), max(fill.r, fill.g, fill.b) >= 24 else {
            return ["fill at the leading end is black"]
        }
        var points: [(String, CGFloat, CGFloat)] = []
        for x in [frame.minX + radius, frame.midX, frame.maxX - radius] {
            points.append(("top edge", x, frame.minY + 1.5))
            points.append(("bottom edge", x, frame.maxY - 1.5))
        }
        for degrees in [30.0, 45.0, 60.0] {
            let dx = inside * cos(degrees * .pi / 180), dy = inside * sin(degrees * .pi / 180)
            points.append(("top-left corner", frame.minX + radius - dx, frame.midY - dy))
            points.append(("bottom-left corner", frame.minX + radius - dx, frame.midY + dy))
            points.append(("top-right corner", frame.maxX - radius + dx, frame.midY - dy))
            points.append(("bottom-right corner", frame.maxX - radius + dx, frame.midY + dy))
        }
        var cut: [String] = []
        for (name, x, y) in points {
            guard let color = bitmap.color(x: x, y: y) else { cut.append(name + " (off screen)"); continue }
            if abs(color.r - fill.r) > 12 || abs(color.g - fill.g) > 12 || abs(color.b - fill.b) > 12 {
                cut.append("\(name) at (\(Int(x)), \(Int(y))) is rgb(\(color.r),\(color.g),\(color.b)), fill rgb(\(fill.r),\(fill.g),\(fill.b))")
            }
        }
        return cut
    }

    @MainActor private func check(_ capture: Capture, name: String, buttons: [String], texts: [String]) {
        if let picture = capture.picture {
            let image = XCTAttachment(data: picture, uniformTypeIdentifier: "public.png")
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        XCTAssertTrue(capture.expanded, "\(name): the island expands and shows \(buttons.first ?? "its controls")")
        guard capture.expanded, let picture = capture.picture,
              let bitmap = Bitmap(png: picture, screenWidth: capture.screenWidth) else { return }
        let all = Array(capture.buttons.values) + Array(capture.texts.values)
        let lowest = all.map(\.maxY).max() ?? 0
        let edges = islandEdges(in: bitmap, screenWidth: capture.screenWidth, lowest: lowest)

        var report = "island edges \(String(describing: edges)); lowest content \(lowest)"
        for (title, frame) in capture.buttons.sorted(by: { $0.key < $1.key }) { report += "; \(title) \(frame)" }
        for (title, frame) in capture.texts.sorted(by: { $0.key < $1.key }) { report += "; \(title) \(frame)" }
        let frames = XCTAttachment(string: report)
        frames.name = name + " frames"
        frames.lifetime = .keepAlways
        add(frames)

        guard let edges else { XCTFail("\(name): the island's edges are found in the screenshot"); return }
        let inset = Self.maskInset - 0.5 // Half a point for rounding to pixels.
        XCTAssertLessThanOrEqual(edges.bottom - edges.top, Self.heightLimit + 0.5, "\(name): the island keeps to its height limit")
        func assertInsideMask(_ title: String, _ frame: CGRect) {
            XCTAssertGreaterThanOrEqual(frame.minY, edges.top + inset, "\(name): \(title) lies inside the mask at the top")
            XCTAssertGreaterThanOrEqual(frame.minX, edges.left + inset, "\(name): \(title) lies inside the mask on the left")
            XCTAssertLessThanOrEqual(frame.maxX, edges.right - inset, "\(name): \(title) lies inside the mask on the right")
            XCTAssertLessThanOrEqual(frame.maxY, edges.bottom - inset, "\(name): \(title) lies inside the mask at the bottom")
        }
        for title in buttons {
            guard let frame = capture.buttons[title] else { XCTFail("\(name): \(title) is on the expanded island"); continue }
            XCTAssertGreaterThanOrEqual(frame.height, 43.5, "\(name): \(title) keeps its full height")
            assertInsideMask(title, frame)
            let cut = cutPoints(ofCapsule: frame, in: bitmap)
            XCTAssertTrue(cut.isEmpty, "\(name): \(title) is cut off: \(cut.joined(separator: "; "))")
        }
        // Text has no outline to look for in the picture: its box, less a point for the letters'
        // side bearing and descent, has to clear the mask's rounded corners as well.
        let mask = CGRect(x: edges.left, y: edges.top, width: edges.right - edges.left, height: edges.bottom - edges.top)
            .insetBy(dx: inset, dy: inset)
        let corners = Path(roundedRect: mask, cornerRadius: Self.maskCornerRadius)
        for title in texts {
            guard let frame = capture.texts[title] else { XCTFail("\(name): “\(title)” is on the expanded island"); continue }
            assertInsideMask(title, frame)
            let ink = frame.insetBy(dx: 1, dy: 1)
            for (corner, point) in [("top-left", CGPoint(x: ink.minX, y: ink.minY)), ("top-right", CGPoint(x: ink.maxX, y: ink.minY)),
                                    ("bottom-left", CGPoint(x: ink.minX, y: ink.maxY)), ("bottom-right", CGPoint(x: ink.maxX, y: ink.maxY))] {
                XCTAssertTrue(corners.contains(point), "\(name): the \(corner) corner of “\(title)” clears the mask's rounded corner")
            }
        }
    }

    // MARK: - States

    @MainActor private func checkWarning(demo: String, title: String, name: String, counted: Bool) {
        let buttons = ["Got It", "Summary"], texts = [title, "island.session-timer"]
        let capture = expandedIsland(arguments: ["--hs-island-demo", demo], settle: 13, buttons: buttons,
                                     texts: texts + ["1 more events"], absent: ["Continue"])
        check(capture, name: name, buttons: buttons, texts: texts)
        guard capture.expanded else { return }
        XCTAssertFalse(capture.present.contains("Continue"), "Got It takes Continue's place")
        // "+1 more", by its accessibility label.
        XCTAssertEqual(capture.texts["1 more events"] != nil, counted, "the older warning is counted")
        if let timer = capture.texts["island.session-timer"] {
            XCTAssertLessThanOrEqual(timer.height, 24, "the session timer stays on one line")
        }
        // The title follows the 44 pt icon (margin 12, padding 4, icon 44, ends at 75): a wide trailing
        // region widens the leading one too and leaves a gap here.
        if let headline = capture.texts[title] {
            XCTAssertLessThanOrEqual(headline.minX, 96, "the title sits close to the icon")
        }
    }

    @MainActor func testOneWaitingWarningControlsFit() {
        checkWarning(demo: "knock", title: "Door or knock", name: "Expanded island one warning", counted: false)
    }

    @MainActor func testTwoWaitingWarningsControlsFit() {
        checkWarning(demo: "alarms", title: "Breaking glass", name: "Expanded island two warnings", counted: true)
    }

    @MainActor private func checkConversation(_ sample: String?, name: String, buttons: [String], texts: [String]) {
        let capture = expandedIsland(arguments: ["--hs-island-demo", "idle"] + (sample.map { ["--hs-island-conversation", $0] } ?? []),
                                     settle: 4, buttons: buttons, texts: texts)
        check(capture, name: name, buttons: buttons, texts: texts)
    }

    @MainActor func testListeningControlsFit() {
        checkConversation(nil, name: "Expanded island listening", buttons: ["Summary", "Continue"], texts: ["Listening"])
    }

    @MainActor func testSummarizingControlsFit() {
        // The second line with the elapsed time, by its accessibility label (the title's text is
        // the left button's too while a summary is written).
        checkConversation("summarizing", name: "Expanded island summarizing", buttons: ["Summarizing…", "Continue"],
                          texts: ["The last two minutes"])
    }

    @MainActor func testNoticeControlsFit() {
        checkConversation("notice", name: "Expanded island notice", buttons: ["Summary", "Continue"], texts: ["Nothing to Summarize"])
    }

    @MainActor func testSummaryReadyControlsAndPreviewFit() {
        checkConversation("ready-long", name: "Expanded island summary ready", buttons: ["Summary", "Continue"],
                          texts: ["island.summary-preview"])
    }

    @MainActor func testFollowingControlsAndPreviewFit() {
        checkConversation("following", name: "Expanded island following", buttons: ["Summary", "Stop"],
                          texts: ["island.summary-preview"])
    }
}
