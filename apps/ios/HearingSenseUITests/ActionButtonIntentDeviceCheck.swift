import XCTest

/// Step C7 of the Window 10 device plan without a hand on the iPhone: listening runs with the real
/// microphone, the Mac plays an alarm while the app is in the background (its warning then waits
/// on the island), and the Action Button's own intent, "Toggle Hearing Sense", is run as an App
/// Shortcut from Spotlight (or, failing that, from the Shortcuts app). The hardware button cannot be
/// pressed from the Mac; this runs the same App Intent, so the evidence (the app's diagnostics
/// export afterwards) is for the intent, not the button. Not a regression test: it drives system
/// screens and needs the Mac to play the clip when the runner's log says "Pressing Home button"
/// and, on the fallback, to open Shortcuts at "MAC: open Shortcuts" (`results/window10_alerts/README.md`).
final class ActionButtonIntentDeviceCheck: XCTestCase {
    @MainActor private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func intentTile(in apps: [XCUIApplication]) -> XCUIElement? {
        // Not the search field, whose text is the intent's name as well.
        let predicate = NSPredicate(format: "label CONTAINS 'Toggle Hearing Sense' AND elementType != %d AND elementType != %d",
                                    XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.searchField.rawValue)
        for app in apps {
            for query in [app.buttons, app.cells, app.descendants(matching: .any)] {
                let tile = query.matching(predicate).firstMatch
                if tile.waitForExistence(timeout: 2) { return tile }
            }
        }
        return nil
    }

    @MainActor func testToggleIntentStopsListeningWhileWarningWaits() {
        let app = XCUIApplication()
        app.launchArguments = ["--hs-transcription-off", "--hs-autostart", "--hs-export-diagnostics",
                               "--hs-autostop-after", "900"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app comes to the foreground")
        Thread.sleep(forTimeInterval: 3) // Listening starts and the activity is requested.
        XCUIDevice.shared.press(.home)
        // The Mac plays the alarm now; it is confirmed within seconds and its warning waits.
        Thread.sleep(forTimeInterval: 50)

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let spotlight = XCUIApplication(bundleIdentifier: "com.apple.Spotlight")
        var ran = false

        // Spotlight: swipe down on the Home Screen, type the intent's name, run the App Shortcut.
        springboard.swipeDown()
        Thread.sleep(forTimeInterval: 1.5)
        let fields = [spotlight.textFields["SpotlightSearchField"], spotlight.textFields.firstMatch,
                      spotlight.searchFields.firstMatch, springboard.searchFields.firstMatch]
        if let field = fields.first(where: { $0.waitForExistence(timeout: 3) }) {
            if field.value(forKey: "hasKeyboardFocus") as? Bool != true { field.tap() }
            field.typeText("Toggle Hearing Sense")
            Thread.sleep(forTimeInterval: 3)
            picture("Spotlight results")
            if let tile = intentTile(in: [spotlight, springboard]) {
                tile.tap()
                ran = true
                Thread.sleep(forTimeInterval: 8) // The intent runs in the app's process; the export notes it.
                picture("After running the intent from Spotlight")
            }
        }
        if !ran {
            picture("Spotlight without the intent")
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 1)
            // Shortcuts: XCTest cannot launch it ("does not have a process ID"); the Mac opens it
            // with `devicectl device process launch com.apple.shortcuts` when this line shows.
            let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
            XCTContext.runActivity(named: "MAC: open Shortcuts") { _ in }
            XCTAssertTrue(shortcuts.wait(for: .runningForeground, timeout: 40), "Shortcuts opens")
            Thread.sleep(forTimeInterval: 2)
            // Leftovers of earlier attempts: an alert, an open search.
            let ok = shortcuts.buttons["OK"].firstMatch
            if ok.exists { ok.tap(); Thread.sleep(forTimeInterval: 1) }
            let close = shortcuts.buttons["Close"].firstMatch
            if close.exists { close.tap(); Thread.sleep(forTimeInterval: 1) }
            let back = shortcuts.navigationBars.buttons.firstMatch
            if shortcuts.staticTexts["All Shortcuts"].exists, back.exists { back.tap(); Thread.sleep(forTimeInterval: 1) }
            picture("Shortcuts root")
            let appEntry = shortcuts.descendants(matching: .any)
                .matching(NSPredicate(format: "label == 'Hearing Sense'")).firstMatch
            var swipes = 0
            while !appEntry.exists, swipes < 6 { shortcuts.swipeUp(); swipes += 1; Thread.sleep(forTimeInterval: 0.5) }
            XCTAssertTrue(appEntry.exists, "Hearing Sense is listed under App Shortcuts")
            if appEntry.exists {
                appEntry.tap()
                Thread.sleep(forTimeInterval: 2)
                picture("Hearing Sense App Shortcuts")
                if let tile = intentTile(in: [shortcuts]) {
                    tile.tap()
                    ran = true
                    Thread.sleep(forTimeInterval: 8)
                    picture("After running the intent from Shortcuts")
                }
            }
        }
        XCTAssertTrue(ran, "Toggle Hearing Sense was run")
    }
}
