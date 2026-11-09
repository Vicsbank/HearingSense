import XCTest

/// Layout of the expanded Dynamic Island while acoustic warnings wait for acknowledgement
/// (`IslandPolicy.alertsStayUntilAcknowledged`): Got It and Summary have to sit inside the island,
/// with one and with two waiting warnings ("+1 more" adds a row above them). Synthetic demo scenes,
/// microphone off. A screenshot of the expanded island and the controls' frames are attached to
/// the result bundle (`xcrun xcresulttool export attachments`). Run at the Simulator's current text
/// size (`xcrun simctl ui booted content_size`): the island must fit at the sizes the app follows.
///
/// Runs on the Simulator and on an iPhone (`-destination id=<UDID>`; the test runner needs a
/// development profile, so Xcode has to hold an Apple ID).
final class IslandWarningLayoutTests: XCTestCase {
    /// Where the expanded island ends on screen: the system's 160 pt height limit for the expanded
    /// presentation below the island's 11 pt top inset (iPhone 17, iOS 27).
    private let expandedBottom: CGFloat = 171

    /// What the expanded island showed.
    private struct Capture {
        var gotItAppeared = false
        var continueExists = false
        var moreExists = false
        var gotIt: CGRect?, summary: CGRect?, timer: CGRect?, headline: CGRect?
        var picture: Data?
    }

    /// Launches the demo, sends the app off screen so the activity reaches the island, expands the
    /// island and reads it.
    @MainActor private func expandedIsland(demo: String) -> Capture {
        let app = XCUIApplication()
        app.launchArguments = ["--hs-island-demo", demo, "--hs-assume-unlocked", "--hs-demo-key-at", "2"]
        app.terminate()
        app.launch()
        // The activity is requested while the app is on screen: a cold start on the iPhone takes a
        // moment, and a request from the background is refused.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app comes to the foreground")
        _ = app.staticTexts.firstMatch.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 13) // The scene's warnings arrive and end.

        // A short hold, as a finger's: the island expands about half a second in and stays
        // expanded after a release that follows at once. (After a hold of a second or more an
        // iPhone collapses it on release, like a preview; the Simulator keeps it either way, and
        // now and then needs the longer hold to expand at all.)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let island = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04))
        var capture = Capture()
        let gotIt = springboard.buttons["Got It"], summary = springboard.buttons["Summary"]
        island.press(forDuration: 0.7)
        capture.gotItAppeared = gotIt.waitForExistence(timeout: 4)
        if !capture.gotItAppeared {
            island.press(forDuration: 1.2)
            capture.gotItAppeared = gotIt.waitForExistence(timeout: 4)
        }
        if capture.gotItAppeared {
            Thread.sleep(forTimeInterval: 0.5) // The settled expansion, not its mask animation.
            // The picture first, then the frames, before the expansion goes away by itself.
            capture.picture = springboard.screenshot().pngRepresentation
            func frame(_ element: XCUIElement) -> CGRect? { element.exists ? element.frame : nil }
            capture.gotIt = frame(gotIt)
            capture.summary = frame(summary)
            capture.timer = frame(springboard.staticTexts["island.session-timer"])
            capture.headline = frame(springboard.staticTexts[demo == "alarms" ? "Breaking glass" : "Door or knock"])
            capture.moreExists = springboard.staticTexts["1 more events"].exists // "+1 more", by its accessibility label.
            capture.continueExists = springboard.buttons["Continue"].exists
        }
        return capture
    }

    @MainActor private func checkControls(_ capture: Capture, name: String) {
        if let picture = capture.picture {
            let image = XCTAttachment(data: picture, uniformTypeIdentifier: "public.png")
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        let frames = XCTAttachment(string: "Got It \(String(describing: capture.gotIt)); Summary \(String(describing: capture.summary)); "
            + "timer \(String(describing: capture.timer)); headline \(String(describing: capture.headline))")
        frames.name = name + " frames"
        frames.lifetime = .keepAlways
        add(frames)

        XCTAssertTrue(capture.gotItAppeared, "Got It is offered for a waiting warning")
        XCTAssertFalse(capture.continueExists, "Got It takes Continue's place")
        for (label, frame) in [("Got It", capture.gotIt), ("Summary", capture.summary)] {
            guard let frame else { XCTFail("\(label) is on the expanded island"); continue }
            XCTAssertGreaterThanOrEqual(frame.height, 43.5, "\(label) keeps its full height")
            // A control whose bottom edge reaches the island's edge is cut off by its rounded corners.
            XCTAssertLessThanOrEqual(frame.maxY, expandedBottom - 4, "\(label) lies inside the island")
        }
        guard let timerFrame = capture.timer else { XCTFail("the session timer is on the expanded island"); return }
        XCTAssertTrue(timerFrame.width.isFinite && timerFrame.width > 0, "the session timer is laid out")
        XCTAssertLessThanOrEqual(timerFrame.height, 24, "the session timer stays on one line")
        // The title follows the 44 pt icon (margin 12, padding 4, icon 44, ends at 75): a wide trailing
        // region widens the leading one too and leaves a gap here.
        guard let headlineFrame = capture.headline else { XCTFail("the warning's title is on the expanded island"); return }
        XCTAssertLessThanOrEqual(headlineFrame.minX, 96, "the title sits close to the icon")
    }

    @MainActor func testOneWaitingWarningControlsFit() {
        let capture = expandedIsland(demo: "knock")
        checkControls(capture, name: "Expanded island one warning")
    }

    @MainActor func testTwoWaitingWarningsControlsFit() {
        let capture = expandedIsland(demo: "alarms")
        XCTAssertTrue(capture.moreExists, "the older warning is counted")
        checkControls(capture, name: "Expanded island two warnings")
    }
}
