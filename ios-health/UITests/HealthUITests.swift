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
            // Tap at the element's on-screen centre: icon links in the web view can make isHittable throw.
            let f = el.frame
            if f.width > 0, f.height > 0 {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
            } else { el.tap() }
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
        XCTAssertTrue(web.staticTexts["BLOOD PRESSURE"].waitForExistence(timeout: 40), "blood-pressure screen never loaded")
        sleep(2)
        shot("BP home")
        web.swipeUp(); sleep(1); shot("BP home scrolled")
        web.swipeUp(); web.swipeUp(); sleep(1); shot("BP home bottom - readings")
        for _ in 0..<5 { web.swipeDown() }
        sleep(1)

        tap("Sync button", [web.buttons["Sync with Garmin now"]]); sleep(1); shot("After sync tap")

        tap("Log reading button", [web.buttons["Log reading"]]); sleep(1); shot("Log sheet")
        if tap("Systolic field", [web.textFields["Systolic"], web.textFields.firstMatch]) {
            app.typeText("121"); shot("Typing - keyboard up, no zoom")
            if tap("Diastolic field", [web.textFields["Diastolic"]]) { app.typeText("79") }
            tap("Save", [web.buttons["Save"]]); sleep(1); shot("Reading saved")
        }
        tap("+ button", [web.buttons["Log blood pressure"]]); sleep(1); shot("Log sheet from +")
        tap("Close sheet", [web.buttons["Close"]]); shot("Sheet closed")

        tap("Coach tab", tab("Coach")); sleep(1); shot("Coach")
        tap("Read my blood pressure", [web.buttons["Read my blood pressure"]]); sleep(2); shot("Coach - BP read")
        if tap("Coach text field", [web.textFields["Ask your coach"], web.textFields.firstMatch]) {
            app.typeText("Is my BP lower after good sleep?"); shot("Coach with keyboard")
            tap("Coach send", [web.buttons["Send"]]); sleep(2); shot("Coach reply")
        }

        tap("Labs tab", tab("Labs")); sleep(1); shot("Labs")
        web.swipeUp(); sleep(1); shot("Labs scrolled")
        for _ in 0..<3 { web.swipeDown() }

        tap("Settings tab", tab("Settings")); sleep(1); shot("Settings")
        web.swipeUp(); sleep(1); shot("Settings scrolled")
        web.swipeUp(); web.swipeUp(); sleep(1); shot("Settings bottom")

        tap("BP tab", tab("BP")); sleep(1)
        web.pinch(withScale: 2.0, velocity: 1.0); sleep(1); shot("After pinch - should not be zoomed")

        if !missing.isEmpty { XCTFail("Could not find: " + missing.joined(separator: ", ")) }
    }
}
