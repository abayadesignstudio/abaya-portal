import SwiftUI
import WebKit

// The native Feed and tab bar, drawn to the app's own design (its stylesheet, fonts and icons): the masthead, the
// story pills with their turning rings, the cards that drop from the top, the post cards and their pills, and the dock.
// Screens not yet native are the web app, shown in place; the web tells the app which screen it is on.

enum Tab: String { case feed, library, chat, people, settings
    var route: String { switch self { case .feed, .settings, .people, .chat, .library: "/native" } }
}

// MARK: - Shell

struct Shell: View {
    @ObservedObject var web: WebModel
    @StateObject private var feed = FeedModel()
    @StateObject private var library = LibraryModel()
    @State private var splash = true
    @ObservedObject private var session = Session.shared
    @ObservedObject private var books = BookOpener.shared
    /// The web's own tab screens; anything else it shows (a profile, the devotion, a web form) is a page over the app.
    private static let webTabs: Set<String> = ["/native", "/reading", "/people", "/settings", "/notebook/index", "/chat", "/loading", "/login", "/pending", ""]
    private var path: String { String(web.route.split(separator: "?", maxSplits: 1).first ?? "") }
    private var overlay: Bool { !Self.webTabs.contains(path) && !path.hasPrefix("/post/") }
    private var showWeb: Bool { overlay }
    private var W: CGFloat { UIScreen.main.bounds.width }
    /// Leaving, a page is gone at once; arriving, it fades up after a beat. Two pages never show through each other.
    private var page: AnyTransition { .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.08)), removal: .opacity.animation(.easeIn(duration: 0.07))) }

    var body: some View {
        // An iPad wide enough for it (on its side, or the large one upright) shows the Feed, the Notes and the Library
        // side by side in three equal panels, as the web does. The phone, and a narrow iPad window, keep one page.
        ZStack {
            // Signing in is the app's own screen. Nothing of the club is drawn (or reachable) until a member is in.
            if session.state == .signedOut { SignInScreen().transition(.opacity) }
            else if session.state == .signedIn && session.approved == false { WaitingScreen().transition(.opacity) }
            else {
                GeometryReader { geo in
                    content(wide: UIDevice.current.userInterfaceIdiom == .pad && geo.size.width >= 1000, width: geo.size.width)
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: session.state)
        .task {
            await Session.shared.start(web.view)
            // the checks open a book's page directly (-lotmOpenBook <id>)
            if let b = UserDefaults.standard.string(forKey: "lotmOpenBook") { try? await Task.sleep(nanoseconds: 1_500_000_000); BookOpener.shared.show(b) }
        }
        .sheet(item: $books.open) { b in
            BookScreen(id: b.id, openPost: { id in feed.open(id, false) }).presentationDetents([.large]).presentationBackground(T.paper)
        }
        // Signed in (or out): the feed and the chat start again as the member now signed in.
        .onChange(of: session.state) { old, new in
            if new == .signedIn && old != .signedIn { Task { await feed.load(); if chatOpen { await ChatSession.shared.start(web.view) } } }
            if new == .signedOut { feed.signedOut(); web.select(.feed) }
        }
    }
    private func content(wide: Bool, width: CGFloat) -> some View {
        let home = web.tab == .feed || (wide && web.tab == .library)
        return ZStack(alignment: .bottom) {
            T.paper.ignoresSafeArea()
            // The masthead stays put on every tab; only the page under it changes.
            VStack(spacing: 0) {
                if !overlay {
                    Mast(unread: feed.unread,
                         settings: { web.select(.settings) },
                         bell: { presentSlide(NotificationsScreen(feed: feed, web: web)) },
                         title: { if web.tab == .feed { feed.scrollTop += 1 } else { web.select(.feed) } }, wide: wide)
                }
                ZStack(alignment: .bottom) {
                    HStack(alignment: .top, spacing: 0) {
                        FeedScreen(m: feed, web: web).frame(width: wide ? (width - 2) / 3 : nil).clipShape(Rectangle().inset(by: wide ? 0 : -4000))   // the phone's page is left as it was
                        if wide {
                            T.rule.frame(width: 1).ignoresSafeArea(.container, edges: .bottom)
                            NotesPane(m: NotesModel.shared, feed: feed, web: web).frame(width: (width - 2) / 3).clipped()
                            T.rule.frame(width: 1).ignoresSafeArea(.container, edges: .bottom)
                            LibraryScreen(m: library, feed: feed, web: web, beside: true).frame(width: (width - 2) / 3).clipped()
                        }
                    }
                    .opacity(home ? 1 : 0).allowsHitTesting(home && !overlay)
                    .animation(home ? .easeOut(duration: 0.18).delay(0.08) : .easeIn(duration: 0.07), value: home)
                    if !wide && web.tab == .library { LibraryScreen(m: library, feed: feed, web: web).allowsHitTesting(!overlay).transition(page) }
                    if web.tab == .chat { Group { if chatOpen { ChatListScreen(s: ChatSession.shared, embedded: true) } else { ChatSoon() } }.allowsHitTesting(!overlay).transition(page) }
                    if web.tab == .people { DirectoryScreen(feed: feed, web: web).allowsHitTesting(!overlay).transition(page) }
                    if web.tab == .settings { SettingsScreen(feed: feed, web: web).allowsHitTesting(!overlay).transition(page) }
                    // The few screens still drawn by the web (the devotion, the article editor) come up over the app.
                    WebView(model: web).ignoresSafeArea()
                        .opacity(overlay ? 1 : 0).allowsHitTesting(overlay)
                }
            }
            if !overlay {
                // The bar keeps its place at the foot of the screen; the keyboard comes up over it.
                VStack(spacing: 0) { Spacer(minLength: 0); Dock(web: web, feed: feed, wide: wide) }
                    .ignoresSafeArea(.keyboard, edges: .bottom).transition(.opacity)
            }
            if let it = feed.detail { DropCard(it: it, m: feed, web: web).zIndex(5) }
            if splash { Splash { splash = false }.zIndex(10) }
        }
        .animation(.easeOut(duration: 0.2), value: web.tab)

        .animation(.easeOut(duration: 0.18), value: showWeb)
        .animation(.easeOut(duration: 0.18), value: overlay)
        .task { guard chatOpen else { return }; try? await Task.sleep(nanoseconds: 2_500_000_000); await ChatSession.shared.start(web.view) }   // so Chat opens already loaded
        .onAppear { web.feed = feed; Roster.web = web; feed.web = web.view; feed.open = { id, reply in web.openPost(id, people: feed.people, reply: reply) } }
        // Back from a web page (an edit, a profile) to the Feed: catch up quietly.
        .onChange(of: path) { old, new in if new == "/native" && old != "/native" { Task { await feed.load(quiet: true) } } }
    }
}

/// .dock — the floating bar: Feed, Library, Chat, Directory, Settings. The write button floats above it.
private struct Dock: View {
    @ObservedObject var web: WebModel
    @ObservedObject var feed: FeedModel
    var wide = false                // the Feed and the Library are on one page: one button for both
    @State private var chatCount = 0
    var body: some View {
        HStack(spacing: 0) {
            item(.feed, "feed", wide ? "Home" : "Feed")
            if !wide { item(.library, "reading", "Library") }
            Button { Haptic.tap(); web.composer.present(name: feed.myName, avatar: feed.myAvatar) } label: {
                GlyphView(n: "pencil", s: 23).foregroundStyle(T.paper).frame(width: 50, height: 50).background(Circle().fill(T.ink))
                    .shadow(color: Color(rgb: 0x0c0e08, 0.3), radius: 6, y: 3)
            }
            .buttonStyle(Press(scale: 0.92)).frame(maxWidth: .infinity).accessibilityLabel("Write a post")
            // the chat slides in over everything, like a post
            Button { Haptic.tap(); chatCount = 0; openChat(web) } label: {
                GlyphView(n: "chat", s: 27).foregroundStyle(web.tab == .chat ? T.ink : T.muted)
                    .overlay(alignment: .topTrailing) {
                        if chatCount > 0 {
                            Text(chatCount > 9 ? "9+" : "\(chatCount)").font(.sans(10, .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(Capsule().fill(T.like)).offset(x: 8, y: -6)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(Capsule().fill(web.tab == .chat ? Color(rgb: 0x0c0e08, 0.09) : .clear).padding(.horizontal, 2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Press(scale: 0.92)).frame(maxWidth: .infinity)
            .accessibilityLabel(chatCount > 0 ? "Chat, \(chatCount) unread" : "Chat")
            item(.people, "members", "Directory")
        }
        .padding(.horizontal, 10)
        .frame(width: min(372, UIScreen.main.bounds.width - 24), height: 66)
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .background(Capsule().fill(Color(rgb: 0x454934, 0.8)))
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        .overlay(Capsule().inset(by: 1).stroke(LinearGradient(colors: [.white.opacity(0.12), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
        .shadow(color: Color(rgb: 0x0c0e08, 0.18), radius: 15, y: 10)
        .padding(.bottom, 2)
        .environment(\.colorScheme, .dark)
        .task { while chatOpen, !Task.isCancelled { if !ChatListScreen.showing && web.tab != .chat { chatCount = await chatUnread(web: web.view) }; try? await Task.sleep(nanoseconds: 30_000_000_000) } }
    }
    private func item(_ t: Tab, _ icon: String, _ label: String) -> some View {
        let on = web.tab == t || (wide && t == .feed && web.tab == .library)
        return Button {
            Haptic.tap()
            if web.tab == .feed && t == .feed { feed.scrollTop += 1; return }
            web.select(t)
        } label: {
            GlyphView(n: icon, s: 27).foregroundStyle(on ? T.ink : T.muted)
                .frame(maxWidth: .infinity).frame(height: 58)
                .background(Capsule().fill(on ? Color(rgb: 0x0c0e08, 0.09) : .clear).padding(.horizontal, 2).padding(.vertical, 5))
                // the whole cell answers a tap, not only the lines of the icon
                .contentShape(Rectangle())
        }
        .buttonStyle(Press(scale: 0.92)).frame(maxWidth: .infinity)
        .accessibilityLabel(label)
        .animation(.easeOut(duration: 0.2), value: on)
    }
}

// MARK: - Masthead

/// The title: "Life of the Mind" in Garamond small capitals (capital L and M full height, the rest small), with
/// "of the" stacked between, laid out as the stylesheet's .wordmark: line-height 1, "of the" at 0.86, set 11 pt down.
struct Wordmark: View {
    var size: CGFloat = 40, of: CGFloat = 14, ofTop: CGFloat = 11, gap: CGFloat = 6
    var body: some View {
        HStack(alignment: .top, spacing: gap) {
            big("Life")
            VStack(spacing: 0) { small("of"); small("the") }.padding(.top, ofTop)
            big("Mind")
        }
        .foregroundStyle(T.cream)
        .fixedSize()
    }
    private func big(_ t: String) -> some View {
        Text(t).font(.serif(size, .semibold, exact: true).lowercaseSmallCaps()).tracking(size * 0.02).frame(height: size)
    }
    private func small(_ t: String) -> some View {
        Text(t).font(.serif(of, .semibold, exact: true).lowercaseSmallCaps()).tracking(of * 0.06).frame(height: of * 0.86)
    }
}

/// The opening title: on the olive ground it rises into place and fades in, holds, then the whole screen fades away
/// (the web app's #splash, same sizes and timing). Only when the app is opened.
struct Splash: View {
    @State private var markIn = false
    @State private var out = false
    let done: () -> Void
    var body: some View {
        ZStack {
            Color(rgb: 0x3b3e2a).ignoresSafeArea()
            Wordmark(size: UIScreen.main.bounds.width <= 360 ? 40 : 48, of: UIScreen.main.bounds.width <= 360 ? 14 : 16.8,
                     ofTop: UIScreen.main.bounds.width <= 360 ? 11 : 13.4, gap: 8)
                .opacity(markIn ? 1 : 0).offset(y: markIn ? 0 : 4)
        }
        .opacity(out ? 0 : 1)
        .allowsHitTesting(!out)
        .onAppear {
            withAnimation(.easeOut(duration: 0.8)) { markIn = true }                                  // .8s in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) { withAnimation(.easeInOut(duration: 0.7)) { out = true } }  // ~.9s held, .7s out
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { done() }
        }
    }
}

/// The seasonal header: a decoration at the top of the app for part of the year (leaves in autumn, a garland and candles
/// in winter). Administrators set the first and last day of each (Settings › Seasonal header); a season with no days
/// never shows. The calendar is kept on the phone between launches so the header is right from the first frame.
@MainActor final class Seasons: ObservableObject {
    static let shared = Seasons()
    struct Row: Equatable, Identifiable { var season: String; var from: String?; var to: String?; var id: String { season } }
    /// In the order they are listed for administrators; `ready` = its artwork exists.
    struct Kind: Identifiable { let id: String, name: String, what: String, ready: Bool }
    static let all: [Kind] = [
        Kind(id: "winter", name: "Winter", what: "A garland, a velvet bow and candles along the foot of the header", ready: true),
        Kind(id: "spring", name: "Spring", what: "Artwork not made yet", ready: false),
        Kind(id: "summer", name: "Summer", what: "Artwork not made yet", ready: false),
        Kind(id: "fall", name: "Fall", what: "Leaves drifting down behind the title", ready: true)]
    @Published private(set) var rows: [Row] = []
    private init() {
        if let d = UserDefaults.standard.array(forKey: "lotm.seasons") as? [[String: String]] { rows = d.map { Row(season: $0["season"] ?? "", from: $0["from"], to: $0["to"]) } }
    }
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)
    }
    /// The season whose header shows today (of two that overlap, the one that began later).
    var now: String? {
        let t = Self.day(Date())
        return rows.filter { r in
            guard Self.all.first(where: { $0.id == r.season })?.ready == true, let a = r.from, let b = r.to else { return false }
            return a <= t && t <= b
        }.sorted { ($0.from ?? "") > ($1.from ?? "") }.first?.season
    }
    func row(_ season: String) -> Row { rows.first { $0.season == season } ?? Row(season: season) }
    private func keep(_ r: [Row]) {
        rows = r
        UserDefaults.standard.set(r.map { x -> [String: String] in var d = ["season": x.season]; if let a = x.from { d["from"] = a }; if let b = x.to { d["to"] = b }; return d }, forKey: "lotm.seasons")
    }
    func load(_ db: Supa) async {
        guard let r = try? await db.rows("/rest/v1/header_seasons?select=season,starts_on,ends_on") else { return }
        keep(r.map { Row(season: $0["season"] as? String ?? "", from: $0["starts_on"] as? String, to: $0["ends_on"] as? String) })
    }
    func save(_ row: Row, db: Supa) async throws {
        let body: [String: Any] = ["season": row.season, "starts_on": row.from ?? NSNull(), "ends_on": row.to ?? NSNull(), "updated_by": db.a.me]
        try await db.req("POST", "/rest/v1/header_seasons", json: body, prefer: "resolution=merge-duplicates,return=minimal")
        keep(rows.filter { $0.season != row.season } + [row])
    }
}

/// Winter: an evergreen garland with berries and pinecones lies along the foot of the header, a velvet bow at its left
/// end, and brass candlesticks stand in it beside the title, their flames flickering. The greenery, bow and candles
/// are pictures (drawn once, the same as on the web); only the flames are drawn here, so they can move.
struct WinterMantel: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// at rest with Reduce Motion, and in the simulator checks (-lotmStill YES), which wait for the screen to be idle
    private var still: Bool { reduce || UserDefaults.standard.bool(forKey: "lotmStill") }
    @ObservedObject private var over = Overlays.shared
    @Environment(\.scenePhase) private var phase
    /// The room the garland needs under the title.
    static let foot: CGFloat = 20
    private struct Candle { let x: CGFloat; let tall: Bool; var height: CGFloat { tall ? 44.6 : 32.6 } }   // foot to wick
    /// The candles stand in the gaps beside the title: two a side, or one on a narrow phone.
    private static func candles(_ w: CGFloat) -> [Candle] {
        let l = max(80, w / 2 - 118), r = w - l
        var c = [Candle(x: l - 22, tall: true), Candle(x: r + 22, tall: true)]
        if w >= 388 { c += [Candle(x: l - 10, tall: false), Candle(x: r + 10, tall: false)] }
        return c
    }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, base = h - 13, cs = Self.candles(w)
            ZStack {
                ForEach(cs.indices, id: \.self) { i in
                    Image(cs[i].tall ? "winter-candle-tall" : "winter-candle-short").position(x: cs[i].x, y: base - 2 - 25)      // the picture is 50 tall, its foot at the bottom
                }
                Image("winter-garland").resizable(resizingMode: .tile).frame(width: w, height: 40).position(x: w / 2, y: h - 20)
                Image("winter-bow").position(x: 27, y: base + 4.5)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still || over.count > 0 || phase != .active)) { tl in
                    Canvas { g, _ in
                        let t = still ? 1.3 : tl.date.timeIntervalSinceReferenceDate
                        for (i, c) in cs.enumerated() { Self.flame(&g, x: c.x, y: base - 2 - c.height, t: t, i: i) }
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private static func flame(_ g: inout GraphicsContext, x: CGFloat, y: CGFloat, t: Double, i: Int) {
        let k = Double(i)
        let f = 0.86 + 0.14 * sin(t * 7.3 + k * 2.1) * sin(t * 3.1 + k) + 0.05 * sin(t * 17 + k * 5)
        let lean = CGFloat(sin(t * 2.3 + k * 1.7) * 0.7)
        let glow = Gradient(stops: [.init(color: Color(rgb: 0xffc46e, 0.34 * f), location: 0), .init(color: Color(rgb: 0xffaa50, 0.12 * f), location: 0.4), .init(color: Color(rgb: 0xffaa50, 0), location: 1)])
        g.fill(Path(ellipseIn: CGRect(x: x - 19, y: y - 22, width: 38, height: 38)), with: .radialGradient(glow, center: CGPoint(x: x, y: y - 3), startRadius: 0, endRadius: 19))
        let h = CGFloat(7.2 * f), w: CGFloat = 1.9
        var p = Path()
        p.move(to: CGPoint(x: x, y: y + 0.6))
        p.addCurve(to: CGPoint(x: x + lean, y: y - h), control1: CGPoint(x: x - w * 1.25, y: y - h * 0.25), control2: CGPoint(x: x - w * 0.7 + lean * 0.4, y: y - h * 0.7))
        p.addCurve(to: CGPoint(x: x, y: y + 0.6), control1: CGPoint(x: x + w * 0.7 + lean * 0.4, y: y - h * 0.7), control2: CGPoint(x: x + w * 1.25, y: y - h * 0.25))
        let fire = Gradient(stops: [.init(color: Color(rgb: 0xffb04a), location: 0), .init(color: Color(rgb: 0xffd98a), location: 0.35), .init(color: Color(rgb: 0xfff6d8), location: 1)])
        g.fill(p, with: .linearGradient(fire, startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: y - h)))
        g.fill(Path(ellipseIn: CGRect(x: x - 0.9, y: y - 1.7, width: 1.8, height: 2.2)), with: .color(Color(rgb: 0x6e8cff, 0.35)))
    }
}

/// Autumn: a few leaves drift down behind the title, now and then, and fall out of the bottom of the header.
/// Each of a handful of slots drops one leaf per cycle and then waits, so there are never many at once.
struct Leaves: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// at rest with Reduce Motion, and in the simulator checks (-lotmStill YES), which wait for the screen to be idle
    private var still: Bool { reduce || UserDefaults.standard.bool(forKey: "lotmStill") }
    @ObservedObject private var over = Overlays.shared
    @Environment(\.scenePhase) private var phase
    private static let colors: [Color] = ([0xc8782a, 0xa8521e, 0xd9a441, 0x8f3b1b, 0xb8862d] as [UInt32]).map { Color(rgb: $0) }
    private static func rnd(_ a: Int, _ b: Int, _ c: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: a &* 73856093 ^ b &* 19349663 ^ c &* 83492791) &+ 0x9E3779B97F4A7C15
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9; x = (x ^ (x >> 27)) &* 0x94D049BB133111EB; x ^= x >> 31
        return Double(x % 10_000) / 10_000
    }
    private static let leaf: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -1))
        p.addCurve(to: CGPoint(x: 0, y: 0.8), control1: CGPoint(x: 0.85, y: -0.55), control2: CGPoint(x: 0.7, y: 0.45))
        p.addCurve(to: CGPoint(x: 0, y: -1), control1: CGPoint(x: -0.7, y: 0.45), control2: CGPoint(x: -0.85, y: -0.55))
        p.move(to: CGPoint(x: -0.04, y: 0.75)); p.addLine(to: CGPoint(x: 0.04, y: 0.75)); p.addLine(to: CGPoint(x: 0.02, y: 1.15)); p.addLine(to: CGPoint(x: -0.02, y: 1.15)); p.closeSubpath()
        return p
    }()
    var body: some View {
        if still { EmptyView() } else {
            // the leaves rest while another screen covers them, or the app is in the background
            TimelineView(.animation(minimumInterval: 1 / 30, paused: over.count > 0 || phase != .active)) { tl in
                Canvas { g, size in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    for slot in 0..<12 {
                        let period = 8 + Self.rnd(slot, 1, 0) * 7, shifted = t + Self.rnd(slot, 2, 0) * period
                        let cycle = Int(shifted / period), at = shifted - Double(cycle) * period
                        let fall = 6.5 + Self.rnd(slot, cycle, 3) * 3
                        guard at < fall else { continue }                      // the rest of the cycle this slot is empty
                        let k = at / fall, r = 5 + Self.rnd(slot, cycle, 4) * 3.5
                        let x = (0.06 + Self.rnd(slot, cycle, 5) * 0.88) * size.width + sin(at * (0.9 + Self.rnd(slot, cycle, 6)) + Double(slot)) * 16 + k * (Self.rnd(slot, cycle, 7) - 0.5) * 50
                        let y = -r * 2 + k * (size.height + r * 4)
                        var c = g
                        c.translateBy(x: x, y: y)
                        c.rotate(by: .radians(sin(at * 1.3 + Double(slot) * 2) * 0.9 + Self.rnd(slot, cycle, 8) * 6.28))
                        c.scaleBy(x: r * (0.45 + 0.55 * abs(cos(at * 1.1 + Double(slot)))), y: r)      // turning over as it falls
                        c.opacity = 0.8
                        c.fill(Self.leaf, with: .color(Self.colors[Int(Self.rnd(slot, cycle, 9) * 5) % 5]))
                    }
                }
            }
            .allowsHitTesting(false).clipped()
        }
    }
}

/// .mast — search, the title, and the bell with its count, on the tan-to-olive gradient.
struct Mast: View {
    let unread: Int
    let settings: () -> Void, bell: () -> Void, title: () -> Void
    var wide = false
    @ObservedObject private var seasons = Seasons.shared
    var body: some View {
        let season = seasons.now
        HStack(spacing: 8) {
            ibtn("bell", bell).overlay(alignment: .topTrailing) { badge(unread) }.accessibilityLabel(unread > 0 ? "Notifications, \(unread) unread" : "Notifications")
            Wordmark().frame(maxWidth: .infinity).contentShape(Rectangle()).onTapGesture(perform: title)
            ibtn("settings", settings).accessibilityLabel("Settings")
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12 + (season == "winter" ? WinterMantel.foot : 0))
        .background {
            ZStack {
                LinearGradient(stops: [.init(color: T.tan, location: 0), .init(color: T.tan, location: 0.3), .init(color: T.paper, location: 1)], startPoint: .top, endPoint: .bottom)
                if season == "fall" { Leaves() } else if season == "winter" { WinterMantel() }
            }
            .ignoresSafeArea(edges: .top)
        }
    }
    @ViewBuilder private func badge(_ n: Int) -> some View {
        if n > 0 {
            Text(n > 9 ? "9+" : "\(n)").font(.sans(10, .bold)).foregroundStyle(.white)
                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(Capsule().fill(T.like)).offset(x: 4, y: -3)
        }
    }
    private func ibtn(_ icon: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); run() } label: {
            GlyphView(n: icon, s: 18).foregroundStyle(T.cream).frame(width: 36, height: 36).background(Circle().fill(Color(rgb: 0xf3eddf, 0.14)))
        }
        .buttonStyle(Press())
    }
}

// MARK: - Feed

struct FeedScreen: View {
    @ObservedObject var m: FeedModel
    @ObservedObject var web: WebModel
    @State private var acting: FPost?
    /// A post to edit once its menu has finished closing (the writer can't open over a sheet that is leaving).
    @State private var editAfter: String?
    /// A post to quote once its menu has finished closing.
    @State private var quoteAfter: FPost?
    @State private var reporting: FPost?
    @State private var reason = ""
    @State private var deleting: FPost?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: 0).id("top")
                        if !m.pins.isEmpty { StoryRow(m: m, web: web) }
                        if !m.loaded {
                            VStack(spacing: 0) { PostSkeleton(); PostSkeleton(lines: [1, 0.7]); PostSkeleton(lines: [0.95, 1, 0.8, 0.4]) }.shimmer().padding(.top, 6)
                        } else if let f = m.failed, m.posts.isEmpty {
                            Text(f).font(.sans(15)).foregroundStyle(T.muted).multilineTextAlignment(.center).padding(40)
                        } else if m.posts.isEmpty {
                            Text("Nothing here yet.").font(.serif(17)).foregroundStyle(T.muted).padding(40)
                        }
                        Color.clear.frame(height: 10)
                        ForEach(Array(m.posts.enumerated()), id: \.element.id) { _, p in
                            PostCard(p: p, m: m, web: web, more: { acting = p })
                                .onAppear { if p.id == m.posts.last?.id { Task { await m.more() } } }   // the last post in view: fetch the next page
                        }
                        if m.loaded && !m.ended && !m.posts.isEmpty {
                            // a spinner never comes to rest, and the simulator checks wait for the screen to be idle: under -lotmStill a still mark stands in
                            Group {
                                if UserDefaults.standard.bool(forKey: "lotmStill") { Circle().fill(T.muted.opacity(0.4)).frame(width: 8, height: 8) } else { ProgressView().tint(T.muted) }
                            }
                            .padding(20).task(id: m.rowLimit) { await m.more() }.accessibilityIdentifier("feed-more")
                        }
                        Color.clear.frame(height: 110)
                    }
                }
                .refreshable { await Task { await m.load() }.value }
                .onChange(of: m.scrollTop) { _, _ in withAnimation(.snappy) { proxy.scrollTo("top", anchor: .top) } }
            }
        }
        .background(T.paper.ignoresSafeArea())
        .overlay { if m.outdated { UpdateWall() } }
        .task { await m.load() }
        .sheet(item: $acting, onDismiss: {
            if let id = editAfter { editAfter = nil; web.composer.present(name: m.myName, avatar: m.myAvatar, edit: id) }
            if let q = quoteAfter { quoteAfter = nil; web.composer.present(name: m.myName, avatar: m.myAvatar, quoting: m.quoted(q)) }
        }) { p in
            PostActions(p: p, m: m, web: web, close: { acting = nil }, report: { acting = nil; reporting = p; reason = "" }, delete: { acting = nil; deleting = p },
                        edit: { editAfter = $0.id; acting = nil }, quote: { quoteAfter = $0; acting = nil })
                .presentationDetents([.medium, .large])
        }
        .alert("What is wrong with this post?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } })) {
            TextField("Sent to the administrators", text: $reason)
            Button("Cancel", role: .cancel) {}
            Button("Report") { if let p = reporting { Task { await m.report(p, reason) } } }
        }
        .confirmationDialog(deleting.map { "\($0.userId == m.me ? "Delete" : "Remove") \(m.author($0)) post \(m.opening($0))?" } ?? "Delete this post?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(deleting?.userId == m.me ? "Delete" : "Remove for everyone", role: .destructive) { if let p = deleting { Task { await m.delete(p, via: "feed: post menu > Delete > confirmed") } } }
        } message: { Text("You can undo for 10 seconds, and restore it from Settings › Recently deleted for 30 days.") }
        .modifier(FeedToast(m: m))
        .environment(\.openURL, OpenURLAction { url in openInApp(url); return .handled })
        .preferredColorScheme(.dark)
    }
}

// MARK: - Story pills ("Coming up and pinned")

private let seenKey = "lotm.seen2"
private func dayLine(_ d: Date?) -> String {
    guard let d else { return "" }
    return "\(d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(d.formatted(date: .omitted, time: .shortened).replacingOccurrences(of: ":00", with: ""))"
}

private struct StoryRow: View {
    @ObservedObject var m: FeedModel
    @ObservedObject var web: WebModel
    @State private var seen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(m.pins) { it in
                    Button {
                        Haptic.tap()
                        seen.insert(it.id); UserDefaults.standard.set(Array(seen.suffix(300)), forKey: seenKey)
                        if it.kind == .read, let s = it.slug { openDevotion(web, slug: s) } else { m.detail = it }
                    } label: { StoryPill(it: it, m: m, fresh: !seen.contains(it.id)) }
                    .buttonStyle(Press())
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        .padding(.vertical, 1)
        .overlay(alignment: .bottom) { T.rule.frame(height: 1) }
    }
}

/// The devotion's cover. A loose .jpg in the bundle is found only by its full name (Image("…") looks in asset catalogs).
private let adventCover: UIImage = Bundle.main.path(forResource: "advent-story", ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)) ?? UIImage()

private struct StoryPill: View {
    let it: FPin
    @ObservedObject var m: FeedModel
    let fresh: Bool
    private var ring: [Color] {
        switch it.kind {
        case .read: [Color(rgb: 0xb3203a), Color(rgb: 0xf2c46b), Color(rgb: 0x6b2a35), Color(rgb: 0xb3203a)]
        case .pin: [Color(rgb: 0xe08a98), Color(rgb: 0xd9b26a), Color(rgb: 0xa7b36e), Color(rgb: 0xe08a98)]
        default: [Color(rgb: 0xd9b26a), Color(rgb: 0xf1eedd), Color(rgb: 0xa7b36e), Color(rgb: 0xd9b26a)]
        }
    }
    private var caption: String {
        switch it.kind { case .read: it.title; case .study: it.title.isEmpty ? "Next study" : it.title; case .event: it.text; case .pin: m.people[it.by ?? ""]?.name.split(separator: " ").first.map(String.init) ?? "Pinned" }
    }
    private var line2: String {
        switch it.kind {
        case .read: Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .study: ["Next study", dayLine(it.when)].filter { !$0.isEmpty }.joined(separator: " · ")
        case .event: [dayLine(it.when), it.place?.components(separatedBy: ",").first ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case .pin: it.text
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            face.frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(caption).font(.serif(16, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                Text(line2).font(.sans(12)).foregroundStyle(T.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 4)
        .background(Capsule().fill(T.card))
        .padding(2)
        .frame(width: 236)
        .background {
            if fresh {
                // A new item wears a still halo until it has been opened.
                ZStack {
                    Capsule().fill(AngularGradient(colors: ring, center: .center)).padding(-3).blur(radius: 6).opacity(0.6)
                    Capsule().fill(AngularGradient(colors: ring, center: .center))
                }
            } else { Capsule().fill(T.rule) }
        }
    }
    @ViewBuilder private var face: some View {
        switch it.kind {
        case .pin: Face(m.people[it.by ?? ""], s: 48)
        case .read: Image(uiImage: adventCover).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(Circle())
        case .event where it.link != nil: LinkFace(url: it.link!, when: it.when)
        case .study where it.cover != nil:
            NetImage(url: it.cover) { $0.resizable().scaledToFill() } placeholder: { T.card }.frame(width: 48, height: 48).clipShape(Circle())
        default: DateBubble(when: it.when, study: it.kind == .study)
        }
    }
}

private struct DateBubble: View {
    let when: Date?, study: Bool
    var body: some View {
        VStack(spacing: 1) {
            Text(when.map { $0.formatted(.dateTime.weekday(.abbreviated)).uppercased() } ?? "").font(.sans(9, .bold)).tracking(0.5).foregroundStyle(study ? Color(rgb: 0xd9b26a) : T.muted)
            Text(when.map { $0.formatted(.dateTime.day()) } ?? "•").font(.serif(19, .semibold)).foregroundStyle(T.ink)
        }
        .frame(width: 48, height: 48).background(Circle().fill(study ? T.tan : T.card))
    }
}

/// An event's face: its link's picture, or the date.
private struct LinkFace: View {
    let url: URL, when: Date?
    @State private var image: URL?
    var body: some View {
        ZStack {
            if let image { NetImage(url: image) { $0.resizable().scaledToFill() } placeholder: { T.card }.frame(width: 48, height: 48).clipShape(Circle()) }
            else { DateBubble(when: when, study: false) }
        }
        .task { image = await LinkMeta.get(url)?.image }
    }
}

// MARK: - The card that drops from the top (study, event, pin)

private func band(_ x: CGFloat) -> CGFloat { (1 - 1 / (x * 0.55 / 220 + 1)) * 220 }   // pulled down, it stretches like a rubber band

private struct DropCard: View {
    let it: FPin
    @ObservedObject var m: FeedModel
    @ObservedObject var web: WebModel
    @State private var dy: CGFloat = 0
    @State private var shown = false
    @State private var rsvps: [String: String] = [:]
    @State private var hero: URL?
    @State private var fetched: FPost?

    /// A pinned post is shown whole, as the feed draws it (Joshua, Dec 22): the feed's own copy, so a like shows at once,
    /// or the post fetched when it is older than the feed has loaded. Until it is here, the words kept with the pin show.
    private var pinnedPost: FPost? {
        guard it.kind == .pin, let s = it.sourcePost else { return nil }
        return m.posts.first(where: { $0.id == s }) ?? fetched
    }
    private var kicker: String { it.kind == .study ? "Next study" : it.kind == .event ? "Coming up" : "Pinned" }
    private func close() { withAnimation(.easeIn(duration: 0.24)) { shown = false }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { m.detail = nil } }

    var body: some View {
        ZStack(alignment: .top) {
            Color(rgb: 0x0a0c06, 0.5).ignoresSafeArea().opacity(shown ? 1 : 0).onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack {
                    Text(kicker.uppercased()).font(.sans(11.5, .bold)).tracking(1.15).foregroundStyle(T.muted)
                    Spacer()
                    Button(action: close) { Text("✕").font(.sans(15)).foregroundStyle(T.ink).frame(width: 34, height: 34).hit44(34, 34).background(Circle().fill(Color(rgb: 0x0c0e08, 0.12))) }
                }
                .padding(.leading, 20).padding(.trailing, 10).padding(.top, 4)
                ScrollView {
                    content.padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 14)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: UIScreen.main.bounds.height * 0.6)
                Capsule().fill(Color(rgb: 0xf1eedd, 0.3)).frame(width: 40, height: 5).frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 16).contentShape(Rectangle())
            }
            .padding(.top, safeTop + 6)
            // the card reaches up past the top of the screen, so pulling it down never shows a gap above it
            .background(alignment: .bottom) { UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26).fill(T.card).padding(.top, -400) }
            .shadow(color: .black.opacity(0.45), radius: 22, y: 18)
            .frame(maxWidth: 640)
            .offset(y: shown ? dy : -UIScreen.main.bounds.height * 0.8)
            .gesture(DragGesture(minimumDistance: 4).onChanged { g in
                let raw = g.translation.height
                dy = raw < 0 ? raw : band(raw)                 // up follows the finger; down stretches
            }.onEnded { g in
                if g.translation.height < -60 || g.predictedEndTranslation.height < -160 { close() }
                else { withAnimation(Motion.settle) { dy = 0 } }
            })
        }
        .onAppear { withAnimation(Motion.settle) { shown = true } }
        .task { if it.kind == .pin, let s = it.sourcePost, pinnedPost == nil { fetched = await m.one(s) } }
        .task { await loadRsvps(); if it.kind == .event, let l = it.link { hero = await LinkMeta.get(l)?.image } }
    }
    private var safeTop: CGFloat { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }.first ?? 47 }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let hero { NetImage(url: hero) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x2a2d1d) }.frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 14)) }
            if let p = pinnedPost {
                // the card brings its own 10 pt of margin; here it lines up with the rest of the sheet
                PostCard(p: p, m: m, web: web, more: { close(); m.open(p.id, false) }).padding(.horizontal, -10).padding(.bottom, -10)
            }
            if pinnedPost == nil { HStack(alignment: .top, spacing: 14) {
                if it.kind == .study {
                    NetImage(url: it.cover) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x9c5463) }.frame(width: 70, height: 105).clipShape(RoundedRectangle(cornerRadius: 4)).shadow(color: .black.opacity(0.3), radius: 5, y: 4)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.kind == .pin ? (m.people[it.by ?? ""]?.name ?? "A member") : it.title).font(.serif(24, .semibold)).foregroundStyle(T.ink).fixedSize(horizontal: false, vertical: true)
                    if let a = it.author { Text("by \(a)").font(.serif(16, italic: true)).foregroundStyle(T.muted) }
                }
            } }
            if it.when != nil || it.place != nil {
                HStack(spacing: 12) {
                    if let d = it.when {
                        VStack(spacing: 0) {
                            Text(d.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.sans(10, .bold)).foregroundStyle(T.cream).frame(maxWidth: .infinity).padding(.vertical, 3).background(T.tan)
                            Text(d.formatted(.dateTime.day())).font(.serif(22, .semibold)).foregroundStyle(T.ink).padding(.top, 2).padding(.bottom, 4)
                        }
                        .frame(width: 50).background(T.paper).clipShape(RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(T.rule))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let d = it.when { Text("\(d.formatted(.dateTime.weekday(.wide).month(.wide).day())) · \(d.formatted(date: .omitted, time: .shortened))").font(.sans(15, .semibold)).foregroundStyle(T.ink) }
                        if let p = it.place {
                            Button { openInApp(it.placeURL ?? URL(string: "https://maps.apple.com/?q=" + (p.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))!) } label: {
                                Text("\(p) ↗").font(.sans(14)).foregroundStyle(T.muted).multilineTextAlignment(.leading)
                            }
                        }
                    }
                }
            }
            if pinnedPost == nil, let d = (it.kind == .pin ? Optional(it.text) : it.detail), !d.isEmpty {
                Text(linked(d)).font(.serif(17)).foregroundStyle(T.ink).lineSpacing(3).textSelection(.enabled)
            }
            if let n = it.notes, !n.isEmpty { Text(linked(n)).font(.serif(16)).foregroundStyle(T.muted).lineSpacing(3).textSelection(.enabled) }
            if it.kind == .study || it.kind == .event { EventFiles(type: it.rsvpType, id: it.id, auth: { await m.auth() }) }
            if it.rsvp { rsvpRow }
            FlowButtons(items: buttons)
        }
    }
    private var buttons: [(String, () -> Void)] {
        var b: [(String, () -> Void)] = []
        if let w = it.when, w > Date(), it.kind != .pin { b.append(("Add to calendar", { addToCalendar(w) })) }
        if let p = it.place, !p.isEmpty { b.append(("Directions", { openInApp(it.placeURL ?? URL(string: "https://maps.apple.com/?q=" + (p.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))!) })) }
        if let f = it.file { b.append(("Reading file", { openInApp(f) })) }
        if let l = it.link { b.append(("Details", { openInApp(l) })) }
        if let s = it.sourcePost, pinnedPost == nil { b.append(("Open the post", { close(); m.open(s, false) })) }
        return b
    }
    private func addToCalendar(_ w: Date) {
        lotmCalendar(title: it.kind == .study ? "Life of the Mind — \(it.title)" : it.title, start: w, place: it.place, uid: "\(it.rsvpType)-\(it.id)")
    }
    private var rsvpRow: some View {
        let going = rsvps.filter { $0.value == "yes" }.map(\.key), maybe = rsvps.filter { $0.value == "maybe" }.count, no = rsvps.filter { $0.value == "no" }.count
        let mine = rsvps[m.me]
        return HStack(spacing: 8) {
            HStack(spacing: -7) { ForEach(going.prefix(3), id: \.self) { Face(m.people[$0], s: 22).overlay(Circle().stroke(T.card, lineWidth: 2)) } }
            Text([going.isEmpty ? "No one yet" : "\(going.count) going", maybe > 0 ? "\(maybe) maybe" : nil, no > 0 ? "\(no) can’t" : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.sans(13)).foregroundStyle(T.muted).frame(maxWidth: .infinity, alignment: .leading)
            ForEach([("yes", "thumbup", Color(rgb: 0x2f6b45)), ("maybe", "question", Color(rgb: 0xa8863f)), ("no", "thumbdown", Color(rgb: 0x8f4a4f))], id: \.0) { v, icon, tone in
                Button { Task { await set(v) } } label: {
                    GlyphView(n: icon, s: 21, w: 1.9).foregroundStyle(mine == v ? .white : T.ink)
                        .frame(width: 40, height: 40).background(Circle().fill(mine == v ? tone : .clear)).overlay(Circle().stroke(mine == v ? .clear : T.softBd))
                }.buttonStyle(Press())
            }
        }
        .padding(.top, 14).overlay(alignment: .top) { T.rule.frame(height: 1) }
    }
    @MainActor private func loadRsvps() async {
        guard it.rsvp, let a = await m.auth() else { return }
        let rows = (try? await Supa(a: a).rows("/rest/v1/rsvps?target_type=eq.\(it.rsvpType)&target_id=eq.\(it.id)&select=user_id,going,maybe")) ?? []
        var out: [String: String] = [:]
        for r in rows { if let u = r["user_id"] as? String { out[u] = (r["going"] as? Bool ?? false) ? "yes" : (r["maybe"] as? Bool ?? false) ? "maybe" : "no" } }
        rsvps = out
    }
    @MainActor private func set(_ v: String) async {
        Haptic.tap(); rsvps[m.me] = v
        guard let a = await m.auth() else { return }
        _ = try? await Supa(a: a).req("POST", "/rest/v1/rsvps?on_conflict=target_type,target_id,user_id",
                                      json: ["target_type": it.rsvpType, "target_id": it.id, "user_id": a.me, "going": v == "yes", "maybe": v == "maybe", "updated_at": ISO8601DateFormatter().string(from: Date())],
                                      prefer: "resolution=merge-duplicates")
        await loadRsvps()
    }
}

/// Pills that wrap onto a second line when they don't fit (the card's buttons).
private struct FlowButtons: View {
    let items: [(String, () -> Void)]
    var body: some View {
        if !items.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, b in
                    Button(action: b.1) { Text(b.0) }.buttonStyle(PillStyle())
                }
            }
        }
    }
}

// MARK: - A post in the Feed (.postcard)

struct PostCard: View {
    let p: FPost
    @ObservedObject var m: FeedModel
    @ObservedObject var web: WebModel
    let more: () -> Void
    @State private var open = false
    @State private var sending = false
    private let z = T.z
    private var person: Person? { m.people[p.userId] }
    /// The date and time it was posted (no "5h", no category); a scheduled post says when it will go out.
    private var kindLine: String {
        if let s = p.publishAt { return "Scheduled · posts \(stamp(s))" }
        return "\(stamp(p.created))\(p.edited ? " · Edited" : "")"
    }
    var body: some View {
        // The header — face, name, kind and time — set off by a rule; the writing then runs the card's full width.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { openMember(p.userId, web) } label: { Face(person, s: 36) }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(person?.name ?? "Member").font(.sans(15, .bold)).foregroundStyle(T.ink).lineLimit(1).layoutPriority(1)
                        if let h = person?.handle { Text(h).font(.sans(13)).foregroundStyle(T.muted).lineLimit(1) }
                    }
                    Text(kindLine).font(.sans(13)).foregroundStyle(T.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: more) { Text("···").font(.sans(15, .bold)).tracking(1).foregroundStyle(T.muted).frame(width: 32, height: 28).hit44(32, 28) }.buttonStyle(.plain).accessibilityLabel("More for this post")
            }
            .padding(.bottom, 12)
            T.rule.frame(height: 1).padding(.horizontal, -16)
            VStack(alignment: .leading, spacing: 0) {
                if p.article { article } else { note }
            }
            .padding(.top, 12)
            actions.padding(.top, 12)
        }
        // Each post on its own card, with room inside it.
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 14)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .background(RoundedRectangle(cornerRadius: 20).fill(T.card))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(T.rule))
        .shadow(color: Color(rgb: 0x0c0e08, 0.14), radius: 5, y: 2)
        .padding(.horizontal, 10).padding(.bottom, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain).accessibilityIdentifier("post-card")
        // tapping a note opens it with its replies; an article opens on its own page
        .onTapGesture { if p.article { web.goTop("/post/\(p.id)?web=1") } else { m.open(p.id, false) } }
    }

    @ViewBuilder private var note: some View {
        if p.showTitle {
            Text(p.title).font(.serif(19, .bold)).foregroundStyle(T.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 2)
        }
        if !p.body.isEmpty && !(p.audio && p.body.trimmingCharacters(in: .whitespaces) == "Voice note") {
            // a note shows in full (posts are short); only articles are cut to a card
            // a post stored as written draws from that stored form; an older one from its words
            if let w = p.written, !w.isEmpty { Written(blocks: w, size: 18.5, leading: 1.3, weight: .medium) }
            else { Paras(text: p.body, size: 18.5, leading: 1.3, gap: 5, weight: .medium) }
        }
        if p.audio { Button { m.open(p.id, false) } label: { Label("Voice note", systemImage: "play.fill") }.buttonStyle(PillStyle()).padding(.top, 10) }
        PhotoRow(urls: p.photos).padding(.top, p.photos.isEmpty ? 0 : 14)
        if let b = p.book { Button { BookOpener.shared.show(b.id) } label: { BookCard(b: b) }.buttonStyle(Press(scale: 0.98)).padding(.top, 14).accessibilityIdentifier("post-book") }
        if let q = p.quoteId { QuoteEmbed(userId: p.quoteUser ?? "", text: p.quoteText ?? "", m: m).onTapGesture { m.open(q, false) }.padding(.top, 14) }
        if let poll = p.poll { PollView(poll: poll, me: m.me) { i in Task { await m.vote(p, i) } }.padding(.top, 14) }
        if let l = p.link { LinkCard(url: l).padding(.top, 14) }
        // topics already written into the words as #topic are not listed a second time beneath them
        let extra = p.tags.filter { !p.body.localizedCaseInsensitiveContains("#" + $0) }
        if !extra.isEmpty {
            HStack(spacing: 8) { ForEach(extra, id: \.self) { t in Button("#\(t)") { presentSlide(SearchScreen(feed: m, web: web, start: "#" + t)) }.font(.sans(13)).foregroundStyle(T.ticker) } }.padding(.top, 6)
        }
        if p.continuations > 0 {
            Button { m.open(p.id, false) } label: { Text("Show this thread").font(.sans(14)).foregroundStyle(T.muted) }.buttonStyle(.plain).padding(.top, 6)
        }
    }

    @ViewBuilder private var article: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let t = p.thumb { NetImage(url: t) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x626546) }.frame(height: 140).clipped() }
            else { Color(rgb: 0x626546).frame(height: 96) }
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).font(.serif(18 * z, .semibold)).foregroundStyle(T.ink)
                if !(p.subtitle.isEmpty && p.body.isEmpty) { Text(p.subtitle.isEmpty ? p.body : p.subtitle).font(.serif(14 * z)).foregroundStyle(T.sub).lineLimit(2) }
                Text("\(max(1, Int((Double(p.body.split(whereSeparator: \.isWhitespace).count) / 230).rounded()))) min read").font(.sans(12 * z)).foregroundStyle(T.muted).padding(.top, 3)
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(T.paper).clipShape(RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(T.rule))
        .padding(.top, 8)
    }

    // As Threads: heart, reply, bookmark, paper airplane, share together at the left under the post, each icon with its
    // count right after it. (Spread evenly across the post for one build, Dec 21; Joshua had them put back, Dec 22.)
    private var actions: some View {
        HStack(spacing: 8) {
            Button { Task { await m.like(p) } } label: {
                HStack(spacing: 4) { HeartIcon(liked: p.liked); if p.likes > 0 { Text("\(p.likes)") } }
            }
            .buttonStyle(ActionStyle(on: p.liked ? T.like : nil)).accessibilityLabel(p.liked ? "Liked" : "Like")
            Button { m.open(p.id, true) } label: { HStack(spacing: 4) { GlyphView(n: "reply", s: 18, w: 1.8); if p.replies > 0 { Text("\(p.replies)") } } }
                .buttonStyle(ActionStyle()).disabled(!p.canReply).opacity(p.canReply ? 1 : 0.45).accessibilityLabel("Reply")
            // the bookmark and the paper airplane widen into a pill once they have a number, as the heart and reply do
            // (Joshua, Dec 31): how many members saved it, how many times it was sent. Share never changes.
            Button { Task { await m.save(p) } } label: {
                HStack(spacing: 4) { GlyphView(n: "bookmark", s: 18, w: 1.8, fill: p.saved).symbolPop(p.saved); if (p.saves ?? 0) > 0 { Text("\(p.saves ?? 0)") } }
            }
            .buttonStyle(ActionStyle(on: p.saved ? T.ink : nil)).accessibilityLabel(p.saved ? "Saved" : "Save")
            Button { sending = true } label: {
                HStack(spacing: 4) { GlyphView(n: "send", s: 18, w: 1.8).offset(x: -1, y: 1); if (p.sends ?? 0) > 0 { Text("\(p.sends ?? 0)") } }   // the icon centred by eye, not by its box
            }
            .buttonStyle(ActionStyle()).accessibilityLabel("Send in chat").accessibilityIdentifier("post-send")
            // Share opens the phone's share sheet for the post's link and nothing else. (Until Dec 22 it opened the post's
            // menu, which holds Delete: Joshua lost a post that way.) The menu is the "…" at the top of the post only.
            ShareLink(item: URL(string: "https://lotmstudy.org/next/#/post/\(p.id)")!) { GlyphView(n: "share", s: 18, w: 1.8) }
                .buttonStyle(ActionStyle()).accessibilityLabel("Share")
            Spacer(minLength: 0)
        }
        .padding(.top, 2).padding(.bottom, -4)
        .sheet(isPresented: $sending) { SendPostSheet(post: CPostRef(p)).presentationDetents([.medium, .large]).presentationBackground(T.paper) }
    }
}

/// The heart and bookmark pop when they turn on (the app's like-pop), with a fading ring.
private struct Pop: ViewModifier {
    let on: Bool
    @State private var k = 0
    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: k) { v, s in v.scaleEffect(s) } keyframes: { _ in
                SpringKeyframe(1.35, duration: 0.18); SpringKeyframe(0.92, duration: 0.14); SpringKeyframe(1.0, duration: 0.18)
            }
            .overlay {
                Circle().stroke(T.like, lineWidth: 2).padding(-6)
                    .keyframeAnimator(initialValue: 0.0, trigger: k) { v, o in v.opacity(o).scaleEffect(0.6 + (1 - o) * 0.8) } keyframes: { _ in
                        LinearKeyframe(0.9, duration: 0.01); LinearKeyframe(0, duration: 0.5)
                    }
                    .opacity(k == 0 ? 0 : 1)
            }
            .onChange(of: on) { _, now in if now { k += 1 } }
    }
}
extension View { func symbolPop(_ on: Bool) -> some View { modifier(Pop(on: on)) } }

/// The heart under a post. Liked: it jumps. The like taken back: the red heart breaks in two along a jagged line and the
/// halves fall away, leaving the outline. Only the icon moves; its pill holds still. Still with Reduce Motion.
struct HeartIcon: View {
    let liked: Bool
    var s: CGFloat = 18
    @State private var jumped = 0
    @State private var broke = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    private struct Jump { var y: CGFloat = 0; var scale: CGFloat = 1 }
    private struct Break { var apart: CGFloat = 0; var opacity: Double = 0 }
    var body: some View {
        GlyphView(n: "heart", s: s, w: 1.8, fill: liked)
            .keyframeAnimator(initialValue: Jump(), trigger: jumped) { v, j in v.scaleEffect(j.scale).offset(y: j.y) } keyframes: { _ in
                KeyframeTrack(\.y) { SpringKeyframe(-10, duration: 0.16); SpringKeyframe(0, duration: 0.2); SpringKeyframe(-3, duration: 0.1); SpringKeyframe(0, duration: 0.14) }
                KeyframeTrack(\.scale) { SpringKeyframe(1.3, duration: 0.16); SpringKeyframe(0.94, duration: 0.2); SpringKeyframe(1, duration: 0.24) }
            }
            .overlay { half(left: true) }
            .overlay { half(left: false) }
            .onChange(of: liked) { _, now in
                guard !reduce else { return }
                if now { jumped += 1 } else { broke += 1 }
            }
    }
    private func half(left: Bool) -> some View {
        let d: CGFloat = left ? -1 : 1
        return GlyphView(n: "heart", s: s, w: 1.8, fill: true).foregroundStyle(T.like)
            .mask { HeartHalf(left: left) }
            .keyframeAnimator(initialValue: Break(), trigger: broke) { v, b in
                v.rotationEffect(.degrees(Double(d * 24 * b.apart)), anchor: .bottom).offset(x: d * 5 * b.apart, y: 9 * b.apart * b.apart).opacity(b.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.apart) { CubicKeyframe(0.25, duration: 0.14); CubicKeyframe(1, duration: 0.4) }
                KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.01); LinearKeyframe(1, duration: 0.25); LinearKeyframe(0, duration: 0.28) }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// One side of a heart split down a jagged line (drawn on the icons' 24-unit square).
private struct HeartHalf: Shape {
    let left: Bool
    func path(in r: CGRect) -> Path {
        let k = r.width / 24, crack: [CGPoint] = [.init(x: 12, y: -4), .init(x: 12, y: 6), .init(x: 9.5, y: 10), .init(x: 13.5, y: 13.5), .init(x: 10.5, y: 17), .init(x: 12, y: 28)]
        var p = Path()
        p.move(to: CGPoint(x: (left ? -8 : 32) * k, y: -4 * k))
        for c in crack { p.addLine(to: CGPoint(x: c.x * k, y: c.y * k)) }
        p.addLine(to: CGPoint(x: (left ? -8 : 32) * k, y: 28 * k)); p.closeSubpath()
        return p
    }
}

// MARK: - Pieces inside a post

/// Photos as Threads shows them: one photo in its own shape (a landscape one across the post, a portrait one narrower,
/// never taller than 420 pt), corners slightly rounded; several in a sideways row at one height, each in its shape.
/// A tap grows the photo out of where it sits to full screen (the zoom transition, as in Photos); closing shrinks it back.
struct PhotoRow: View {
    let urls: [URL]
    @State private var openAt: Int?
    @Namespace private var zoom
    var body: some View {
        Group {
            if urls.count == 1 {
                Thumb(url: urls[0], zoom: zoom, id: 0, single: true) { openAt = 0 }.frame(maxWidth: .infinity, alignment: .leading)
            } else if urls.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(Array(urls.enumerated()), id: \.offset) { i, u in Thumb(url: u, zoom: zoom, id: i, single: false) { openAt = i } }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .padding(.trailing, -16)
            }
        }
        .fullScreenCover(item: Binding(get: { openAt.map { PhotoIndex(v: $0) } }, set: { openAt = $0?.v })) { b in
            Lightbox(urls: urls, start: b.v).navigationTransition(.zoom(sourceID: b.v, in: zoom))
        }
    }
}

/// One photo: its own shape (kept between 4:5 tall and 2:1 wide); alone, as wide as the post allows but at most 420 pt
/// tall; in a row, 240 pt tall.
private struct Thumb: View {
    let url: URL, zoom: Namespace.ID, id: Int, single: Bool
    let open: () -> Void
    @State private var shape: CGFloat = 4.0 / 5.0
    var body: some View {
        let h: CGFloat = single ? 420 : 240
        Color(rgb: 0x2a2d1d)
            .aspectRatio(shape, contentMode: .fit)
            .overlay { NetImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
            .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(T.rule))
            .frame(maxWidth: single ? h * shape : nil, maxHeight: h)
            .frame(width: single ? nil : h * shape, height: single ? nil : h)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .matchedTransitionSource(id: id, in: zoom) { $0.clipShape(RoundedRectangle(cornerRadius: 10)) }
            .onTapGesture(perform: open).imageMenu(url)
            .accessibilityElement().accessibilityLabel("Photo").accessibilityAddTraits(.isButton).accessibilityIdentifier("post-photo")
            .task(id: url) {
                var img = Pictures.have(url)
                if img == nil { img = await Pictures.load(url) }
                if let img, img.size.height > 0 { shape = min(2, max(0.8, img.size.width / img.size.height)) }
            }
    }
}

private struct BookCard: View {
    let b: FBook
    var body: some View {
        HStack(spacing: 10) {
            NetImage(url: b.cover) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0xc9c7af) }.frame(width: 28, height: 40).clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 1) {
                Text(b.title).font(.serif(14, italic: true)).foregroundStyle(T.ink)
                if let a = b.author { Text(a).font(.sans(12)).foregroundStyle(T.muted) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 12).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border))
    }
}

private struct QuoteEmbed: View {
    let userId: String, text: String
    @ObservedObject var m: FeedModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) { Face(m.people[userId], s: 20); Text(m.people[userId]?.name ?? "").font(.sans(14, .semibold)).foregroundStyle(T.ink) }
            Text(text).font(.serif(16)).foregroundStyle(T.ink).lineLimit(3).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border))
    }
}

private struct PollView: View {
    let poll: FPoll, me: String
    let vote: (Int) -> Void
    var body: some View {
        let mine = poll.votes[me], closed = poll.closes.map { $0 < Date() } ?? false, total = poll.votes.count, show = mine != nil || closed
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(poll.options.enumerated()), id: \.offset) { i, o in
                let n = poll.votes.values.filter { $0 == i }.count, pct = total > 0 ? Double(n) / Double(total) : 0
                Button { withAnimation(.snappy(duration: 0.28)) { vote(i) } } label: {
                    HStack(spacing: 8) {
                        if mine == i { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).transition(.scale.combined(with: .opacity)) }
                        Text(o).font(.sans(15, mine == i ? .semibold : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 6)
                        if show { Text("\(Int((pct * 100).rounded()))%").font(.sans(14, .semibold)).monospacedDigit().contentTransition(.numericText()).transition(.opacity) }
                    }
                    .foregroundStyle(T.ink).padding(.horizontal, 14).frame(minHeight: 42)
                    .background(alignment: .leading) { GeometryReader { g in Rectangle().fill(mine == i ? T.maroon : Color(rgb: 0x484b34)).frame(width: show ? g.size.width * pct : 0) } }
                    .background(T.card).clipShape(Capsule()).overlay(Capsule().stroke(mine == i ? Color(rgb: 0x93384b) : T.border, lineWidth: mine == i ? 1.5 : 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(Press(scale: 0.97)).disabled(closed)
            }
            Text("\(total) vote\(total == 1 ? "" : "s")\(poll.closes.map { " · " + pollEndsText($0) } ?? "")").font(.sans(13)).foregroundStyle(T.muted)
        }
        .animation(.snappy(duration: 0.28), value: poll.votes)
    }
    private func left(_ d: Date) -> String { let h = d.timeIntervalSinceNow / 3600; return h < 1 ? "Closing soon" : h < 24 ? "\(Int(h.rounded())) hours left" : "\(Int((h / 24).rounded())) days left" }
}

/// A link's preview (.linkcard): its picture, the site, and the title — read from the club's own link reader.
enum LinkMeta {
    struct Meta { let title: String?, image: URL?, publication: String? }
    @MainActor private static var cache: [URL: Meta] = [:]
    @MainActor static func get(_ url: URL) async -> Meta? {
        if let m = cache[url] { return m }
        if let id = youtube(url) { let m = Meta(title: "YouTube video", image: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), publication: "YouTube"); cache[url] = m; return m }
        var c = URLComponents(string: "https://lotmstudy.org/fetch-metadata")!; c.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        guard let u = c.url, let (d, _) = try? await URLSession.shared.data(from: u), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["error"] == nil else { return nil }
        let m = Meta(title: o["title"] as? String, image: (o["image"] as? String).flatMap(URL.init(string:)), publication: o["publication"] as? String)
        cache[url] = m; return m
    }
    static func youtube(_ u: URL) -> String? {
        let s = u.absoluteString
        guard let r = s.range(of: #"(?:youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/|live/)|youtu\.be/)([\w-]{11})"#, options: .regularExpression) else { return nil }
        return String(s[r].suffix(11))
    }
}
struct LinkCard: View {
    let url: URL
    @State private var meta: LinkMeta.Meta?
    @State private var tried = false
    var body: some View {
        Button { openInApp(url) } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let img = meta?.image {
                    NetImage(url: img) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x2a2d1d) }.frame(maxWidth: .infinity).aspectRatio(1.91, contentMode: .fit).clipped()
                        .overlay { if LinkMeta.youtube(url) != nil || url.host?.contains("vimeo") == true { Image(systemName: "play.circle.fill").font(.system(size: 52)).foregroundStyle(.white.opacity(0.92)).shadow(radius: 6) } }
                } else if !tried { LinearGradient(colors: [Color(rgb: 0x3e412c), Color(rgb: 0x46492f), Color(rgb: 0x3e412c)], startPoint: .leading, endPoint: .trailing).aspectRatio(1.91, contentMode: .fit) }
                VStack(alignment: .leading, spacing: 2) {
                    Text((meta?.publication ?? url.host?.replacingOccurrences(of: "www.", with: "") ?? "").uppercased()).font(.sans(11.5, .semibold)).tracking(0.7).foregroundStyle(T.muted)
                    Text(meta?.title ?? url.host ?? "").font(.serif(16, .semibold)).foregroundStyle(T.ink).lineLimit(2).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(T.paper).clipShape(RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(T.rule))
        }
        .buttonStyle(.plain)
        .task { meta = await LinkMeta.get(url); tried = true }
    }
}

// MARK: - The post's sheet (share, quote, your post's tools)

struct PostActions: View {
    let p: FPost
    @ObservedObject var m: FeedModel
    @ObservedObject var web: WebModel
    let close: () -> Void, report: () -> Void, delete: () -> Void
    /// Edit in the app's writer: the caller closes this sheet and opens the writer once it has gone.
    var edit: ((FPost) -> Void)? = nil
    /// Quote in the app's writer, the same way.
    var quote: ((FPost) -> Void)? = nil
    @State private var pinned: String?
    @State private var choosing = false
    private var mine: Bool { p.userId == m.me }
    private func replyChoice(_ label: String, on: Bool) -> some View {
        Button {
            Haptic.tap(); close()
            if p.canReply != on { Task { await m.setReplies(p, on: on) } }
        } label: {
            HStack {
                Text(label).font(.sans(15)).foregroundStyle(T.ink).frame(maxWidth: .infinity, alignment: .leading)
                if p.canReply == on { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(T.ink) }
            }
            .padding(.leading, 50).padding(.trailing, 16).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier(on ? "reply-everyone" : "reply-none")
        .accessibilityAddTraits(p.canReply == on ? .isSelected : [])
    }
    private var link: URL { URL(string: "https://lotmstudy.org/next/#/post/\(p.id)")! }
    var body: some View {
        SheetBody {
            Card14 {
                GroupRow(icon: "quote", label: "Quote in a post", action: { if let quote { quote(p) } else { close(); web.goTop("/write?quote=\(p.id)") } }) { EmptyView() }
                GroupLine()
                ShareLink(item: link) { HStack(spacing: 14) { GlyphView(n: "link", s: 20); Text("Copy or share link").font(.sans(15)).frame(maxWidth: .infinity, alignment: .leading) }.foregroundStyle(T.ink).padding(.horizontal, 16).frame(minHeight: 50) }
            }
            if mine {
                Card14 {
                    Eyebrow(t: "Your post").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                    if Date().timeIntervalSince(max(p.created, p.publishAt ?? p.created)) < 300 { GroupRow(icon: "pencil", label: "Edit", action: {
                        // notes are edited in the app; articles and voice notes still on the website
                        if p.article || p.audio { close(); web.goTop("/write/\(p.id)") }
                        else if let edit { edit(p) }
                        else { close(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { web.composer.present(name: m.myName, avatar: m.myAvatar, edit: p.id) } }
                    }) { EmptyView() }; GroupLine() }
                    GroupRow(icon: "plus", label: "Continue this thread", action: { close(); web.goTop("/write?continue=\(p.id)") }) { EmptyView() }; GroupLine()
                    GroupRow(icon: "x", label: "Hide a reply…", action: { close(); web.goTop("/post/\(p.id)?hide=1") }) { EmptyView() }; GroupLine()
                    // Who can reply: the row opens the two choices; nothing changes until one is picked.
                    GroupRow(icon: "reply", label: "Who can reply", action: { Haptic.tap(); withAnimation(.snappy(duration: 0.2)) { choosing.toggle() } }) {
                        Text(p.canReply ? "Everyone" : "No one").font(.sans(15)).foregroundStyle(T.muted)
                    }.accessibilityIdentifier("who-can-reply")
                    if choosing {
                        GroupLine(); replyChoice("Everyone in the club", on: true)
                        GroupLine(); replyChoice("No one: replies off", on: false)
                    }
                    GroupLine()
                    GroupRow(icon: "pin", label: pinned == nil ? "Pin for a week" : "Unpin", action: { Task { await togglePin() }; close() }) { EmptyView() }; GroupLine()
                    GroupRow(icon: "trash", label: "Delete", danger: true, action: delete) { EmptyView() }
                }
                .padding(.top, 10)
            } else {
                Card14 {
                    GroupRow(icon: "x", label: "Block \(m.people[p.userId]?.name.split(separator: " ").first.map(String.init) ?? "")", action: { Task { await m.mute(p) }; close() }) { EmptyView() }; GroupLine()
                    GroupRow(icon: "flag", label: "Report to an admin", danger: true, action: report) { EmptyView() }
                    if m.admin { GroupLine(); GroupRow(icon: "trash", label: "Remove post", danger: true, action: delete) { EmptyView() } }
                }
                .padding(.top, 10)
            }
        }
        .task { await loadPin() }
    }
    @MainActor private func loadPin() async {
        guard let a = await m.auth() else { return }
        pinned = ((try? await Supa(a: a).rows("/rest/v1/weekly_pins?source_aside_id=eq.\(p.id)&expires_at=gt.\(ISO8601DateFormatter().string(from: Date()))&select=id&limit=1")) ?? []).first?["id"] as? String
    }
    @MainActor private func togglePin() async {
        guard let a = await m.auth() else { return }; let db = Supa(a: a)
        if pinned != nil { _ = try? await db.req("DELETE", "/rest/v1/weekly_pins?source_aside_id=eq.\(p.id)") }
        else {
            let body = (p.showTitle ? p.title + " — " : "") + p.body   // all of it: a pin is never a cut-down copy
            _ = try? await db.req("POST", "/rest/v1/weekly_pins", json: ["user_id": a.me, "body": body, "week_start": String(ISO8601DateFormatter().string(from: Date()).prefix(10)),
                                                                     "expires_at": ISO8601DateFormatter().string(from: Date().addingTimeInterval(7 * 86400)), "source_aside_id": p.id])
        }
        await m.load(quiet: true)
    }
}

/// The club chat slides in over everything (from the Feed's chat button, or a chat notification).

/// Shown in place of the feed on a build the club no longer allows.
struct UpdateWall: View {
    var body: some View {
        VStack(spacing: 14) {
            Text("Update the app").font(.serif(26, .semibold)).foregroundStyle(T.ink)
            Text("This copy of Life of the Mind is out of date. Open TestFlight and update it to keep reading and posting.")
                .font(.sans(16)).foregroundStyle(T.muted).multilineTextAlignment(.center)
            if let u = URL(string: "itms-beta://") { Link("Open TestFlight", destination: u).font(.sans(16, .semibold)).foregroundStyle(T.ink).padding(.top, 6) }
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(T.paper.ignoresSafeArea())
        .accessibilityIdentifier("update-wall")
    }
}
