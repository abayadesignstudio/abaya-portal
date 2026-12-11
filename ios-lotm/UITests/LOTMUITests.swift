import XCTest

/// The app's own checks, run in the simulator before a build may go to TestFlight (and by hand: Actions ›
/// "Life of the Mind iOS walk-through"). Each test photographs its steps, so a failure can be seen, not just read.
///
/// The signed-in tests use the club's test member (LOTM_EMAIL / LOTM_PASSWORD, from the repository secrets
/// LOTM_TEST_EMAIL / LOTM_TEST_PASSWORD). That account is hidden from members: nothing it posts is seen by anyone else.
/// Without those secrets the signed-in tests are skipped, not passed.
final class LOTMUITests: XCTestCase {
    let app = XCUIApplication()
    var n = 0

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    // MARK: helpers

    func shot(_ name: String) {
        n += 1
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        let test = self.name.components(separatedBy: " ").last?.trimmingCharacters(in: CharacterSet(charactersIn: "]")) ?? "test"
        a.name = String(format: "%@-%02d-%@", test, n, name); a.lifetime = .keepAlways
        add(a)
    }
    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    /// What is on screen, in words, written to the build log (the pictures are kept with the run).
    func tree(_ why: String) {
        let lines = app.debugDescription.components(separatedBy: "\n").filter { $0.contains("label:") || $0.contains("identifier:") || $0.contains("value:") }
        print("TREE[\(why)] " + lines.prefix(140).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\nTREE  "))
    }
    override func record(_ issue: XCTIssue) { tree("failure: \(issue.compactDescription.prefix(80))"); super.record(issue) }
    var dock: XCUIElement { app.buttons["Write a post"] }

    /// Signs in through the web form the app opens with, or skips the test when no test member is configured.
    func signedIn() throws {
        let form = app.webViews.firstMatch.secureTextFields.firstMatch
        let feed = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        for _ in 0..<20 { if form.exists || feed.exists { break }; pause(1) }
        tree("start")
        if feed.exists && !form.exists { return }
        let env = ProcessInfo.processInfo.environment
        guard let email = env["LOTM_EMAIL"], let pw = env["LOTM_PASSWORD"], !email.isEmpty, !pw.isEmpty else {
            throw XCTSkip("No test member is set up (repository secrets LOTM_TEST_EMAIL and LOTM_TEST_PASSWORD)")
        }
        let web = app.webViews.firstMatch
        let mail = web.textFields.firstMatch
        XCTAssert(mail.waitForExistence(timeout: 30), "The sign-in form never appeared"); shot("sign-in")
        mail.tap(); mail.typeText(email)
        let pass = web.secureTextFields.firstMatch
        XCTAssert(pass.waitForExistence(timeout: 5), "The sign-in form has no password box")
        pass.tap(); pass.typeText(pw)
        if web.buttons["Sign in"].exists { web.buttons["Sign in"].tap() } else { app.typeText("\n") }
        XCTAssert(dock.waitForExistence(timeout: 45), "Signing in never reached the feed"); shot("signed-in")
    }

    /// The feed card holding the given words.
    func card(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "post-card")
            .containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
    func refreshFeed() {
        let top = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        if top.exists { top.swipeDown(velocity: .slow) } else { app.swipeDown() }
        pause(3)
    }
    func scrollTo(_ el: XCUIElement, tries: Int = 8) {
        var i = 0
        while !(el.exists && el.isHittable) && i < tries { app.swipeUp(velocity: .slow); i += 1 }
    }
    /// Writes and sends a post (or, `note`, a notebook entry) from the dock's pen.
    func write(_ text: String, note: Bool = false) {
        dock.tap()
        XCTAssert(app.buttons["compose-send"].waitForExistence(timeout: 10), "The writer didn't open")
        // the writing box: a multi-line text view or a growing text field, whichever the writer uses
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "The writer has no box to type in")
        if note { app.buttons["compose-kind-note"].tap(); pause(0.5) }
        field.tap(); field.typeText(text); shot(note ? "note-written" : "post-written")
        let send = app.buttons["compose-send"]
        XCTAssert(send.isEnabled, "Post/Save stayed greyed out with words in the box")
        send.tap()
        XCTAssert(field.waitForNonExistence(timeout: 30), "The writer didn't close after sending: " + (app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.count > 12 }.prefix(3).joined(separator: " / ")))
    }
    func mark(_ what: String) -> String { "LOTM test \(what) \(Int(Date().timeIntervalSince1970) % 1_000_000)" }

    // MARK: tests

    /// Opens at all, and a signed-out visitor sees the sign-in form (never a blank or broken screen).
    func testOpens() {
        let reached = dock.waitForExistence(timeout: 25) || app.webViews.firstMatch.textFields.firstMatch.waitForExistence(timeout: 20)
        shot("opening"); tree("opening")
        XCTAssert(reached, "The app opened on neither the feed nor the sign-in form")
    }

    /// The feed loads, scrolls and opens a post.
    func testFeed() throws {
        try signedIn()
        let first = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        XCTAssert(first.waitForExistence(timeout: 25), "The feed showed no posts"); shot("feed")
        app.swipeUp(velocity: .slow); pause(1); shot("feed-scrolled"); app.swipeDown(velocity: .fast)
        first.tap(); pause(3); shot("post-opened")
    }

    /// The whole life of a post: it appears, a like survives a refresh, Edit opens the editor, Delete asks about the
    /// right post and removes it.
    func testPostLifecycle() throws {
        try signedIn()
        let words = mark("post")
        write(words)
        let c = card(words)
        XCTAssert(c.waitForExistence(timeout: 30), "The new post never appeared in the feed"); shot("posted")

        c.buttons["Like"].tap()
        XCTAssert(c.buttons["Liked"].waitForExistence(timeout: 5), "Tapping the heart didn't mark it liked")
        refreshFeed()
        XCTAssert(card(words).buttons["Liked"].waitForExistence(timeout: 25), "The like was gone after a refresh"); shot("like-kept")

        card(words).buttons["More for this post"].tap()
        let edit = app.buttons["Edit"]
        XCTAssert(edit.waitForExistence(timeout: 5), "A new post's menu has no Edit"); shot("menu")
        edit.tap()
        let editing = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        XCTAssert(editing.waitForExistence(timeout: 20), "Edit didn't open the post in the editor"); shot("editor")
        for b in ["Cancel", "Close", "Back"] where app.buttons[b].exists && app.buttons[b].isHittable { app.buttons[b].tap(); break }
        pause(1.5)
        if !dock.isHittable { app.swipeDown(velocity: .fast); pause(1) }
        XCTAssert(dock.waitForExistence(timeout: 10), "Couldn't get back to the feed from the editor")

        deletePost(words)
        XCTAssert(card(words).waitForNonExistence(timeout: 15), "The post was still in the feed after Delete")
        settle()
        refreshFeed()
        XCTAssertFalse(card(words).exists, "The deleted post came back after a refresh"); shot("deleted")
    }

    /// Opens a post's menu, taps Delete, checks the confirmation names the post, and confirms.
    func deletePost(_ words: String) {
        card(words).buttons["More for this post"].tap()
        let del = app.buttons["Delete"]
        XCTAssert(del.waitForExistence(timeout: 5), "No Delete in my own post's menu")
        del.tap(); pause(0.8); shot("delete-asks")
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS 'Delete your post'", words)).firstMatch
        XCTAssert(named.waitForExistence(timeout: 5), "The delete confirmation doesn't name the post")
        let sure = app.sheets.buttons["Delete"].exists ? app.sheets.buttons["Delete"] : app.buttons.matching(identifier: "Delete").element(boundBy: max(0, app.buttons.matching(identifier: "Delete").count - 1))
        sure.tap()
    }
    /// Waits out the Undo window, so the delete reaches the server.
    func settle() {
        let toast = app.descendants(matching: .any).matching(identifier: "feed-toast").firstMatch
        _ = toast.waitForNonExistence(timeout: 12); pause(2)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Couldn'")).firstMatch.exists, "An error showed after deleting")
    }

    /// Deleting can be undone at once, and restored later from Settings › Recently deleted.
    func testDeleteUndoRestore() throws {
        try signedIn()
        let words = mark("restore")
        write(words)
        XCTAssert(card(words).waitForExistence(timeout: 30), "The new post never appeared"); shot("posted")

        deletePost(words)
        XCTAssert(card(words).waitForNonExistence(timeout: 10), "Delete didn't take the post off the feed")
        let undo = app.buttons["Undo"]
        XCTAssert(undo.waitForExistence(timeout: 3), "No Undo after deleting"); shot("undo-offered")
        undo.tap()
        XCTAssert(card(words).waitForExistence(timeout: 5), "Undo didn't bring the post back")
        pause(7); refreshFeed()
        XCTAssert(card(words).waitForExistence(timeout: 20), "After Undo the post was deleted anyway"); shot("undone")

        deletePost(words)
        settle(); refreshFeed()
        XCTAssertFalse(card(words).exists, "The deleted post came back after a refresh")

        app.buttons["Settings"].firstMatch.tap(); pause(2)
        let bin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recently deleted'")).firstMatch
        scrollTo(bin)
        XCTAssert(bin.waitForExistence(timeout: 10), "No Recently deleted in Settings")
        bin.tap()
        let row = app.descendants(matching: .any).matching(identifier: "binned").containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssert(row.waitForExistence(timeout: 20), "The deleted post isn't in Recently deleted"); shot("bin")
        row.buttons["Restore"].tap()
        XCTAssert(row.waitForNonExistence(timeout: 20), "Restore didn't take it out of Recently deleted")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Restoring showed an error: \(app.alerts.firstMatch.label)")
        app.swipeDown(velocity: .fast); pause(1)
        app.buttons["Feed"].firstMatch.tap(); pause(1); refreshFeed()
        XCTAssert(card(words).waitForExistence(timeout: 25), "The restored post isn't back in the feed"); shot("restored")

        deletePost(words); settle()   // leave nothing behind
    }

    /// A note saves to the notebook, opens, and can be deleted.
    func testNote() throws {
        try signedIn()
        let words = mark("note")
        write(words, note: true)
        app.buttons["Library"].tap(); pause(1.5)
        let notes = app.buttons["Notes"].firstMatch
        if notes.exists { notes.tap(); pause(2) }
        let entry = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssert(entry.waitForExistence(timeout: 20), "The note wasn't in the notebook"); shot("note-listed")
        entry.tap(); pause(1.5); shot("note-open")
        let edit = app.buttons["Edit"].firstMatch
        XCTAssert(edit.waitForExistence(timeout: 5), "An opened note has no Edit")
        edit.tap(); pause(1)
        let delete = app.buttons["Delete note"]
        scrollTo(delete)
        XCTAssert(delete.exists, "An opened note has no Delete")
        delete.tap(); app.sheets.buttons["Delete"].firstMatch.tap()
        XCTAssert(entry.waitForNonExistence(timeout: 15), "The deleted note stayed in the notebook"); shot("note-deleted")
    }

    /// The Drafting Board opens and draws.
    func testBoard() throws {
        try signedIn()
        app.buttons["Library"].tap(); pause(1.5)
        if app.buttons["Notes"].firstMatch.exists { app.buttons["Notes"].firstMatch.tap(); pause(1.5) }
        let board = app.buttons["Board"].firstMatch
        XCTAssert(board.waitForExistence(timeout: 10), "No way to the Drafting Board from the notebook")
        board.tap(); pause(6); shot("board")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'error' OR label CONTAINS[c] 'couldn'")).firstMatch.exists, "The board showed an error")
    }

    /// Library, chat, directory and settings all open without getting stuck.
    func testScreensOpen() throws {
        try signedIn()
        app.buttons["Library"].tap(); pause(2); shot("library")
        for tab in ["My Library", "LOTM", "Notes"] where app.buttons[tab].firstMatch.exists { app.buttons[tab].firstMatch.tap(); pause(1.5); shot(tab) }
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chat'")).firstMatch
        if chat.exists && chat.isHittable { chat.tap(); pause(3); shot("chat") }
        let settings = app.buttons["Settings"].firstMatch
        if settings.waitForExistence(timeout: 5) && settings.isHittable { settings.tap(); pause(2); shot("settings") }
        XCTAssertFalse(app.alerts.firstMatch.exists, "An error alert was showing: \(app.alerts.firstMatch.label)")
    }

    // MARK: diagnosis: thirty posts, likes across relaunches, an empty bullet post
    func say(_ s: String) { print("TREE[load30] " + s) }
    func likeState(_ words: String) -> String {
        let c = card(words)
        if !c.exists { return "no-card" }
        if c.buttons["Liked"].exists { return "Liked" }
        if c.buttons["Like"].exists { return "Like" }
        return "no-button"
    }
    /// Relaunches and writes down what the card's heart says every half second.
    func relaunchAndWatch(_ words: String, _ why: String, secs: Double = 14) -> String {
        app.terminate(); app.launch()
        let t0 = Date(); var line: [String] = []; var last = ""
        while Date().timeIntervalSince(t0) < secs {
            let s = likeState(words)
            if s != last { line.append(String(format: "%.1fs=%@", Date().timeIntervalSince(t0), s)); last = s }
            pause(0.3)
        }
        say("\(why): " + line.joined(separator: " -> "))
        return last
    }
    func testThirtyPosts() throws {
        try signedIn()
        refreshFeed(); pause(3)
        let top = "LOTM load 30"
        say("newest seeded post on screen: \(card(top).waitForExistence(timeout: 20))")
        let cards = app.descendants(matching: .any).matching(identifier: "post-card").count
        say("cards in the tree at the top: \(cards)")
        // 1. like, wait for the server, relaunch
        if likeState(top) == "Liked" { card(top).buttons["Liked"].tap(); pause(3) }
        card(top).buttons["Like"].tap(); pause(3)
        say("after like + 3s: \(likeState(top))")
        let a = relaunchAndWatch(top, "A liked, waited 3s, relaunched")
        // 2. unlike, wait, relaunch
        if likeState(top) == "Liked" { card(top).buttons["Liked"].tap(); pause(3) }
        say("after unlike + 3s: \(likeState(top))")
        let b = relaunchAndWatch(top, "B unliked, waited 3s, relaunched")
        // 3. like and close the app at once
        if likeState(top) == "Like" { card(top).buttons["Like"].tap() }
        let c = relaunchAndWatch(top, "C liked and closed at once")
        // 4. two quick taps
        let before = likeState(top)
        let btn = card(top).buttons[before == "Liked" ? "Liked" : "Like"]
        if btn.exists { btn.tap(); let other = card(top).buttons[before == "Liked" ? "Like" : "Liked"]; if other.waitForExistence(timeout: 1) { other.tap() } }
        pause(4); let shown = likeState(top)
        refreshFeed(); pause(3)
        say("D two quick taps: before=\(before) shown=\(shown) after refresh=\(likeState(top))")
        // 5. the thirtieth post down
        var swipes = 0
        let last = card("LOTM load 01")
        while !last.exists && swipes < 90 { app.swipeUp(velocity: .fast); swipes += 1 }
        say("E post 30 of 30 (load 01) found: \(last.exists) after \(swipes) swipes")
        var more = 0
        let oldest = card("For Consideration")
        while !oldest.exists && more < 60 { app.swipeUp(velocity: .fast); more += 1 }
        say("F oldest club post found below the thirty: \(oldest.exists) after \(more) more swipes")
        shot("bottom")
        // 6. a draft that is only a bullet
        app.terminate(); app.launch()
        XCTAssert(dock.waitForExistence(timeout: 40))
        dock.tap()
        let send = app.buttons["compose-send"]
        if send.waitForExistence(timeout: 10) {
            say("G empty writer: Post enabled=\(send.isEnabled)")
            let bullet = app.buttons["Bullet list"]
            if bullet.exists { bullet.tap(); pause(1); say("G after the bullet button only: Post enabled=\(send.isEnabled)") } else { say("G no bullet button found") }
            shot("bullet-only")
        } else { say("G writer did not open") }
        say("summary A=\(a) B=\(b) C=\(c)")
    }
}
