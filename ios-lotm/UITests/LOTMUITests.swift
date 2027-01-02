import XCTest
import UIKit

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
        app.launchArguments += ["-lotmStill", "YES"]      // the header's flames and leaves hold still, so the app goes idle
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
    /// How many near-cream pixels an element shows: its words, as drawn. The picture is measured here and kept nowhere.
    func brightPixels(_ e: XCUIElement) -> Int {
        guard let cg = e.screenshot().image.cgImage else { return -1 }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var n = 0, i = 0
        while i < px.count { if px[i] > 190 && px[i + 1] > 185 && px[i + 2] > 160 { n += 1 }; i += 4 }
        return n
    }
    /// What is on screen, written to the build log: the kinds of element, where they are and their test names.
    /// The repository and its logs are public, so members' words and names are never printed: any label or value
    /// is replaced by its length, unless it is the test member's own ("LOTM test …") or one of the app's own words.
    func tree(_ why: String) {
        let lines = app.debugDescription.components(separatedBy: "\n").filter { $0.contains("label:") || $0.contains("identifier:") || $0.contains("value:") }
        print("TREE[\(why)] " + lines.prefix(140).map { Self.redact($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: "\nTREE  "))
    }
    static let chrome: Set<String> = ["Like", "Liked", "Save", "Saved", "Reply", "Share", "More for this post", "Undo", "Delete", "Cancel", "Post", "Save draft",
        "Feed", "Library", "Settings", "Notifications", "Search", "Write a post", "Edit", "Quote in a post", "Who can reply", "Everyone", "No one",
        "Everyone in the club", "No one: replies off", "Recently deleted", "Past tickets", "No past tickets.", "Restore", "Drafts and scheduled", "Post deleted", "Replies turned off", "Everyone can reply"]
    static func redact(_ line: String) -> String {
        var out = line
        for key in ["label", "value", "placeholderValue", "title"] {
            guard let r = try? NSRegularExpression(pattern: key + #": '((?:[^'\\]|\\.)*)'"#) else { continue }
            let ns = out as NSString
            for m in r.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let text = ns.substring(with: m.range(at: 1))
                if text.contains("LOTM test") || text.hasPrefix("LOTM Test") || chrome.contains(text) || text.count <= 2 { continue }
                out = (out as NSString).replacingCharacters(in: m.range(at: 1), with: "‹\(text.count) chars›")
            }
        }
        // a text box's value is printed without quotes, to the end of the line
        if let r = out.range(of: #"value: (?!')(.+)$"#, options: .regularExpression) {
            let text = String(out[r].dropFirst("value: ".count))
            if !(text.contains("LOTM test") || chrome.contains(text) || text.count <= 2) { out.replaceSubrange(r, with: "value: ‹\(text.count) chars›") }
        }
        return out
    }
    override func record(_ issue: XCTIssue) { tree("failure: \(issue.compactDescription.prefix(80))"); super.record(issue) }
    var dock: XCUIElement { app.buttons["Write a post"] }

    var signInEmail: XCUIElement { app.textFields["login-email"] }
    /// Signs in through the app's own sign-in screen, or skips the test when no test member is configured.
    func signedIn() throws {
        let feed = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        for _ in 0..<40 { if signInEmail.exists || feed.exists { break }; pause(0.5) }
        tree("start")
        if feed.exists && !signInEmail.exists { return }
        let env = ProcessInfo.processInfo.environment
        guard let email = env["LOTM_EMAIL"], let pw = env["LOTM_PASSWORD"], !email.isEmpty, !pw.isEmpty else {
            throw XCTSkip("No test member is set up (repository secrets LOTM_TEST_EMAIL and LOTM_TEST_PASSWORD)")
        }
        XCTAssert(signInEmail.waitForExistence(timeout: 30), "The sign-in screen never appeared"); shot("sign-in")
        signInEmail.tap()
        // On a cold simulator the first tap can land before the keyboard is ready (build 218 failed here): tap again until the box has the cursor.
        for _ in 0..<5 where (signInEmail.value(forKey: "hasKeyboardFocus") as? Bool) != true { pause(1); signInEmail.tap() }
        signInEmail.typeText(email)
        let pass = app.secureTextFields["login-password"]
        XCTAssert(pass.waitForExistence(timeout: 5), "The sign-in screen has no password box")
        pass.tap(); pass.typeText(pw)
        app.buttons["login-submit"].tap()
        XCTAssert(feed.waitForExistence(timeout: 45), "Signing in never reached the feed: " + (app.staticTexts["login-note"].exists ? app.staticTexts["login-note"].label : "")); shot("signed-in")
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
        let reached = signInEmail.waitForExistence(timeout: 25) || app.descendants(matching: .any).matching(identifier: "post-card").firstMatch.waitForExistence(timeout: 20)
        shot("opening"); tree("opening")
        XCTAssert(reached, "The app opened on neither the feed nor the sign-in form")
    }

    /// The feed loads, scrolls and opens a post.
    func testFeed() throws {
        try signedIn()
        let first = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        XCTAssert(first.waitForExistence(timeout: 25), "The feed showed no posts"); shot("feed")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "skeleton").firstMatch.exists, "The loading skeleton stayed after the posts came")
        // pulling to refresh twice in a row: the second pull must not show "Couldn't refresh: cancelled"
        first.swipeDown(velocity: .slow); pause(0.4); first.swipeDown(velocity: .slow)
        let oops = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Couldn’t refresh'")).firstMatch
        XCTAssertFalse(oops.waitForExistence(timeout: 6), "Refreshing twice showed an error: \(oops.label)"); pause(2)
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
        // the app's own writer opens, filled with the post's words; a change saved shows in the feed
        let kinds = "(elementType == \(XCUIElement.ElementType.textView.rawValue) OR elementType == \(XCUIElement.ElementType.textField.rawValue))"
        let filled = app.descendants(matching: .any).matching(NSPredicate(format: kinds + " AND value CONTAINS %@", words)).firstMatch
        XCTAssert(filled.waitForExistence(timeout: 20), "Edit didn't open the post's words in the writer"); shot("editor")
        let save = app.buttons["compose-send"]
        XCTAssertEqual(save.label, "Save", "The writer opened by Edit doesn't offer Save")
        // the cursor waits at the end of the words; a tap, if needed, goes to the end too
        if app.keyboards.count == 0 { filled.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap(); pause(0.8) }
        app.typeText(" edited"); pause(0.8)
        save.tap()
        let edited = words + " edited"
        XCTAssert(card(edited).waitForExistence(timeout: 25), "The edited words never showed in the feed"); shot("edited")

        deletePost(edited)
        XCTAssert(card(edited).waitForNonExistence(timeout: 15), "The post was still in the feed after Delete")
        settle()
        refreshFeed()
        XCTAssertFalse(card(edited).exists, "The deleted post came back after a refresh"); shot("deleted")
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
        _ = toast.waitForNonExistence(timeout: 18); pause(2)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Couldn'")).firstMatch.exists, "An error showed after deleting")
    }

    /// Deleting can be undone at once, and restored later from Settings › Recently deleted.
    func testDeleteUndoRestore() throws {
        try signedIn()
        let words = mark("restore")
        write(words)
        XCTAssert(card(words).waitForExistence(timeout: 30), "The new post never appeared"); shot("posted")

        deletePost(words)
        // Undo lasts 10 seconds: look for it first, then check the post left the feed
        let undo = app.buttons["Undo"]
        XCTAssert(undo.waitForExistence(timeout: 4), "No Undo after deleting"); shot("undo-offered")
        XCTAssertFalse(card(words).exists, "Delete didn't take the post off the feed")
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
        openNotes()
        // the note is also among the newest three in My Library, which is off to the left now: take the one on screen
        let found = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words))
        XCTAssert(found.firstMatch.waitForExistence(timeout: 20), "The note wasn't in the notebook"); shot("note-listed")
        let entry = found.allElementsBoundByIndex.first { $0.isHittable } ?? found.firstMatch
        XCTAssert(entry.isHittable, "The note is in the notebook but can't be reached on screen")
        // long-press › Delete asks first: nothing is deleted on one tap (Joshua, Dec 22). Cancel, and the note is still there.
        entry.press(forDuration: 1.3)
        let quick = app.buttons["Delete"].firstMatch
        if quick.waitForExistence(timeout: 4) {
            quick.tap(); pause(1)
            let sure = app.sheets.buttons["Delete"].firstMatch, cancel = app.sheets.buttons["Cancel"].firstMatch
            XCTAssert(sure.waitForExistence(timeout: 4), "Long-press › Delete didn't ask before deleting the note")
            if cancel.exists { cancel.tap() } else { app.swipeDown(velocity: .fast) }
            pause(1)
            XCTAssert(entry.waitForExistence(timeout: 5), "The note went although Delete was cancelled")
        } else { app.tap() }      // no menu came up: close whatever did, and go on
        entry.tap(); pause(1.5); shot("note-open")
        let edit = app.buttons["Edit"].firstMatch
        XCTAssert(edit.waitForExistence(timeout: 5), "An opened note has no Edit")
        edit.tap(); pause(1)
        // the note's own editor (the same real editor as the post writer): it holds the words and draws them
        let box = app.textViews.firstMatch
        XCTAssert(box.waitForExistence(timeout: 5), "An opened note has no box to edit in")
        XCTAssert((box.value as? String ?? "").contains(words), "The note's editor doesn't hold the note's words")
        let ink = brightPixels(box)
        print("PROBE[note ink] \(ink) bright pixels in \(box.frame.size)")
        XCTAssertGreaterThan(ink, 800, "The note's words aren't drawn in its editor (\(ink) bright pixels)")
        let delete = app.buttons["Delete note"]
        scrollTo(delete)
        XCTAssert(delete.exists, "An opened note has no Delete")
        delete.tap(); app.sheets.buttons["Delete"].firstMatch.tap()
        XCTAssert(entry.waitForNonExistence(timeout: 15), "The deleted note stayed in the notebook"); shot("note-deleted")
    }

    /// Joshua's crash, Jan 1 (build 241, three times running): the Quote tool on a new post, a long press, Paste, and
    /// the app was gone. The clipboard here holds what a web page gives: words, their HTML and a picture in it. Paste
    /// must leave the writer standing with the words in it, and nothing but the words.
    func testPasteIntoAQuote() throws {
        try signedIn()
        UIPasteboard.general.setItems([["public.html": "<p>LOTM test pasted <b>words</b> <img src=\"https://lotmstudy.org/icon.png\"> from a page</p>".data(using: .utf8)!,
                                        "public.utf8-plain-text": "LOTM test pasted words from a page"]])
        dock.tap()
        XCTAssert(app.buttons["compose-send"].waitForExistence(timeout: 10), "The writer didn't open")
        let field = app.textViews.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "The writer has no box to type in")
        field.tap(); pause(0.6)
        let quote = app.buttons["Quote"].firstMatch
        XCTAssert(quote.exists, "The writer has no Quote tool")
        quote.tap(); pause(0.6)
        // a word first: on a wholly empty box the simulator's long press brought up no menu at all (build 246)
        field.typeText("Said: "); pause(0.4)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste'")).firstMatch
        for way in ["a tap on the words", "a long press"] where !paste.exists {
            if way == "a long press" { field.press(forDuration: 1.1) } else { field.tap() }
            pause(0.9)
            print("PROBE[paste] after \(way): Paste offered \(paste.exists); menu says \(app.menuItems.allElementsBoundByIndex.map(\.label))")
        }
        guard paste.waitForExistence(timeout: 3) else { print("PROBE[paste] the menu offered no Paste"); throw XCTSkip("The simulator's menu offered no Paste") }
        paste.tap(); pause(1.0)
        // iOS may ask first whether the app may read the clipboard
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = board.buttons["Allow Paste"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap(); pause(1.0) }
        let alive = app.state == .runningForeground && app.buttons["compose-send"].exists
        let got = (field.exists ? field.value as? String : nil) ?? ""
        print("PROBE[paste] writer still there \(alive), words in the box \(got.contains("pasted words"))")
        // Leave nothing behind: the writer keeps unsent words for the next time it opens, and in build 247 the next
        // check's post began with these, so its delete confirmation named the wrong words.
        if alive {
            app.buttons["Cancel"].firstMatch.tap()
            let drop = app.buttons["Delete post"].firstMatch
            if drop.waitForExistence(timeout: 5) { drop.tap() }
            let closed = app.buttons["compose-send"].waitForNonExistence(timeout: 10)
            print("PROBE[paste] writer emptied and closed \(closed)")
            XCTAssert(closed, "The writer didn't close after Cancel, Delete post")
        }
        XCTAssert(alive, "The app went away on Paste into a quote")
        XCTAssert(got.contains("LOTM test pasted words from a page"), "Paste didn't put the words in the box")
    }
    /// The notebook lives inside My Library (there is no Notes tab): "See all" in My Notes, at the foot of that page.
    private func openNotes() {
        let mine = app.buttons["My Library"].firstMatch
        if mine.waitForExistence(timeout: 10) { mine.tap(); pause(1.5) }
        let all = app.buttons["lib-notes"].firstMatch
        // It must be clear of the bar at the foot of the screen before it is tapped: "hittable" is true of a button
        // lying under that bar, and a tap there landed on the bar's Directory button (build 246).
        let clear = app.frame.height - 150
        func reachable() -> Bool { all.exists && all.frame.minY > 140 && all.frame.maxY < clear }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        var n = 0
        while !reachable() && n < 24 { from.press(forDuration: 0.05, thenDragTo: to); n += 1; pause(0.5) }
        print("TREE[notes way] \(all.exists ? "\(all.frame)" : "not there") after \(n) drags, screen \(app.frame.height) tall")
        XCTAssert(reachable(), "“See all” in My Notes can't be brought clear of the bar at the foot of the screen")
        all.tap(); pause(2)
    }
    /// The Drafting Board opens and draws.
    func testBoard() throws {
        try signedIn()
        app.buttons["Library"].tap(); pause(1.5)
        openNotes()
        let board = app.buttons["Board"].firstMatch
        XCTAssert(board.waitForExistence(timeout: 10), "No way to the Drafting Board from the notebook")
        board.tap(); pause(6); shot("board")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'error' OR label CONTAINS[c] 'couldn'")).firstMatch.exists, "The board showed an error")
    }

    /// Library, chat, directory and settings all open without getting stuck.
    func testScreensOpen() throws {
        try signedIn()
        app.buttons["Library"].tap(); pause(2); shot("library")
        XCTAssert(app.buttons["LOTM Library"].firstMatch.waitForExistence(timeout: 10), "The Library has no “LOTM Library” tab")
        XCTAssertFalse(app.buttons["Notes"].firstMatch.exists && app.buttons["LOTM"].firstMatch.exists, "The old three tabs are still there")
        for tab in ["LOTM Library", "My Library"] where app.buttons[tab].firstMatch.exists { app.buttons[tab].firstMatch.tap(); pause(1.5); shot(tab) }
        openNotes()
        XCTAssert(app.buttons["notes-back"].firstMatch.waitForExistence(timeout: 8), "The notebook didn't open from My Library")
        app.buttons["notes-back"].firstMatch.tap(); pause(1.5)
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chat'")).firstMatch
        if chat.exists && chat.isHittable { chat.tap(); pause(3); shot("chat") }
        let settings = app.buttons["Settings"].firstMatch
        if settings.waitForExistence(timeout: 5) && settings.isHittable { settings.tap(); pause(2); shot("settings") }
        XCTAssertFalse(app.alerts.firstMatch.exists, "An error alert was showing: \(app.alerts.firstMatch.label)")
    }

    // MARK: likes across relaunches, a draft of marks alone, older posts

    func likeState(_ words: String) -> String {
        let c = card(words)
        if !c.exists { return "no-card" }
        if c.buttons["Liked"].exists { return "Liked" }
        if c.buttons["Like"].exists { return "Like" }
        return "no-button"
    }
    /// Closes and reopens the app, and returns every state the card's heart showed, in order.
    func relaunchAndWatch(_ words: String, secs: Double = 12) -> [String] {
        app.terminate(); app.launch()
        let t0 = Date(); var seen: [String] = []
        while Date().timeIntervalSince(t0) < secs {
            let s = likeState(words)
            if (s == "Like" || s == "Liked") && seen.last != s { seen.append(s) }
            pause(0.3)
        }
        print("TREE[likes] \(words): " + seen.joined(separator: " -> "))
        return seen
    }
    /// The heart shows what was last done from the first moment the app reopens: never the state before it.
    func testLikeSurvivesRelaunch() throws {
        try signedIn()
        let words = mark("heart")
        write(words); refreshFeed()
        XCTAssert(card(words).waitForExistence(timeout: 20), "The new post isn't in the feed")
        card(words).buttons["Like"].tap(); pause(3)
        XCTAssertEqual(relaunchAndWatch(words), ["Liked"], "After a like, the reopened app showed something other than Liked throughout")
        card(words).buttons["Liked"].tap(); pause(3)
        XCTAssertEqual(relaunchAndWatch(words), ["Like"], "After an unlike, the reopened app showed something other than not-liked throughout")
        card(words).buttons["Like"].tap()
        XCTAssertEqual(relaunchAndWatch(words), ["Liked"], "A like made just before closing the app was lost or shown late")
        deletePost(words); settle()   // wait out Undo so the post really goes (it was left behind each run)
    }
    /// An empty writer can't post, and the post writer has no list tools (Joshua had them taken out, Dec 29).
    func testMarksAloneCantPost() throws {
        try signedIn()
        dock.tap()
        let send = app.buttons["compose-send"]
        XCTAssert(send.waitForExistence(timeout: 10), "The writer didn't open")
        XCTAssertFalse(send.isEnabled, "Post is lit on an empty writer")
        XCTAssert(app.buttons["Quote"].waitForExistence(timeout: 5), "No Quote button")
        for name in ["Bullet list", "Numbered list"] {
            XCTAssertFalse(app.buttons[name].exists, "The post writer still has a \(name) button")
        }
    }
    /// The writer's tools work in among the words, as in a professional writing app: several quotes between ordinary
    /// lines (Return carries a quote on, Return on an empty quoted line ends it), the # tool never glues onto a word,
    /// and the post shows each quote where it was written.
    func testWritingTools() throws {
        try signedIn()
        let words = mark("tools")
        dock.tap()
        XCTAssert(app.buttons["compose-send"].waitForExistence(timeout: 10), "The writer didn't open")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "The writer has no box to type in")
        field.tap(); field.typeText(words + "\n")
        let quote = app.buttons["Quote"].firstMatch
        XCTAssert(quote.exists, "The writer has no Quote tool")
        quote.tap(); pause(0.6)
        field.typeText("First quoted line\n"); pause(0.4)
        field.typeText("Still quoted\n"); pause(0.5)
        field.typeText("\n"); pause(0.5)                           // Return on the empty quoted line ends the quote
        field.typeText("Words between"); pause(0.4)
        field.typeText("\n"); quote.tap(); pause(0.6)
        field.typeText("Second quote\n"); pause(0.5)
        field.typeText("\n"); pause(0.5)
        field.typeText("Closing words"); pause(0.4)
        app.buttons["Topic"].tap(); pause(0.6); field.typeText("tools"); pause(0.8)
        let v = field.value as? String ?? ""
        // the words are really drawn on the screen (not only held by the box): count the cream pixels in the box
        let ink = brightPixels(field)
        print("PROBE[writer ink] \(ink) bright pixels in \(field.frame.size)")
        XCTAssertGreaterThan(ink, 3000, "The writer's words aren't drawn on the screen (\(ink) bright pixels)")
        // the editor draws a quote's rule and a list's marks itself: no typed mark is ever in the box
        XCTAssertFalse(v.contains("▎") || v.contains("•"), "The writer shows a typed mark for a quote or a list")
        XCTAssert(v.contains("First quoted line") && v.contains("Still quoted") && v.contains("Second quote"), "The quoted lines aren't in the box (\(v.count) characters)")
        XCTAssert(v.contains("Closing words #tools"), "The # tool didn't put a space before itself (\(v.count) characters)")
        shot("writing-tools")
        app.buttons["compose-send"].tap()
        XCTAssert(field.waitForNonExistence(timeout: 30), "The writer didn't close after posting")
        let c = card(words)
        XCTAssert(c.waitForExistence(timeout: 30), "The post never appeared")
        let q1 = c.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First quoted line'")).firstMatch
        let mid = c.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Words between'")).firstMatch
        let q2 = c.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Second quote'")).firstMatch
        XCTAssert(q1.exists && mid.exists && q2.exists, "The post doesn't show both quotes and the words between them")
        XCTAssert(q1.frame.minY < mid.frame.minY && mid.frame.minY < q2.frame.minY, "The quotes aren't where they were written")
        shot("quotes-posted")
        deletePost(words); settle()
    }

    /// Older posts keep arriving as the feed is scrolled (five at a time here, so the club's own posts are enough to need it).
    func testOlderPostsLoad() throws {
        try signedIn()
        app.terminate(); app.launchArguments += ["-lotmPage", "5"]; app.launch()
        XCTAssert(dock.waitForExistence(timeout: 40), "The app didn't reopen to the feed")
        // a plain text lookup: asking for "the card containing" on every swipe made the simulator time out
        let oldest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "For Consideration")).firstMatch
        // swipe in fives and look between them: a lookup after every swipe kept the simulator from ever settling
        var swipes = 0
        while !oldest.exists && swipes < 70 { for _ in 0..<5 { app.swipeUp(velocity: .fast) }; swipes += 5; pause(1); print("TREE[older] \(swipes) swipes, foot mark showing: \(app.descendants(matching: .any).matching(identifier: "feed-more").firstMatch.exists)") }
        print("TREE[older] oldest post found: \(oldest.exists) after \(swipes) swipes")
        XCTAssert(oldest.exists, "Scrolling never reached the club's oldest post: older pages didn't load")
    }

    // MARK: the app's own sign-in

    /// Signed in once, the app opens straight to the feed after being closed: no sign-in screen, no web page.
    func testStaysSignedIn() throws {
        try signedIn()
        app.terminate(); app.launch()
        let feed = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        XCTAssert(feed.waitForExistence(timeout: 30), "After reopening, the feed didn't load")
        XCTAssertFalse(signInEmail.exists, "After reopening, the app asked to sign in again"); shot("reopened")
    }
    /// A wrong password is refused with a message, and the app stays on the sign-in screen.
    func testWrongPassword() throws {
        let feed = app.descendants(matching: .any).matching(identifier: "post-card").firstMatch
        for _ in 0..<40 { if signInEmail.exists || feed.exists { break }; pause(0.5) }
        if feed.exists {    // signed in from an earlier test: sign out first
            app.buttons["Settings"].tap(); pause(1)
            let out = app.buttons["Sign out"]; scrollTo(out, tries: 12)
            XCTAssert(out.exists, "No Sign out in Settings"); out.tap()
            let sure = app.sheets.buttons["Sign out"].exists ? app.sheets.buttons["Sign out"] : app.buttons.matching(identifier: "Sign out").element(boundBy: max(0, app.buttons.matching(identifier: "Sign out").count - 1))
            sure.tap()
        }
        XCTAssert(signInEmail.waitForExistence(timeout: 20), "Signing out didn't bring up the sign-in screen"); shot("signed-out")
        signInEmail.tap(); signInEmail.typeText("nobody@lotmstudy.org")
        let pass = app.secureTextFields["login-password"]; pass.tap(); pass.typeText("not-the-password")
        app.buttons["login-submit"].tap()
        XCTAssert(app.staticTexts["login-note"].waitForExistence(timeout: 20), "A wrong password showed no message"); shot("refused")
        print("TREE[signin] refused with: \(app.staticTexts["login-note"].label)")
        XCTAssertFalse(feed.exists, "A wrong password reached the feed")
    }

    // MARK: the book page

    /// A book's page opens; shelving, a rating and a review are saved and still there after reopening; then undone.
    func testBookPage() throws {
        try signedIn()
        let leisure = "184a9410-9357-4128-9298-61dc158f7c64"
        app.terminate(); app.launchArguments += ["-lotmOpenBook", leisure]; app.launch()
        let page = app.descendants(matching: .any).matching(identifier: "book-page").firstMatch
        XCTAssert(page.waitForExistence(timeout: 40), "The book page didn't open")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Leisure")).firstMatch.waitForExistence(timeout: 20), "The book page didn't load its book"); shot("book")
        // start clean, whatever an interrupted earlier run left
        if app.buttons["shelf-reading"].isSelected { app.buttons["shelf-reading"].tap(); if app.buttons["Remove"].waitForExistence(timeout: 5) { app.buttons["Remove"].tap() }; pause(2) }
        if let on = (1...5).last(where: { app.buttons["star-\($0)"].isSelected }) { app.buttons["star-\(on)"].tap(); pause(2) }
        app.buttons["shelf-reading"].tap(); pause(2)
        // the tap can land before the page is ready for it: wait for the shelf to show as chosen, and tap once more if it doesn't
        let onShelf = NSPredicate(format: "isSelected == true")
        if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: onShelf, object: app.buttons["shelf-reading"])], timeout: 8) != .completed {
            print("TREE[book] the first shelf tap didn't take; tapping again"); app.buttons["shelf-reading"].tap()
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: onShelf, object: app.buttons["shelf-reading"])], timeout: 8), .completed, "The shelf didn't take")
        }
        pause(2)
        app.buttons["star-4"].tap(); pause(2)
        XCTAssert(app.buttons["star-4"].isSelected && !app.buttons["star-5"].isSelected, "The rating didn't take")
        app.buttons["review-write"].tap()
        let words = "Test review \(Int(Date().timeIntervalSince1970) % 100000)"
        let field = app.textViews["review-text"].exists ? app.textViews["review-text"] : app.textFields["review-text"]
        XCTAssert(field.waitForExistence(timeout: 5), "No review box"); field.typeText(words)
        app.buttons["review-save"].tap(); pause(3); shot("reviewed")
        // reopen: all three are still there
        app.terminate(); app.launch()
        XCTAssert(page.waitForExistence(timeout: 40), "The book page didn't open again")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 20), "The review wasn't kept")
        XCTAssert(app.buttons["shelf-reading"].isSelected, "The shelf wasn't kept")
        XCTAssert(app.buttons["star-4"].isSelected && !app.buttons["star-5"].isSelected, "The 4-star rating wasn't kept"); shot("kept")
        // undo: clear the rating and review, take it off the shelf
        app.buttons["star-4"].tap(); pause(2)
        let f2 = app.textViews["review-text"].exists ? app.textViews["review-text"] : app.textFields["review-text"]
        if f2.exists { f2.tap(); f2.press(forDuration: 1.2); if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }; f2.typeText(XCUIKeyboardKey.delete.rawValue); app.buttons["review-save"].tap(); pause(2) }
        app.buttons["shelf-reading"].tap()
        let remove = app.buttons["Remove"]; if remove.waitForExistence(timeout: 5) { remove.tap() }
        pause(2); shot("undone")
        XCTAssertFalse(app.buttons["shelf-reading"].isSelected, "Couldn't take the book off the shelf")
    }

    /// A post tagged with a book (the check seeds one: "LOTM test book link") opens that book's page.
    func testBookFromPost() throws {
        try signedIn()
        let post = card("LOTM test book link")
        guard post.waitForExistence(timeout: 20) else { throw XCTSkip("No post with a book to try (seeded only for a full check)") }
        let book = post.buttons["post-book"].exists ? post.buttons["post-book"] : app.buttons["post-book"].firstMatch
        XCTAssert(book.waitForExistence(timeout: 5), "The post shows no book"); book.tap()
        let page = app.descendants(matching: .any).matching(identifier: "book-page").firstMatch
        XCTAssert(page.waitForExistence(timeout: 20), "Tapping the post's book didn't open its page")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Posts about it")).firstMatch.waitForExistence(timeout: 20), "The book page doesn't list the post")
        shot("book-from-post")
    }
    /// Tickets for an event that is over are in Settings › Past tickets (not in My Library), without Release.
    func testPastTickets() throws {
        try signedIn()
        app.buttons["Settings"].firstMatch.tap(); pause(2)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Past tickets'")).firstMatch
        scrollTo(row)
        XCTAssert(row.waitForExistence(timeout: 10), "No Past tickets in Settings")
        row.tap(); pause(2)
        let ticket = app.staticTexts["Rejoice! · PCPC Christmas Concert"]
        // The test member holds a past ticket (no. 35, kept on purpose), and Settings is opened here before the Library
        // ever is: no ticket showing is a failure, not a skip (build 233 showed "No past tickets." this way).
        XCTAssert(ticket.waitForExistence(timeout: 30), "Settings › Past tickets doesn't show the test member's past ticket")
        XCTAssertFalse(app.buttons["Release"].exists, "A past ticket offers Release")
        shot("past-tickets")
    }

    /// Settings › Change password (Dec 31): it opens, Save stays off until the new password is typed twice the same,
    /// and a wrong current password is refused in plain words. The test member's password is never changed.
    func testChangePassword() throws {
        try signedIn()
        app.buttons["Settings"].firstMatch.tap(); pause(2)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Change password'")).firstMatch
        scrollTo(row)
        XCTAssert(row.waitForExistence(timeout: 10), "No Change password in Settings")
        row.tap(); pause(2)
        let cur = app.secureTextFields["password-current"], new = app.secureTextFields["password-new"], again = app.secureTextFields["password-again"]
        let save = app.buttons["password-save"]
        XCTAssert(cur.waitForExistence(timeout: 10), "Change password didn't open")
        XCTAssertFalse(save.isEnabled, "Save is on with nothing typed")
        cur.tap(); cur.typeText("not-the-password-1")
        new.tap(); new.typeText("another-one-12")
        again.tap(); again.typeText("another-one-13"); pause(0.6)
        XCTAssertFalse(save.isEnabled, "Save is on though the two new passwords differ")
        again.typeText(XCUIKeyboardKey.delete.rawValue); again.typeText("2"); pause(0.6)
        XCTAssert(save.isEnabled, "Save stays off with the new password typed twice the same")
        save.tap()
        XCTAssert(app.staticTexts["password-said"].waitForExistence(timeout: 25), "A wrong current password gave no message")
        XCTAssertFalse(app.staticTexts["password-changed"].exists, "The password changed with a wrong current password")
        shot("change-password")
    }

    // MARK: live updates

    /// The test member, signed in a second time from the test itself: what it changes there must reach the open feed by itself.
    struct Outside {
        static let url = "https://keyelnsyogvcxolrmbey.supabase.co", key = "sb_publishable_76pO8qwW49SUA7kLUqzyqw_N88y0LmV"
        var token = "", me = ""
        func call(_ method: String, _ path: String, _ json: Any? = nil, auth: Bool = true) throws -> Any? {
            var r = URLRequest(url: URL(string: Self.url + path)!); r.httpMethod = method; r.timeoutInterval = 30
            r.setValue(Self.key, forHTTPHeaderField: "apikey"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if auth { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            r.setValue("return=representation", forHTTPHeaderField: "Prefer")
            if let json { r.httpBody = try JSONSerialization.data(withJSONObject: json) }
            var out: (Data?, Int) = (nil, 0)
            let done = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: r) { d, resp, _ in out = (d, (resp as? HTTPURLResponse)?.statusCode ?? 0); done.signal() }.resume()
            _ = done.wait(timeout: .now() + 35)
            guard (200..<300).contains(out.1) else { throw NSError(domain: "outside", code: out.1, userInfo: [NSLocalizedDescriptionKey: "\(method) \(path.prefix(40)): \(out.1) " + String(decoding: out.0 ?? Data(), as: UTF8.self).prefix(200)]) }
            return out.0.flatMap { d -> Any? in d.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: d)) }
        }
        static func signIn() throws -> Outside {
            let env = ProcessInfo.processInfo.environment
            guard let email = env["LOTM_EMAIL"], let pw = env["LOTM_PASSWORD"], !email.isEmpty else { throw XCTSkip("No test member is set up") }
            let d = try Outside().call("POST", "/auth/v1/token?grant_type=password", ["email": email, "password": pw], auth: false) as? [String: Any]
            let user = d?["user"] as? [String: Any]
            return Outside(token: d?["access_token"] as? String ?? "", me: user?["id"] as? String ?? "")
        }
    }

    /// A post, a like and a delete made elsewhere show in the open feed without pulling to refresh.
    func testLiveUpdates() throws {
        try signedIn()
        XCTAssert(dock.waitForExistence(timeout: 20), "The feed didn't open")
        pause(4)                                                    // the live connection joins after the feed loads
        let o = try Outside.signIn()
        let words = mark("live")
        let row: [String: Any] = ["user_id": o.me, "title": words, "body": words, "body_html": "<p>\(words)</p>", "aside_type": "Reflection",
                                  "allow_comments": true, "reply_policy": "everyone", "post_format": "note", "visibility": "public"]
        let made = try o.call("POST", "/rest/v1/asides?select=id", row) as? [[String: Any]]
        let id = made?.first?["id"] as? String ?? ""
        XCTAssertFalse(id.isEmpty, "The test couldn't make its post")
        defer { _ = try? o.call("DELETE", "/rest/v1/asides?id=eq.\(id)") }
        XCTAssert(card(words).waitForExistence(timeout: 20), "A post made elsewhere never appeared without a refresh"); shot("live-post")

        _ = try o.call("POST", "/rest/v1/aside_likes", ["aside_id": id, "user_id": o.me])
        XCTAssert(card(words).buttons["Liked"].waitForExistence(timeout: 20), "A like made elsewhere never showed without a refresh"); shot("live-like")

        _ = try o.call("DELETE", "/rest/v1/aside_likes?aside_id=eq.\(id)&user_id=eq.\(o.me)")
        XCTAssert(card(words).buttons["Like"].waitForExistence(timeout: 20), "A like taken back elsewhere still showed"); shot("live-unlike")

        _ = try o.call("DELETE", "/rest/v1/asides?id=eq.\(id)")
        XCTAssert(card(words).waitForNonExistence(timeout: 20), "A post deleted elsewhere stayed in the feed"); shot("live-deleted")
    }

    /// A screen that slid in (a conversation, Notifications) goes back with a swipe that starts a thumb's width in from the
    /// left edge, not only on the edge itself (as in Messages).
    func testSwipeBack() throws {
        try signedIn()
        let bell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notifications'")).firstMatch
        XCTAssert(bell.waitForExistence(timeout: 20), "No notifications bell"); bell.tap()
        let page = app.buttons["Read all"]
        XCTAssert(page.waitForExistence(timeout: 10), "Notifications didn't open"); pause(1); shot("slid-in")
        let w = app.frame.width
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: app.frame.height * 0.55))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: w * 0.7, dy: 0)))
        XCTAssert(page.waitForNonExistence(timeout: 5), "Swiping right from near the left edge didn't go back"); shot("swiped-back")
        XCTAssert(dock.waitForExistence(timeout: 5), "Back from Notifications didn't show the feed")
    }

    /// Quote in a post opens the app's writer with the quoted post under the words; the new post shows it.
    func testQuote() throws {
        try signedIn()
        let words = mark("quoted")
        write(words)
        XCTAssert(card(words).waitForExistence(timeout: 30), "The post to quote never appeared")
        card(words).buttons["More for this post"].tap()
        let q = app.buttons["Quote in a post"]
        XCTAssert(q.waitForExistence(timeout: 5), "No Quote in a post in the menu"); q.tap()
        let shown = app.descendants(matching: .any).matching(identifier: "compose-quoted").firstMatch
        XCTAssert(shown.waitForExistence(timeout: 15), "The writer didn't show the quoted post"); shot("quoting")
        XCTAssert(shown.label.contains(words), "The writer shows a different post as the quote: \(shown.label)")
        let comment = mark("comment")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        if app.keyboards.count == 0 { field.tap(); pause(0.5) }
        app.typeText(comment); pause(0.8)
        app.buttons["compose-send"].tap()
        let both = app.descendants(matching: .any).matching(identifier: "post-card")
            .containing(NSPredicate(format: "label CONTAINS %@", comment)).containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssert(both.waitForExistence(timeout: 30), "The new post doesn't show the quoted post"); shot("quoted")
        deletePost(comment); settle()
        deletePost(words); settle()
    }

    /// Cancel → Save draft keeps the writing in Settings › Drafts; it opens in the app's writer, posts, and leaves Drafts.
    func testDraft() throws {
        try signedIn()
        let words = mark("draft")
        dock.tap()
        XCTAssert(app.buttons["compose-send"].waitForExistence(timeout: 10), "The writer didn't open")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        if app.keyboards.count == 0 { field.tap(); pause(0.5) }
        app.typeText(words); pause(1)
        app.buttons["Cancel"].firstMatch.tap()
        let keep = app.buttons["Save draft"]
        XCTAssert(keep.waitForExistence(timeout: 5), "Cancel didn't offer Save draft"); keep.tap()
        XCTAssert(app.buttons["compose-send"].waitForNonExistence(timeout: 10), "The writer didn't close after Save draft")
        pause(3)

        app.buttons["Settings"].firstMatch.tap(); pause(2)
        let drafts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Drafts and scheduled'")).firstMatch
        scrollTo(drafts)
        XCTAssert(drafts.waitForExistence(timeout: 10), "No Drafts and scheduled in Settings")
        drafts.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssert(row.waitForExistence(timeout: 15), "The saved draft isn't in Drafts"); shot("drafts")
        row.tap()
        let kinds = "(elementType == \(XCUIElement.ElementType.textView.rawValue) OR elementType == \(XCUIElement.ElementType.textField.rawValue))"
        let filled = app.descendants(matching: .any).matching(NSPredicate(format: kinds + " AND value CONTAINS %@", words)).firstMatch
        XCTAssert(filled.waitForExistence(timeout: 20), "The draft didn't open in the app's writer with its words"); shot("draft-opened")
        let send = app.buttons["compose-send"]
        XCTAssert(send.isEnabled, "Post stayed greyed out on an opened draft")
        send.tap()
        XCTAssert(send.waitForNonExistence(timeout: 30), "The writer didn't close after posting the draft")
        pause(3)
        scrollTo(drafts); drafts.tap(); pause(3)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists, "The posted draft is still listed in Drafts")
        app.swipeDown(velocity: .fast); pause(1)
        app.buttons["Feed"].firstMatch.tap(); pause(1); refreshFeed()
        XCTAssert(card(words).waitForExistence(timeout: 25), "The posted draft never appeared in the feed"); shot("draft-posted")
        deletePost(words); settle()
    }

    /// Who can reply changes only when a choice is picked: the menu row opens the choices and changes nothing by itself.
    func testReplyChoice() throws {
        try signedIn()
        let words = mark("replies")
        write(words)
        XCTAssert(card(words).waitForExistence(timeout: 30), "The new post never appeared")
        let reply = { self.card(words).buttons["Reply"] }
        XCTAssert(reply().isEnabled, "A new post started with replies off")

        card(words).buttons["More for this post"].tap()
        let row = app.buttons["who-can-reply"]
        XCTAssert(row.waitForExistence(timeout: 5), "No Who can reply in my post's menu"); row.tap()
        let none = app.buttons["reply-none"]
        XCTAssert(none.waitForExistence(timeout: 5), "Who can reply didn't show the choices"); shot("reply-choices")
        XCTAssert(app.buttons["reply-everyone"].exists, "Who can reply didn't show Everyone")
        none.tap(); pause(2)
        XCTAssertFalse(reply().isEnabled, "Choosing No one didn't turn replies off")
        refreshFeed()
        XCTAssertFalse(card(words).buttons["Reply"].isEnabled, "Replies came back on after a refresh")

        // opening the choices and backing out changes nothing
        card(words).buttons["More for this post"].tap()
        XCTAssert(app.buttons["who-can-reply"].waitForExistence(timeout: 5)); app.buttons["who-can-reply"].tap()
        XCTAssert(app.buttons["reply-everyone"].waitForExistence(timeout: 5)); app.swipeDown(velocity: .fast); pause(2)
        refreshFeed()
        XCTAssertFalse(card(words).buttons["Reply"].isEnabled, "Only looking at the choices changed who can reply")

        card(words).buttons["More for this post"].tap()
        XCTAssert(app.buttons["who-can-reply"].waitForExistence(timeout: 5)); app.buttons["who-can-reply"].tap()
        XCTAssert(app.buttons["reply-everyone"].waitForExistence(timeout: 5)); app.buttons["reply-everyone"].tap(); pause(2)
        refreshFeed()
        XCTAssert(card(words).buttons["Reply"].isEnabled, "Choosing Everyone didn't turn replies back on"); shot("replies-on")

        // the writer's reply button asks too, and a new post starts at Anyone again
        dock.tap()
        let pol = app.buttons["compose-policy"]
        XCTAssert(pol.waitForExistence(timeout: 10), "The writer has no reply button")
        XCTAssert(pol.label.hasPrefix("Anyone"), "A new post didn't start at Anyone can reply: \(pol.label)")
        pol.tap()
        let off = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'No one'")).firstMatch
        XCTAssert(off.waitForExistence(timeout: 5), "The writer's reply button didn't ask"); off.tap(); pause(0.8)
        XCTAssert(pol.label.hasPrefix("No one"), "Picking No one in the writer didn't take")
        app.buttons["Cancel"].firstMatch.tap(); pause(1)
        if app.buttons["compose-send"].exists { app.buttons["Cancel"].firstMatch.tap(); pause(1) }
        dock.tap()
        XCTAssert(app.buttons["compose-policy"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["compose-policy"].label.hasPrefix("Anyone"), "The writer remembered No one from the post before")
        app.buttons["Cancel"].firstMatch.tap(); pause(1)

        deletePost(words); settle()
    }

    /// Quick taps on the heart end where the last one left it, on screen and on the server.
    func testQuickTaps() throws {
        try signedIn()
        let words = mark("taps")
        write(words)
        XCTAssert(card(words).waitForExistence(timeout: 30), "The new post never appeared")
        let heart = { self.card(words).buttons.matching(NSPredicate(format: "label == 'Like' OR label == 'Liked'")).firstMatch }
        heart().tap(); heart().tap(); pause(4)
        XCTAssertEqual(likeState(words), "Like", "Two quick taps didn't end un-liked")
        refreshFeed(); pause(1)
        XCTAssertEqual(likeState(words), "Like", "After two quick taps the server kept a like")
        heart().tap(); heart().tap(); heart().tap(); pause(4)
        XCTAssertEqual(likeState(words), "Liked", "Three quick taps didn't end liked")
        refreshFeed(); pause(1)
        XCTAssertEqual(likeState(words), "Liked", "After three quick taps the server lost the like")
        let save = { self.card(words).buttons.matching(NSPredicate(format: "label == 'Save' OR label == 'Saved'")).firstMatch }
        save().tap(); save().tap(); pause(4); refreshFeed(); pause(1)
        XCTAssertEqual(save().label, "Save", "After two quick taps the post stayed saved")
        deletePost(words); settle()
    }

    /// A post card shows the date and time (not "5h") and no category; the buttons sit together at the left in Threads'
    /// order; a photo keeps its shape, at most 420 pt tall, and opens full screen when tapped and closes again.
    func testPostLooks() throws {
        try signedIn()
        let words = mark("looks")
        write(words)
        let c = card(words)
        XCTAssert(c.waitForExistence(timeout: 30), "The new post never appeared")
        XCTAssert(c.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Today, '")).firstMatch.exists, "The new post doesn't say Today and the time")
        XCTAssertFalse(c.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Reflection' OR label MATCHES '^(now|[0-9]+[mhd])( ·.*)?$'")).firstMatch.exists, "The post still shows a category or a short time")
        let like = c.buttons.matching(NSPredicate(format: "label == 'Like' OR label == 'Liked'")).firstMatch, share = c.buttons["Share"].firstMatch
        XCTAssert(like.exists && share.exists, "The post's buttons are missing")
        let reply = c.buttons["Reply"].firstMatch
        XCTAssert(like.frame.minX < reply.frame.minX && reply.frame.minX < share.frame.minX, "The buttons aren't in the order heart, reply, …, share")
        // together at the left under the post (Joshua, Dec 22, after one build with them spread across it)
        XCTAssertLessThan(share.frame.maxX - c.frame.minX, c.frame.width * 0.75, "The post's buttons aren't together at the left: Share ends at \(share.frame.maxX) in \(c.frame)")
        XCTAssertLessThan(share.frame.minX - like.frame.maxX, 200, "The post's buttons are spread out: \(like.frame) … \(share.frame)")
        XCTAssertGreaterThanOrEqual(like.frame.height, 34, "The heart's button is too small: \(like.frame)")
        XCTAssertLessThan(abs(like.frame.width - like.frame.height), 3, "The heart isn't in its own circle: \(like.frame)")
        // the paper airplane: between the bookmark and Share; it opens Send in chat (the test member has no chat key,
        // so the sheet says how to set one up; nothing is sent)
        let plane = c.buttons["post-send"].firstMatch, save = c.buttons.matching(NSPredicate(format: "label == 'Save' OR label == 'Saved'")).firstMatch
        XCTAssert(plane.exists, "The post has no paper airplane")
        XCTAssert(save.frame.minX < plane.frame.minX && plane.frame.minX < share.frame.minX, "The paper airplane isn't between the bookmark and Share")
        // the bookmark widens into a pill once it has a number (Dec 31): the test member's own save shows "1"
        save.tap()
        let saved = c.buttons["Saved"].firstMatch
        XCTAssert(saved.waitForExistence(timeout: 10), "Saving the post didn't show it saved"); pause(1)
        XCTAssertGreaterThan(saved.frame.width, saved.frame.height + 6, "The bookmark shows no number after a save: \(saved.frame)")
        saved.tap(); pause(2)
        XCTAssert(c.buttons["Save"].firstMatch.waitForExistence(timeout: 10), "Taking the save back didn't show")
        plane.tap()
        let cancel = app.buttons["send-cancel"]
        XCTAssert(cancel.waitForExistence(timeout: 10), "The paper airplane didn't open Send in chat"); pause(1); shot("send-sheet")
        cancel.tap(); XCTAssert(cancel.waitForNonExistence(timeout: 5), "Send in chat didn't close"); pause(1)
        shot("post-looks")
        // a reply shows the same date and time as a post ("Today, 3:21 PM"), never "5h"
        let o = try Outside.signIn()
        let q = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? words
        let pid = ((try o.call("GET", "/rest/v1/asides?user_id=eq.\(o.me)&body=ilike.*\(q)*&select=id&limit=1") as? [[String: Any]])?.first?["id"] as? String) ?? ""
        XCTAssertFalse(pid.isEmpty, "The test couldn't find its post to reply to")
        let made = try o.call("POST", "/rest/v1/comments?select=id", ["aside_id": pid, "user_id": o.me, "body": "reply " + words]) as? [[String: Any]]
        let cid = made?.first?["id"] as? String ?? ""
        defer { if !cid.isEmpty { _ = try? o.call("DELETE", "/rest/v1/comments?id=eq.\(cid)") } }
        c.buttons["Reply"].firstMatch.tap()
        let when = app.staticTexts["reply-time"].firstMatch
        XCTAssert(when.waitForExistence(timeout: 20), "The reply shows no time")
        XCTAssert(when.label.hasPrefix("Today, "), "The reply doesn't say Today and the time: \(when.label.count) characters"); shot("reply-time")
        // deleting through the app is checked elsewhere; here the post goes directly, and the app starts again on the feed
        if !cid.isEmpty { _ = try? o.call("DELETE", "/rest/v1/comments?id=eq.\(cid)") }
        _ = try? o.call("DELETE", "/rest/v1/asides?id=eq.\(pid)")
        app.terminate(); app.launch()
        XCTAssert(app.descendants(matching: .any).matching(identifier: "post-card").firstMatch.waitForExistence(timeout: 30), "The feed didn't come back")
        pause(1)
        var photo = app.descendants(matching: .any).matching(identifier: "post-photo").firstMatch
        for _ in 0..<8 where !(photo.exists && photo.isHittable) { app.swipeUp(velocity: .slow); pause(0.8); photo = app.descendants(matching: .any).matching(identifier: "post-photo").firstMatch }
        guard photo.exists && photo.isHittable else { print("TREE[post-looks] no photo post near the top of the feed; the thumbnail wasn't checked"); return }
        let w = app.windows.firstMatch.frame.width
        XCTAssertLessThanOrEqual(photo.frame.height, 421, "The photo is taller than 420 pt: \(photo.frame)")
        XCTAssertGreaterThan(photo.frame.width, w * 0.4, "The photo is too small: \(photo.frame.width) of \(w)")
        photo.tap()
        let x = app.buttons["✕"].firstMatch
        XCTAssert(x.waitForExistence(timeout: 5), "Tapping the photo didn't open it full screen"); pause(1); shot("photo-open")
        x.tap()
        XCTAssert(x.waitForNonExistence(timeout: 5), "The full-screen photo didn't close")
        // Share under a post opens the phone's share sheet and never the post's menu, which holds Delete
        // (Joshua lost a post on Dec 22: Share used to open that menu).
        if share.exists, share.isHittable {
            share.tap(); pause(2)
            XCTAssertFalse(app.staticTexts["Pin for a week"].exists || app.buttons["Pin for a week"].exists || app.staticTexts["Delete"].exists || app.buttons["Delete"].exists,
                           "Share opened the post's menu (with Delete) instead of the share sheet")
            let close = app.buttons["Close"].firstMatch
            if close.waitForExistence(timeout: 5) { close.tap() } else { app.swipeDown(velocity: .fast) }
        }
    }

    /// The chat looks and behaves like Messages: a search field on the list; in a chat, the send arrow appears inside
    /// the text field only once something is typed, and goes again when it is cleared. Nothing is ever sent.
    func testChatLooks() throws {
        try signedIn()
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chat'")).firstMatch
        XCTAssert(chat.waitForExistence(timeout: 10), "No way into Chat"); chat.tap()
        let rowEl = app.buttons["chat-row"].firstMatch
        let search = app.textFields["chat-search"]
        _ = rowEl.waitForExistence(timeout: 20)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "skeleton").firstMatch.exists, "The chat list's loading skeleton stayed")
        guard search.exists || rowEl.exists else { print("TREE[chat] the test member's chat isn't set up; only the list was checked"); tree("chat-list"); return }
        XCTAssert(search.exists, "The chat list has no search field"); shot("chat-list")
        guard rowEl.exists else { return }
        rowEl.tap()
        let field = app.descendants(matching: .any).matching(identifier: "chat-field").firstMatch
        XCTAssert(field.waitForExistence(timeout: 20), "The chat has no message field")
        XCTAssertFalse(app.buttons["chat-send"].exists, "The send arrow shows with nothing typed")
        field.tap(); field.typeText("hello"); pause(0.6)
        let send = app.buttons["chat-send"]
        XCTAssert(send.waitForExistence(timeout: 3), "Typing didn't bring up the send arrow"); shot("chat-typing")
        let box = app.descendants(matching: .any).matching(identifier: "chat-field-box").firstMatch
        if box.exists { XCTAssert(box.frame.insetBy(dx: -2, dy: -2).contains(send.frame), "The send arrow isn't inside the text field: \(send.frame) vs \(box.frame)") }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6)); pause(0.6)
        XCTAssertFalse(send.exists, "The send arrow stayed after clearing the text")
        XCTAssert(app.buttons["chat-details"].exists, "The chat's top bar has no name to open its details")
        XCTAssertFalse(app.buttons["chat-shared"].exists || app.buttons["chat-members"].exists, "The chat's top bar still has extra buttons that open the same details")
        let plus = app.buttons["Add a photo, file or poll"].firstMatch
        if plus.exists { XCTAssertGreaterThanOrEqual(plus.frame.width, 37, "The + is still small: \(plus.frame)") }
    }
}
