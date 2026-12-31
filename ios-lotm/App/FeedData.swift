import SwiftUI
import WebKit

// MARK: - Feed data

struct FPoll: Codable { let id: String; let options: [String]; let closes: Date?; var votes: [String: Int] }   // member → choice
struct FBook: Codable { let title: String; let author: String?; let cover: URL?; var id: String? = nil }
struct FPost: Identifiable, Codable {
    let id: String, userId: String
    var title: String, subtitle: String, body: String, kind: String, created: Date, edited: Bool, publishAt: Date?
    var photos: [URL], link: URL?, article: Bool, audio: Bool
    var likes: Int, liked: Bool, replies: Int, saved: Bool, canReply: Bool, continuations: Int
    var quoteId: String?, quoteUser: String?, quoteText: String?
    var poll: FPoll?, book: FBook?
    var tags: [String] = [], thumb: URL? = nil
    /// How many members saved it and how many times it was sent into a chat (`post_tallies`): numbers only, never who.
    /// Optional so a copy of the feed kept by an older build still opens.
    var saves: Int? = nil
    var sends: Int? = nil
    /// The exact time it was posted, as the database wrote it: where the next page starts.
    var stamp: String? = nil
    /// The post as written (stored form), when it has one: drawn by `Written`. Older posts have none and draw from `body`.
    var written: [RichText.Block]? = nil
    var showTitle: Bool {
        if article { return !title.isEmpty }
        let n = { (t: String) in t.replacingOccurrences(of: quoteMark, with: "").lowercased().replacingOccurrences(of: #"[…\.\s"“”'‘’,:;!?-]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
        let t = n(title); return !t.isEmpty && t != "voice note" && t != "photo" && !n(body).hasPrefix(t)
    }
}
struct FPin: Identifiable {
    enum Kind { case read, study, event, pin }
    let id: String, kind: Kind, title: String, text: String
    var detail: String? = nil, when: Date? = nil, place: String? = nil, placeURL: URL? = nil, link: URL? = nil
    var slug: String? = nil, cover: URL? = nil, sourcePost: String? = nil, rsvp = false, by: String? = nil, author: String? = nil, notes: String? = nil, file: URL? = nil
    /// What the group reads for the study: the page the schedule sets, and any note on it.
    static func reading(page: Int?, total: Int?, pos: String?) -> String? {
        if let pos, !pos.isEmpty, pos != "TBD" { return pos }   // the administrator's own note comes first
        var parts: [String] = []
        if let page { parts.append("Read through page \(page)" + (total.map { " of \($0)" } ?? "")) }
        if let pos, !pos.isEmpty, pos != "TBD" { parts.append(page == nil ? "Read \(pos)" : pos) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var rsvpType: String { switch kind { case .study: "study"; case .event: "event"; case .pin: "pin"; case .read: "read" } }
}

final class FeedModel: ObservableObject {
    @Published var posts: [FPost] = []
    @Published var pins: [FPin] = []
    @Published var people: [String: Person] = [:]
    @Published var unread = 0
    @Published var loaded = false
    /// Paging: how many rows are loaded so far, whether the end is reached, and whether this build is too old to run.
    @Published var rowLimit = FeedModel.page
    @Published var ended = false
    @Published var outdated = false
    private var loadingMore = false
    private var moreAgain = false          // asked for more while a page was loading: ask again when it lands
    static var page: Int { let v = UserDefaults.standard.integer(forKey: "lotmPage"); return v > 0 ? v : 60 }
    @Published var failed: String?
    @Published var scrollTop = 0
    @Published var detail: FPin?
    /// A short message along the bottom of the feed (an error, or "Post deleted" with Undo).
    @Published var toast: String?
    var undo: (@MainActor () -> Void)?
    @Published var admin = false
    /// Posts deleted in the app but not yet on the server (the Undo window).
    private var doomed: [String: Task<Void, Never>] = [:]
    weak var web: WKWebView?
    var open: (String, Bool) -> Void = { _, _ in }
    private(set) var me = ""
    private var cacheKey: String { "lotm.feed." + me }
    var myName: String { people[me]?.name ?? "" }
    var myAvatar: URL? { people[me]?.avatar }
    private var watching: NSObjectProtocol?
    private var live: [NSObjectProtocol] = []
    /// Set for a member's page: only that member's posts.
    let only: String?

    init(only: String? = nil) {
        self.only = only
        // The last Feed shows at once; the fresh one replaces it a moment later.
        if let me = UserDefaults.standard.string(forKey: "lotm.me") {
            self.me = me
            if only == nil, let d = UserDefaults.standard.data(forKey: "lotm.feed." + me), let p = try? JSONDecoder().decode([FPost].self, from: d) { posts = p; loaded = true }
            if let d = UserDefaults.standard.dictionary(forKey: "lotm.people") as? [String: [String: String]] { people = Self.people(d) }
        }
        watching = NotificationCenter.default.addObserver(forName: .lotmFeedChanged, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in await self?.load(quiet: true) } }
        live = [
            NotificationCenter.default.addObserver(forName: .lotmLive, object: nil, queue: .main) { [weak self] n in
                guard let c = n.userInfo?["change"] as? LiveChange else { return }
                Task { @MainActor in self?.apply(c) }
            },
            NotificationCenter.default.addObserver(forName: .lotmLiveResync, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.soon(reload: true) } },
            // a like or save made on any screen shows on this one's copy of the post at once
            NotificationCenter.default.addObserver(forName: .lotmReaction, object: nil, queue: .main) { [weak self] n in
                guard let r = n.userInfo?["r"] as? Reaction else { return }
                Task { @MainActor in self?.show(r) }
            },
            // a post sent into a chat counts once on its paper airplane
            NotificationCenter.default.addObserver(forName: .lotmSent, object: nil, queue: .main) { [weak self] n in
                guard let id = n.userInfo?["id"] as? String else { return }
                Task { @MainActor in self?.sent(id) }
            },
        ]
    }
    private static func people(_ d: [String: [String: String]]) -> [String: Person] {
        d.mapValues { Person(name: $0["name"] ?? "", avatar: ($0["avatar"]).flatMap { $0.isEmpty ? nil : URL(string: $0) }, username: $0["user"]) }
    }

    @MainActor func auth() async -> SupaAuth? {
        // At launch the app may still be taking over the web page's session: wait for that, not longer.
        for _ in 0..<40 {
            if let a = await Session.shared.auth() { return a }
            if Session.shared.state != .starting { return nil }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return nil
    }

    @MainActor func load(quiet: Bool = false) async {
        guard let a = await auth() else {
            if posts.isEmpty { failed = "Couldn’t reach the club. Pull to try again." } else if !quiet { say("Couldn’t reach the club. Showing what was loaded before.") }
            return
        }
        me = a.me; UserDefaults.standard.set(a.me, forKey: "lotm.me")
        let db = Supa(a: a)
        Task { await Seasons.shared.load(db) }
        Task { await self.checkBuild(db) }      // the seasonal header's calendar (on its own, so it can't hold the feed up)
        do {
            async let profiles = db.rows("/rest/v1/profiles?select=id,display_name,avatar_url,status,role,username")
            let lim = rowLimit                 // the pages asked for now; more() may add one while this runs
            async let feed = loadPosts(db, limit: lim)
            async let pinList = loadPins(db)
            async let notes = db.rows("/rest/v1/notifications?user_id=eq.\(a.me)&read_at=is.null&select=id&limit=99")
            let (Pr, got, Pi, Nn) = try await (profiles, feed, pinList, notes)
            let Fe = got.posts
            // If older pages arrived while this ran, keep them below: a refresh must never cut the feed short (it did, and
            // then marked it finished, so older posts stopped loading).
            let grew = rowLimit > lim, oldest = Fe.last?.created ?? .distantFuture
            let kept = grew ? posts.filter { p in p.created < oldest && !Fe.contains { $0.id == p.id } } : []
            if !grew { ended = got.rows < lim }
            var map: [String: [String: String]] = [:]
            for p in Pr { if let id = p["id"] as? String { map[id] = ["name": p["display_name"] as? String ?? "", "avatar": p["avatar_url"] as? String ?? "", "user": p["username"] as? String ?? ""] } }
            admin = Pr.first { $0["id"] as? String == a.me }?["role"] as? String == "administrator"
            people = Self.people(map); UserDefaults.standard.set(map, forKey: "lotm.people"); Roster.names = map.values.compactMap { $0["name"] }.filter { !$0.isEmpty }; Roster.ids = Dictionary(map.compactMap { k, v in v["name"].flatMap { $0.isEmpty ? nil : ($0, k) } }, uniquingKeysWith: { a, _ in a })
            posts = (Fe + kept).filter { doomed[$0.id] == nil }; pins = Pi; unread = Nn.count; loaded = true; failed = nil
            if only == nil, let d = try? JSONEncoder().encode(Array(Fe.prefix(25))) { UserDefaults.standard.set(d, forKey: cacheKey) }
            Live.shared.start()
        } catch {
            if error.cancelled { return }      // a second pull or leaving the screen stopped it; nothing went wrong
            if posts.isEmpty { failed = error.localizedDescription } else if !quiet { say("Couldn’t refresh: \(error.localizedDescription)") }
        }
    }

    /// Signed out: the last member's feed is forgotten, on screen and on the phone.
    @MainActor func signedOut() {
        if !me.isEmpty { UserDefaults.standard.removeObject(forKey: cacheKey) }
        if only == nil { Live.shared.stop() }
        posts = []; pins = []; unread = 0; loaded = false; me = ""; rowLimit = Self.page; ended = false
    }
    /// The saved copy the app opens on. Kept in step with every like, save and vote, so the next opening shows what was last done.
    @MainActor private func stash() {
        guard only == nil, !me.isEmpty, let d = try? JSONEncoder().encode(Array(posts.prefix(25))) else { return }
        UserDefaults.standard.set(d, forKey: cacheKey)
    }
    /// A build older than the club allows shows "Update the app" instead of the feed.
    @MainActor private func checkBuild(_ db: Supa) async {
        guard let r = try? await db.rows("/rest/v1/app_min_build?platform=eq.ios&select=build"), let min = r.first?["build"] as? Int else { return }
        let mine = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        outdated = mine > 1 && mine < min
    }
    /// The next page of older posts, added below the ones already shown.
    @MainActor func more() async {
        guard loaded, !ended else { return }
        // A request while a page is loading used to be dropped, and the spinner at the foot then turned for ever.
        if loadingMore { moreAgain = true; return }
        loadingMore = true
        defer { loadingMore = false; if moreAgain { moreAgain = false; Task { await self.more() } } }
        guard let a = await auth() else { return }
        do {
            let oldest = posts.last.map { $0.stamp ?? ISO8601DateFormatter().string(from: $0.created) }
            let r = try await loadPosts(Supa(a: a), before: oldest, limit: Self.page)
            let have = Set(posts.map(\.id))
            posts += r.posts.filter { !have.contains($0.id) && doomed[$0.id] == nil }
            ended = r.rows < Self.page; rowLimit += Self.page
        } catch { if !error.cancelled { say("Couldn’t load more: \(error.localizedDescription)") } }
    }
    /// One post by its id: the feed's own copy when it has it, otherwise fetched (a pinned post can be older than the page).
    @MainActor func one(_ id: String) async -> FPost? {
        if let p = posts.first(where: { $0.id == id }) { return p }
        guard let a = await auth() else { return nil }
        return (try? await loadPosts(Supa(a: a), ids: [id]))?.posts.first
    }
    /// One page of the feed, built by the database in one call (`feed_page`): each post with its likes, replies, tags, poll,
    /// quoted post and book. `before`: only posts older than this (the oldest already shown). `ids`: exactly these posts.
    private func loadPosts(_ db: Supa, before: String? = nil, limit: Int? = nil, ids: [String]? = nil) async throws -> (posts: [FPost], rows: Int) {
        let limit = limit ?? rowLimit
        var args: [String: Any] = ["p_limit": ids.map { max($0.count, 1) } ?? limit]
        if let before { args["p_before"] = before }
        if let only { args["p_user"] = only }
        if let ids { args["p_ids"] = ids }
        let d = try await db.req("POST", "/rest/v1/rpc/feed_page", json: args)
        let rows = ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]]) ?? []
        return (rows.map { Self.post($0, me: db.a.me) }, rows.count)
    }
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static func post(_ r: [String: Any], me: String) -> FPost {
        let id = r["id"] as? String ?? "", body = r["body"] as? String ?? ""
        let photos = ((r["image_urls"] as? [String])?.isEmpty == false ? (r["image_urls"] as? [String] ?? []) : [r["thumbnail_url"] as? String].compactMap { $0 }).compactMap(URL.init(string:))
        let fmt = r["post_format"] as? String
        let article = fmt == "article" || (fmt == nil && body.split(whereSeparator: \.isWhitespace).count > 250)
        let link = (r["link_url"] as? String).flatMap(URL.init(string:)) ?? detector?.firstMatch(in: body, range: NSRange(body.startIndex..., in: body))?.url
        let q = r["quoted"] as? [String: Any]
        let poll = (r["poll"] as? [String: Any]).map { p -> FPoll in
            var v: [String: Int] = [:]; for x in (p["votes"] as? [[String: Any]]) ?? [] { if let u = x["user_id"] as? String { v[u] = x["option_index"] as? Int ?? 0 } }
            return FPoll(id: p["id"] as? String ?? "", options: p["options"] as? [String] ?? [], closes: (p["closes_at"] as? String).map { parseDate($0) }, votes: v)
        }
        let book = (r["book"] as? [String: Any]).map { FBook(title: $0["title"] as? String ?? "", author: $0["author"] as? String, cover: ($0["cover_url"] as? String).flatMap(URL.init(string:)), id: $0["id"] as? String) }
        let audio = (r["audio_url"] as? String) != nil
        let kind = (r["publish_at"] as? String) != nil ? "Scheduled" : article ? "Article" : (r["quote_of_id"] as? String) != nil ? "Quote" : poll != nil ? "Poll" : audio ? "Voice note" : (r["aside_type"] as? String ?? "Reflection")
        return FPost(id: id, userId: r["user_id"] as? String ?? "", title: r["title"] as? String ?? "", subtitle: r["subtitle"] as? String ?? "", body: article ? body : quoteMarked(body, r["body_html"] as? String), kind: kind,
                     created: parseDate(r["created_at"]), edited: (r["edited_at"] as? String) != nil, publishAt: (r["publish_at"] as? String).map { parseDate($0) },
                     photos: article ? [] : photos, link: photos.isEmpty && !audio ? link : nil, article: article, audio: audio,
                     likes: r["likes"] as? Int ?? 0, liked: r["liked"] as? Bool ?? false,
                     replies: r["replies"] as? Int ?? 0, saved: r["saved"] as? Bool ?? false,
                     canReply: (r["allow_comments"] as? Bool ?? true) && (r["reply_policy"] as? String) != "none",
                     continuations: r["continuations"] as? Int ?? 0,
                     quoteId: q?["id"] as? String, quoteUser: q?["user_id"] as? String,
                     quoteText: q.map { (($0["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? ($0["title"] as? String ?? "") },
                     poll: poll, book: book, tags: r["tags"] as? [String] ?? [],
                     thumb: (r["thumbnail_url"] as? String).flatMap(URL.init(string:)), saves: r["saves"] as? Int, sends: r["sends"] as? Int, stamp: r["created_at"] as? String,
                     written: article ? nil : RichText.blocks(stored: r["body_html"] as? String))
    }

    // MARK: live updates (Live.swift): changes are gathered for a moment, then fetched in one call

    private var pendingIds: Set<String> = []
    private var pendingAll = false
    private var pendingReload = false
    private var pendingNew: Set<String> = []
    private var flushing: Task<Void, Never>?
    /// Posts with a like, save or vote still on its way: a refresh leaves them as the member set them.
    private var sending: Set<String> = []
    @MainActor private func held(_ id: String) -> Bool { sending.contains(id) || Reactions.shared.pending(id) }

    @MainActor private func apply(_ c: LiveChange) {
        guard loaded, !me.isEmpty else { return }
        switch (c.table, c.type) {
        case ("asides", "INSERT"):
            if let root = c.record["thread_root_id"] as? String { soon([root]) }                 // a thread's next part: its first post's count
            else if let id = c.record["id"] as? String, only == nil || c.record["user_id"] as? String == only,
                    !posts.contains(where: { $0.id == id }) { soon(new: id) }                           // a new post not yet shown: load the top again
        case ("asides", "DELETE"):
            guard let id = c.old["id"] as? String, posts.contains(where: { $0.id == id }), doomed[id] == nil else { return }
            withAnimation(.snappy) { posts.removeAll { $0.id == id } }; stash()
        case ("asides", _):
            if let id = c.record["id"] as? String { soon([id]) }
        default:                                                                                   // likes and replies
            if c.type == "DELETE" { soon(nil) }                                                    // which post isn't sent: recount all on screen
            else if let id = c.record["aside_id"] as? String { soon([id]) }
        }
    }
    @MainActor private func soon(_ ids: Set<String>? = nil, reload: Bool = false, new: String? = nil) {
        if let new { pendingNew.insert(new) } else if reload { pendingReload = true } else if let ids { pendingIds.formUnion(ids) } else { pendingAll = true }
        guard flushing == nil else { return }
        flushing = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            // a new post the member's own refresh (after writing it) has already brought in needs no second load
            let unseen = self.pendingNew.contains { id in self.doomed[id] == nil && !self.posts.contains { $0.id == id } }
            let reload = self.pendingReload || unseen, all = self.pendingAll, ids = self.pendingIds
            self.pendingReload = false; self.pendingAll = false; self.pendingIds = []; self.pendingNew = []
            if reload { await self.load(quiet: true) }
            else { await self.refresh(all ? Set(self.posts.map(\.id)) : ids) }
            self.flushing = nil
            if self.pendingReload || self.pendingAll || !self.pendingIds.isEmpty || !self.pendingNew.isEmpty { self.soon([]) }   // more arrived meanwhile
        }
    }
    /// Fetches these posts again and puts them in place; one that no longer comes back (deleted, hidden) leaves the feed.
    @MainActor private func refresh(_ want: Set<String>) async {
        let ids = want.filter { id in posts.contains { $0.id == id } && doomed[id] == nil }
        guard !ids.isEmpty, let a = await auth(), let got = try? await loadPosts(Supa(a: a), ids: Array(ids)).posts else { return }
        let byId = Dictionary(got.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var next = posts
        for k in next.indices {
            let id = next[k].id
            guard ids.contains(id), !held(id), let p = byId[id] else { continue }
            next[k] = p
        }
        next.removeAll { ids.contains($0.id) && byId[$0.id] == nil && !held($0.id) }
        let waiting = ids.filter { held($0) }
        if !waiting.isEmpty { pendingIds.formUnion(waiting); soon([]) }   // fetched again once the member's own change has gone
        posts = next; stash()
    }

    private func loadPins(_ db: Supa) async throws -> [FPin] {
        let now = ISO8601DateFormatter().string(from: Date()), soon = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3 * 3600))
        let today = String(now.prefix(10))
        async let P = db.rows("/rest/v1/weekly_pins?expires_at=gt.\(now)&select=id,user_id,body,source_aside_id,link_url,rsvp_enabled&order=created_at.desc")
        async let S = db.rows("/rest/v1/club_updates?study_at=gte.\(soon)&select=id,book_title,book_author,cover_url,cover_image_url,reading_position,club_page,club_total,synopsis,reading_file_url,study_at,study_location,study_location_url&order=study_at.asc,created_at.desc&limit=1")
        async let R = db.rows("/rest/v1/devotionals?show_from=lte.\(today)&show_until=gte.\(today)&select=slug,title,subtitle")
        async let E = db.rows("/rest/v1/club_events?starts_at=gte.\(soon)&select=id,title,description,location,location_url,starts_at,external_url&order=starts_at&limit=8")
        let (pins, study, own, events) = try await (P, S, R, E)
        // a devotional published day by day is listed for members from its published copy
        var reads = own
        for r in (try? await db.rows("/rest/v1/devotionals_public?show_from=lte.\(today)&show_until=gte.\(today)&select=slug,title,subtitle,body")) ?? [] {
            if !reads.contains(where: { $0["slug"] as? String == r["slug"] as? String }), (r["body"] as? String ?? "").contains("\n# ") || (r["body"] as? String ?? "").hasPrefix("# ") { reads.append(r) }
        }
        var out: [FPin] = []
        for r in reads { out.append(FPin(id: "read" + (r["slug"] as? String ?? ""), kind: .read, title: r["title"] as? String ?? "", text: (r["subtitle"] as? String) ?? (r["title"] as? String ?? ""), slug: r["slug"] as? String)) }
        if let s = study.first, let at = s["study_at"] as? String {
            let book = (s["book_title"] as? String ?? "").replacingOccurrences(of: #"^Amazon\.com:\s*"#, with: "", options: .regularExpression).components(separatedBy: ":").first ?? ""
            let pos = (s["reading_position"] as? String).flatMap { $0 == "TBD" || $0.isEmpty ? nil : $0 }
            out.append(FPin(id: s["id"] as? String ?? "", kind: .study, title: book, text: [book, pos].compactMap { $0 }.joined(separator: ", "),
                            detail: FPin.reading(page: s["club_page"] as? Int, total: s["club_total"] as? Int, pos: pos), when: parseDate(at), place: s["study_location"] as? String,
                            placeURL: (s["study_location_url"] as? String).flatMap(URL.init(string:)),
                            cover: ((s["cover_url"] as? String) ?? (s["cover_image_url"] as? String)).flatMap(URL.init(string:)), rsvp: true, author: s["book_author"] as? String, notes: (s["synopsis"] as? String).flatMap { $0.isEmpty ? nil : $0 }, file: (s["reading_file_url"] as? String).flatMap(URL.init(string:))))
        }
        for e in events {
            out.append(FPin(id: e["id"] as? String ?? "", kind: .event, title: e["title"] as? String ?? "", text: e["title"] as? String ?? "",
                            detail: e["description"] as? String, when: parseDate(e["starts_at"]), place: e["location"] as? String,
                            placeURL: (e["location_url"] as? String).flatMap(URL.init(string:)), link: (e["external_url"] as? String).flatMap(URL.init(string:)), rsvp: true))
        }
        for p in pins {
            out.append(FPin(id: p["id"] as? String ?? "", kind: .pin, title: "Pinned", text: p["body"] as? String ?? "",
                            link: (p["link_url"] as? String).flatMap(URL.init(string:)), sourcePost: p["source_aside_id"] as? String,
                            rsvp: p["rsvp_enabled"] as? Bool ?? false, by: p["user_id"] as? String))
        }
        return out
    }

    // MARK: actions (each flips at once; if the server refuses, it is put back and the member is told)
    func say(_ t: String, undo u: (@MainActor () -> Void)? = nil) {
        toast = t; undo = u
        // a message with Undo stays for the whole Undo window (10 seconds); a plain message for 5
        Task { @MainActor in try? await Task.sleep(nanoseconds: u == nil ? 5_000_000_000 : Self.undoWindow); if toast == t { toast = nil; undo = nil } }
    }
    private static func signedOut() -> NSError { NSError(domain: "LOTM", code: 2, userInfo: [NSLocalizedDescriptionKey: "You’re signed out."]) }
    /// Sends a change; on failure runs `back` and says what failed.
    @MainActor private func send(_ what: String, back: @escaping @MainActor () -> Void, _ run: (Supa) async throws -> Void) async {
        do { guard let a = await auth() else { throw Self.signedOut() }; try await run(Supa(a: a)) }
        catch { back(); say("Couldn’t \(what): \(error.localizedDescription)") }
        stash()
    }
    @MainActor private func flip(_ id: String, _ f: (inout FPost) -> Void) { if let k = posts.firstIndex(where: { $0.id == id }) { f(&posts[k]) } }

    /// The heart: says what the member wants (the opposite of what this card shows), sent by `Reactions`.
    @MainActor func like(_ p: FPost) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }) else { return }
        let on = !posts[k].liked
        show(Reaction(kind: .like, id: p.id, on: on))
        stash()                                            // the copy the app opens on shows the tap, even if the app closes now
        if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        if let e = await Reactions.shared.set(.like, p.id, on, auth: { await self.auth() }) { await failed(p.id, on ? "like it" : "take the like back", e) }
        stash()
    }
    @MainActor func save(_ p: FPost) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }) else { return }
        let on = !posts[k].saved
        show(Reaction(kind: .save, id: p.id, on: on))
        stash()                                            // the copy the app opens on shows the tap, even if the app closes now
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let e = await Reactions.shared.set(.save, p.id, on, auth: { await self.auth() }) { await failed(p.id, on ? "save it" : "unsave it", e) }
        else { say(on ? "Saved" : "Removed from saved") }
        stash()
    }
    /// A like or save the server refused: the post is fetched again so it shows what the server really holds.
    @MainActor private func failed(_ id: String, _ what: String, _ e: Error) async {
        say("Couldn’t \(what): \(e.localizedDescription)")
        await refresh([id])
    }
    /// Shows a like or save made on any screen on this copy of the post.
    @MainActor private func show(_ r: Reaction) {
        guard let k = posts.firstIndex(where: { $0.id == r.id }) else { return }
        switch r.kind {
        case .like: if posts[k].liked != r.on { posts[k].liked = r.on; posts[k].likes = max(0, posts[k].likes + (r.on ? 1 : -1)) }
        case .save: if posts[k].saved != r.on { posts[k].saved = r.on; posts[k].saves = max(0, (posts[k].saves ?? 0) + (r.on ? 1 : -1)) }
        }
    }
    @MainActor private func sent(_ id: String) {
        guard let k = posts.firstIndex(where: { $0.id == id }) else { return }
        posts[k].sends = (posts[k].sends ?? 0) + 1; stash()
    }
    @MainActor func vote(_ p: FPost, _ i: Int) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }), var poll = posts[k].poll else { return }
        if let c = poll.closes, c < Date() { return }
        let mine = poll.votes[me]
        if mine == i { poll.votes[me] = nil } else { poll.votes[me] = i }
        posts[k].poll = poll; UISelectionFeedbackGenerator().selectionChanged()
        let me = self.me
        sending.insert(p.id); defer { sending.remove(p.id) }
        await send("record your vote", back: { [weak self] in self?.flip(p.id) { $0.poll?.votes[me] = mine } }) { db in
            if mine != nil { try await db.req("DELETE", "/rest/v1/poll_votes?poll_id=eq.\(poll.id)&user_id=eq.\(db.a.me)") }
            if mine != i { try await db.req("POST", "/rest/v1/poll_votes", json: ["poll_id": poll.id, "user_id": db.a.me, "option_index": i]) }
        }
    }

    /// A post as the writer shows it when quoting it.
    func quoted(_ p: FPost) -> QuotedPost {
        let text = p.showTitle ? p.title : p.body.replacingOccurrences(of: quoteMark, with: "")
        return QuotedPost(id: p.id, name: people[p.userId]?.name ?? "", avatar: people[p.userId]?.avatar, text: text.isEmpty ? (p.photos.isEmpty ? "" : "Photo") : text)
    }
    /// The post's opening words, for a confirmation that says which post it is about.
    func opening(_ p: FPost) -> String {
        let src = p.showTitle ? p.title : p.body.replacingOccurrences(of: quoteMark, with: "")
        let words = src.split(whereSeparator: \.isWhitespace)
        let s = words.prefix(9).joined(separator: " ")
        return s.isEmpty ? (p.photos.isEmpty ? "this post" : "a photo post") : "“\(s)\(words.count > 9 ? "…" : "")”"
    }
    func author(_ p: FPost) -> String { p.userId == me ? "your" : ((people[p.userId]?.name).flatMap { $0.isEmpty ? nil : $0 + "’s" } ?? "this member’s") }

    static let undoWindow: UInt64 = 10_000_000_000
    /// The post leaves the feed at once and is deleted on the server only after the Undo window (10 seconds).
    /// `via` names the control that asked; the server keeps it with the deleted copy (`deleted_asides.deleted_via`).
    /// The server keeps a copy for 30 days (Settings › Recently deleted). If the server refuses, the post comes back.
    @MainActor func delete(_ p: FPost, via: String) async {
        let at = posts.firstIndex { $0.id == p.id } ?? 0, mine = p.userId == me
        withAnimation(.snappy) { posts.removeAll { $0.id == p.id } }
        let putBack: @MainActor () -> Void = { [weak self] in
            guard let self, !self.posts.contains(where: { $0.id == p.id }) else { return }
            withAnimation(.snappy) { self.posts.insert(p, at: min(at, self.posts.count)) }
        }
        doomed[p.id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.undoWindow)
            guard !Task.isCancelled, let self else { return }
            do {
                guard let a = await self.auth() else { throw Self.signedOut() }
                let d = try await Supa(a: a).req("DELETE", "/rest/v1/asides?id=eq.\(p.id)", prefer: "return=representation", extra: ["X-LOTM-Via": via])
                // A delete the database doesn't allow removes nothing and reports no error: check that a row went.
                // (and that it is really still there: a post an earlier try already removed is gone, which is what was asked)
                if ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] ?? []).isEmpty,
                   !((try? await Supa(a: a).rows("/rest/v1/asides?id=eq.\(p.id)&select=id")) ?? [[:]]).isEmpty {
                    throw NSError(domain: "LOTM", code: 3, userInfo: [NSLocalizedDescriptionKey: mine ? "the server kept it." : "the server doesn’t allow removing others’ posts yet."])
                }
                self.doomed[p.id] = nil
                NotificationCenter.default.post(name: .lotmFeedChanged, object: nil)
            } catch {
                self.doomed[p.id] = nil; putBack()
                self.say("Couldn’t delete it: \(error.localizedDescription)")
            }
        }
        say(mine ? "Post deleted" : "Post removed") { [weak self] in
            guard let self else { return }
            self.doomed[p.id]?.cancel(); self.doomed[p.id] = nil; putBack(); self.toast = nil; self.undo = nil
        }
    }
    @MainActor func mute(_ p: FPost) async {
        let before = posts
        posts.removeAll { $0.userId == p.userId }
        var ok = false
        await send("block them", back: { [weak self] in self?.posts = before }) { db in
            try await db.req("POST", "/rest/v1/member_mutes", json: ["user_id": db.a.me, "muted_user_id": p.userId]); ok = true
        }
        if ok { ChatSession.shared.blocked.insert(p.userId) }
    }
    @MainActor func report(_ p: FPost, _ reason: String) async {
        var ok = false
        await send("send the report", back: {}) { db in
            try await db.req("POST", "/rest/v1/reports", json: ["reporter_id": db.a.me, "aside_id": p.id, "reason": reason]); ok = true
        }
        if ok { say("Reported to the administrators") }
    }
    /// Who can reply, as the member chose it in the post's menu. The change is checked: a refused one comes back with a message.
    @MainActor func setReplies(_ p: FPost, on: Bool) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }), posts[k].canReply != on else { return }
        posts[k].canReply = on
        sending.insert(p.id); defer { sending.remove(p.id) }
        var ok = false
        await send("change who can reply", back: { [weak self] in self?.flip(p.id) { $0.canReply = !on } }) { db in
            let d = try await db.req("PATCH", "/rest/v1/asides?id=eq.\(p.id)", json: ["reply_policy": on ? "everyone" : "none", "allow_comments": on], prefer: "return=representation")
            // a change the database doesn't allow updates nothing and reports no error: check that the post changed
            if ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] ?? []).isEmpty { throw db.err("the server kept the old setting.") }
            ok = true
        }
        if ok { say(on ? "Everyone can reply" : "Replies turned off") }
    }
}

/// The feed's message along the bottom, with Undo when there is something to undo.
struct FeedToast: ViewModifier {
    @ObservedObject var m: FeedModel
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let t = m.toast {
                    HStack(spacing: 14) {
                        Text(t).font(.sans(14, .semibold)).foregroundStyle(T.paper).lineLimit(3)
                        if let u = m.undo { Button("Undo") { u() }.font(.sans(14, .bold)).foregroundStyle(T.paper).underline() }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Capsule().fill(T.ink)).padding(.horizontal, 20).padding(.bottom, 110)
                    .transition(.opacity).accessibilityElement(children: .contain).accessibilityIdentifier("feed-toast")
                }
            }
            .animation(.easeOut(duration: 0.2), value: m.toast)
    }
}

extension Supa {
    func rowsIf(_ c: Bool, _ path: String) async throws -> [[String: Any]] { c ? try await rows(path) : [] }
}

/// A light tap, ready before it is needed (an unprepared generator is often too slow to be felt).
enum Haptic {
    private static let light: UIImpactFeedbackGenerator = { let g = UIImpactFeedbackGenerator(style: .light); g.prepare(); return g }()
    static func tap() { light.impactOccurred(); light.prepare() }
}
