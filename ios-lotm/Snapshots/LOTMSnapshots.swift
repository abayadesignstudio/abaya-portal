import XCTest
import SwiftUI
import SnapshotTesting
@testable import LifeOfTheMind

/// Pictures of the app's screens, kept in the repository (Snapshots/__Snapshots__) and compared on every build:
/// a screen that changes by a pixel more than the tolerance fails the build until its new picture is recorded
/// (Actions › "LOTM: record the screen pictures").
///
/// The repository is public, so every name and word drawn here is made up. Nothing is read from the club's data,
/// and nothing here loads a picture from the network.
@MainActor final class LOTMSnapshots: XCTestCase {
    private var feed: FeedModel!
    private var web: WebModel!
    private let at = Date(timeIntervalSince1970: 1_584_216_300)      // 14 March 2020: a past year, so the date always reads the same

    override func setUp() async throws {
        NSTimeZone.default = TimeZone(identifier: "America/Chicago")!
        UserDefaults.standard.set(true, forKey: "lotmStill")          // the shimmer and the header hold still
        feed = FeedModel(only: "snapshot")                            // "only" keeps the saved feed of whoever is signed in out of it
        feed.posts = []
        feed.people = [
            "a": Person(name: "Anselm Reader", avatar: nil, username: "anselm"),
            "b": Person(name: "Beatrice Page", avatar: nil),
        ]
        web = WebModel()
    }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "lotmStill") }

    private func post(_ id: String, by: String = "a", title: String = "", body: String, article: Bool = false, likes: Int = 0, liked: Bool = false,
                      replies: Int = 0, saved: Bool = false, edited: Bool = false) -> FPost {
        FPost(id: id, userId: by, title: title, subtitle: "", body: body, kind: article ? "article" : "note", created: at, edited: edited, publishAt: nil,
              photos: [], link: nil, article: article, audio: false, likes: likes, liked: liked, replies: replies, saved: saved, canReply: true, continuations: 0,
              quoteId: nil, quoteUser: nil, quoteText: nil, poll: nil, book: nil)
    }

    /// One picture of a view on the app's paper, at an iPhone's or an iPad's width.
    private func picture<V: View>(_ v: V, named: String, width: CGFloat = 390, height: CGFloat = 844, type: ContentSizeCategory = .large, keyWindow: Bool = true,
                                             file: StaticString = #filePath, test: String = #function, line: UInt = #line) {
        let framed = v.frame(width: width, height: height, alignment: .top).background(T.paper).environment(\.sizeCategory, type).preferredColorScheme(.dark)
        assertSnapshot(of: framed, as: .image(drawHierarchyInKeyWindow: keyWindow /* true, as the screen draws: the other renderer adds marks that are not in the app */, precision: 0.99, perceptualPrecision: 0.97, layout: .fixed(width: width, height: height),
                                              traits: UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(displayScale: 2)])),
                       named: named, file: file, testName: test, line: line)
    }

    func testSignIn() { picture(SignInScreen(), named: "phone") }
    func testWaiting() { picture(WaitingScreen(), named: "phone") }
    func testUpdateWall() { picture(UpdateWall(), named: "phone") }

    private var cards: some View {
        var withBook = post("2", by: "b", title: "On leisure", body: "Leisure is not idleness. It is the stillness in which a thing can be received.\n\n“The soul of leisure lies in celebration.”",
                            likes: 3, liked: true, replies: 2, saved: true, edited: true)
        withBook.book = FBook(title: "A Made-Up Book of Essays", author: "N. O. Body", cover: nil, id: nil)
        withBook.tags = ["leisure"]
        var withPoll = post("3", body: "Which shall we read next?")
        withPoll.poll = FPoll(id: "p", options: ["The long one", "The short one"], closes: at, votes: ["x": 0, "y": 0, "z": 1])
        var quoting = post("4", by: "b", body: "Well said.")
        quoting.quoteId = "1"; quoting.quoteUser = "a"; quoting.quoteText = "A plain note of two sentences. It runs the full width of its card."
        return VStack(spacing: 0) {
            PostCard(p: post("1", body: "A plain note of two sentences. It runs the full width of its card.", likes: 1), m: feed, web: web) {}
            PostCard(p: withBook, m: feed, web: web) {}
            PostCard(p: withPoll, m: feed, web: web) {}
            PostCard(p: quoting, m: feed, web: web) {}
        }
        .padding(.top, 10)
    }
    func testPostCards() {
        picture(cards, named: "phone", height: 1500)
        picture(cards, named: "ipad", width: 820, height: 1300)
        // A large-type picture was dropped on Dec 21: the app's type is a fixed size and does not follow the phone's
        // Larger Text setting, so it was the same picture. Add one back (type: .accessibilityLarge) if that changes.
    }
    func testArticleCard() {
        let a = post("5", title: "An article with a title that runs on to a second line of the card", body: String(repeating: "Words of the article. ", count: 120), article: true, likes: 12, replies: 4)
        picture(PostCard(p: a, m: feed, web: web) {}.padding(.top, 10), named: "phone", height: 420)
    }
    func testLoading() {
        picture(VStack(spacing: 0) { PostSkeleton(); PostSkeleton(lines: [1, 0.7]); ListSkeleton(rows: 3) }.padding(.top, 10), named: "phone", height: 620)
    }
    func testSmallParts() {
        let parts = VStack(alignment: .leading, spacing: 18) {
            Stars(value: 3.5, size: 20)
            Seg(options: ["Mine", "Notes", "Club"], value: .constant("Notes"))
            HStack(spacing: 12) { Face(name: "Anselm Reader", url: nil); Face(name: "Beatrice Page", url: nil, s: 36); Face(name: "", url: nil, s: 28) }
            Wordmark()
        }
        .padding(20)
        picture(parts, named: "phone", height: 320)
    }

    // MARK: the post writer's editor (RichField)

    private let written = "Plain words to begin.\n▎ A quoted passage long enough to run on to a second and a third line of the box, so its rule can be seen beside every line.\n▎ A second quoted paragraph.\nWords between.\n• First item\n• Second item\n1. One\n2. Two\nClosing words #topic"

    /// Words with marks go into the editor and come back the same.
    func testEditorKeepsTheWords() {
        XCTAssertEqual(RichProbe(written).marked, written)
        XCTAssertEqual(RichProbe("One line").marked, "One line")
        XCTAssertEqual(RichProbe("Above\n\nBelow").marked, "Above\n\nBelow", "A blank line between paragraphs was lost or doubled")
        // a bullet or number typed tight against its words by the old box is read as a list item
        XCTAssertEqual(RichProbe("•glued").marked, "• glued")
    }
    /// What Return, Delete and the tools do, written to the log as PROBE lines (and held to what was agreed).
    func testEditorTyping() {
        func say(_ name: String, _ p: RichProbe) -> String { let m = p.marked; print("PROBE[\(name)] \(m.debugDescription)"); return m }
        let q = RichProbe().type("Intro\n").quote().type("First\n").type("Still\n")
        XCTAssertEqual(say("quote carries", q), "Intro\n▎ First\n▎ Still")
        q.type("\n")
        XCTAssertEqual(say("return ends quote", q), "Intro\n▎ First\n▎ Still")
        q.type("After")
        XCTAssertEqual(say("words after quote", q), "Intro\n▎ First\n▎ Still\nAfter")
        let b = RichProbe().bullets().type("one\n").type("two")
        XCTAssertEqual(say("bullets carry", b), "• one\n• two")
        b.home().delete()
        XCTAssertEqual(say("delete at an item's start", b), "• one\ntwo", "Delete at the start of an item should take its bullet away whole")
        let n = RichProbe().numbers().type("a\n").type("b\n").type("\n").type("c")
        XCTAssertEqual(say("numbers end on empty", n), "1. a\n2. b\nc")
        XCTAssertEqual(say("only a bullet", RichProbe().bullets()), "")
    }
    func testEditorLooks() {
        // A text view of this kind draws its words in tiles, a moment after it is shown: the picture is taken by the
        // renderer that draws them at once (not the key-window one the other pictures use).
        let probe = RichProbe(written)
        probe.asView.backgroundColor = UIColor(T.paper)
        let dark = UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(displayScale: 2)])
        assertSnapshot(of: probe.asView, as: .image(drawHierarchyInKeyWindow: false, precision: 0.99, perceptualPrecision: 0.97, size: CGSize(width: 358, height: 520), traits: dark), named: "bare")
        assertSnapshot(of: probe.asView, as: .wait(for: 1.5, on: .image(drawHierarchyInKeyWindow: true, precision: 0.99, perceptualPrecision: 0.97, size: CGSize(width: 358, height: 520), traits: dark)), named: "bare-waited")
        for kind in ["apple-newer", "apple-older", "aztec-scrolling"] {
            assertSnapshot(of: RichProbe.control(kind), as: .image(drawHierarchyInKeyWindow: false, precision: 0.99, perceptualPrecision: 0.97, size: CGSize(width: 340, height: 200), traits: dark), named: kind)
        }
        let box = RichField(text: .constant(written)).padding(16)
        picture(box, named: "phone", height: 560, keyWindow: false)
    }
}
