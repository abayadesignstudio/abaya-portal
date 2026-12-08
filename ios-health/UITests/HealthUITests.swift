import XCTest

/// Walks the app on demo data (jabaya.me/health/?demo=1) in the iPhone simulator: every tab, scrolling,
/// day navigation, the log sheet with the keyboard up, settings. A screenshot is kept at each step.
/// Elements that cannot be found are collected and reported at the end, so one miss doesn't hide the rest.
final class HealthUITests: XCTestCase {
    private var app: XCUIApplication!
    private var web: XCUIElement { app.webViews.firstMatch }
    private var missing: [String] = []
    private var step = 0

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-healthURL", "https://jabaya.me/health/?demo=1"]
        app.launch()
    }

    private func shot(_ name: String) {
        step += 1
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d %@", step, name)
        a.lifetime = .keepAlways
        add(a)
    }

    /// Tap the first element that exists among the candidates; record a miss otherwise.
    @discardableResult
    private func tap(_ what: String, _ candidates: [XCUIElement], wait: TimeInterval = 6) -> Bool {
        for (i, el) in candidates.enumerated() where el.waitForExistence(timeout: i == 0 ? wait : 1) {
            if el.isHittable { el.tap() } else { el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            usleep(700_000)
            return true
        }
        missing.append(what)
        return false
    }

    private func tab(_ label: String) -> [XCUIElement] {
        [web.links[label], web.buttons[label], web.staticTexts[label]]
    }

    func testWidgetPreview() {
        app.terminate()
        app.launchArguments = ["-widgetPreview", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Widget preview"].waitForExistence(timeout: 20))
        sleep(1); shot("Widget preview - large and medium")
        app.swipeUp(); sleep(1); shot("Widget preview - empty state")
    }

    func testWalkThrough() {
        XCTAssertTrue(web.waitForExistence(timeout: 40), "web view never appeared")
        XCTAssertTrue(web.staticTexts["TODAY"].waitForExistence(timeout: 40), "home screen never loaded")
        sleep(2)
        shot("Home")
        web.swipeUp(); sleep(1); shot("Home scrolled - rings pinned")
        web.swipeUp(); web.swipeUp(); sleep(1); shot("Home bottom")
        web.swipeDown(); web.swipeDown(); web.swipeDown(); sleep(1)

        tap("Previous day", [web.buttons["Previous day"]]); shot("Yesterday")
        tap("Next day", [web.buttons["Next day"]]); shot("Back to today")

        tap("Sync button", [web.buttons["Sync with Garmin now"]]); sleep(1); shot("After sync tap")

        for name in ["Health", "Coach", "More"] {
            tap("\(name) tab", tab(name)); sleep(1); shot(name)
            web.swipeUp(); sleep(1); shot("\(name) scrolled")
            web.swipeDown(); web.swipeDown()
        }
        for (label, title) in [("Trends", "Trends"), ("Weekly report", "Weekly report"), ("Labs", "Labs"), ("Challenge", "Challenge"), ("Whoop history", "Whoop history")] {
            tap("More tab", tab("More"))
            if tap("More › \(label)", [web.links.containing(NSPredicate(format: "label CONTAINS %@", label)).firstMatch, web.staticTexts[label]]) {
                sleep(1); shot(title); web.swipeUp(); sleep(1); shot("\(title) scrolled")
            }
        }

        tap("Coach tab", tab("Coach"))
        if tap("Coach text field", [web.textFields["Ask your coach"], web.textFields.firstMatch]) {
            app.typeText("How did I sleep?"); shot("Coach with keyboard (no toolbar above keys)")
            tap("Coach send", [web.buttons["Send"]]); sleep(2); shot("Coach reply")
        }

        tap("Home tab", tab("Home"))
        tap("Log button (+)", [web.buttons["Log something"]]); sleep(1); shot("Log sheet")
        for kind in ["Weight", "Nicotine", "Note", "Blood pressure"] {
            tap("Log sheet › \(kind)", [web.buttons[kind]]); shot("Log sheet - \(kind)")
        }
        if tap("Systolic field", [web.textFields["Systolic"], web.textFields.firstMatch]) {
            app.typeText("121"); shot("Typing - keyboard up, no zoom")
        }
        tap("Close sheet", [web.buttons["Close"]]); shot("Sheet closed")

        for _ in 0..<4 { web.swipeDown() }   // the gear sits in the header, which scrolls away
        sleep(1)
        tap("Settings gear", [web.links["Settings"], web.buttons["Settings"]]); sleep(1); shot("Settings")
        web.swipeUp(); sleep(1); shot("Settings scrolled")
        web.swipeUp(); web.swipeUp(); sleep(1); shot("Settings bottom")
        for _ in 0..<4 { web.swipeDown() }
        tap("Settings › Done", [web.links["Done"], web.buttons["Done"]]); shot("Back home")

        // Pinch should not zoom the page.
        web.pinch(withScale: 2.0, velocity: 1.0); sleep(1); shot("After pinch - should not be zoomed")

        if !missing.isEmpty { XCTFail("Could not find: " + missing.joined(separator: ", ")) }
    }
}
