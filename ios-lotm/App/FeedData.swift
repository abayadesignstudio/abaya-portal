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
    }
    private static func people(_ d: [String: [String: String]]) -> [String: Person] {
        d.mapValues { Person(name: $0["name"] ?? "", avatar: ($0["avatar"]).flatMap { $0.isEmpty ? nil : URL(string: $0) }) }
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
            async let profiles = db.rows("/rest/v1/profiles?select=id,display_name,avatar_url,status,role")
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
            for p in Pr { if let id = p["id"] as? String { map[id] = ["name": p["display_name"] as? String ?? "", "avatar": p["avatar_url"] as? String ?? ""] } }
            admin = Pr.first { $0["id"] as? String == a.me }?["role"] as? String == "administrator"
            people = Self.people(map); UserDefaults.standard.set(map, forKey: "lotm.people"); Roster.names = map.values.compactMap { $0["name"] }.filter { !$0.isEmpty }; Roster.ids = Dictionary(map.compactMap { k, v in v["name"].flatMap { $0.isEmpty ? nil : ($0, k) } }, uniquingKeysWith: { a, _ in a })
            posts = (Fe + kept).filter { doomed[$0.id] == nil }; pins = Pi; unread = Nn.count; loaded = true; failed = nil
            if only == nil, let d = try? JSONEncoder().encode(Array(Fe.prefix(25))) { UserDefaults.standard.set(d, forKey: cacheKey) }
        } catch {
            if posts.isEmpty { failed = error.localizedDescription } else if !quiet { say("Couldn’t refresh: \(error.localizedDescription)") }
        }
    }

    private static let cols = "id,user_id,title,subtitle,body,body_html,aside_type,link_url,thumbnail_url,image_urls,created_at,edited_at,allow_comments,reply_policy,thread_parent_id,quote_of_id,post_format,selected_edition_id,related_edition_id,audio_url,publish_at"
    /// Signed out: the last member's feed is forgotten, on screen and on the phone.
    @MainActor func signedOut() {
        if !me.isEmpty { UserDefaults.standard.removeObject(forKey: cacheKey) }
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
            let r = try await loadPosts(Supa(a: a), offset: rowLimit, limit: Self.page)
            let have = Set(posts.map(\.id))
            posts += r.posts.filter { !have.contains($0.id) && doomed[$0.id] == nil }
            ended = r.rows < Self.page; rowLimit += Self.page
        } catch { say("Couldn’t load more: \(error.localizedDescription)") }
    }
    private func loadPosts(_ db: Supa, offset: Int = 0, limit: Int? = nil) async throws -> (posts: [FPost], rows: Int) {
        let limit = limit ?? rowLimit
        let me = db.a.me
        let rows = try await db.rows("/rest/v1/asides?select=\(Self.cols)&or=(visibility.eq.public,visibility.is.null,and(user_id.eq.\(me),publish_at.not.is.null))\(only.map { "&user_id=eq.\($0)" } ?? "")&order=created_at.desc&limit=\(limit)&offset=\(offset)")
        let muted = Set(try await db.rows("/rest/v1/member_mutes?user_id=eq.\(me)&select=muted_user_id").compactMap { $0["muted_user_id"] as? String })
        let top = rows.filter { ($0["thread_parent_id"] as? String) == nil && !muted.contains($0["user_id"] as? String ?? "") }
        let ids = top.compactMap { $0["id"] as? String }
        guard !ids.isEmpty else { return ([], rows.count) }
        let list = ids.joined(separator: ",")
        let qids = top.compactMap { $0["quote_of_id"] as? String }, eids = Set(top.compactMap { ($0["selected_edition_id"] as? String) ?? ($0["related_edition_id"] as? String) })
        async let L = db.rows("/rest/v1/aside_likes?aside_id=in.(\(list))&select=aside_id,user_id")
        async let C = db.rows("/rest/v1/comments?aside_id=in.(\(list))&select=aside_id")
        async let S = db.rows("/rest/v1/saved_posts?user_id=eq.\(me)&aside_id=in.(\(list))&select=aside_id")
        async let PO = db.rows("/rest/v1/polls?aside_id=in.(\(list))&select=id,aside_id,options,closes_at,poll_votes(user_id,option_index)")
        async let T = db.rows("/rest/v1/asides?thread_root_id=in.(\(list))&select=thread_root_id")
        async let Q = db.rowsIf(!qids.isEmpty, "/rest/v1/asides?id=in.(\(qids.joined(separator: ",")))&select=id,user_id,title,body")
        async let TG = db.rows("/rest/v1/aside_tags?aside_id=in.(\(list))&select=aside_id,tag")
        async let E = db.rowsIf(!eids.isEmpty, "/rest/v1/editions?id=in.(\(eids.joined(separator: ",")))&select=id,title,author,cover_url")
        let (likes, cs, saved, polls, conts, quotes, eds, tagRows) = try await (L, C, S, PO, T, Q, E, TG)
        func count(_ a: [[String: Any]], _ k: String, _ id: String) -> Int { a.filter { $0[k] as? String == id }.count }
        let out: [FPost] = top.map { r in
            let id = r["id"] as? String ?? "", body = r["body"] as? String ?? ""
            let photos = ((r["image_urls"] as? [String])?.isEmpty == false ? (r["image_urls"] as? [String] ?? []) : [r["thumbnail_url"] as? String].compactMap { $0 }).compactMap(URL.init(string:))
            let fmt = r["post_format"] as? String
            let article = fmt == "article" || (fmt == nil && body.split(whereSeparator: \.isWhitespace).count > 250)
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            let link = (r["link_url"] as? String).flatMap(URL.init(string:)) ?? detector?.firstMatch(in: body, range: NSRange(body.startIndex..., in: body))?.url
            let q = (r["quote_of_id"] as? String).flatMap { qid in quotes.first { $0["id"] as? String == qid } }
            let pr = polls.first { $0["aside_id"] as? String == id }
            let poll = pr.map { p -> FPoll in
                var v: [String: Int] = [:]; for x in (p["poll_votes"] as? [[String: Any]]) ?? [] { if let u = x["user_id"] as? String { v[u] = x["option_index"] as? Int ?? 0 } }
                return FPoll(id: p["id"] as? String ?? "", options: p["options"] as? [String] ?? [], closes: (p["closes_at"] as? String).map { parseDate($0) }, votes: v)
            }
            let eid = (r["selected_edition_id"] as? String) ?? (r["related_edition_id"] as? String)
            let book = eid.flatMap { e in eds.first { $0["id"] as? String == e } }.map { FBook(title: $0["title"] as? String ?? "", author: $0["author"] as? String, cover: ($0["cover_url"] as? String).flatMap(URL.init(string:)), id: $0["id"] as? String) }
            let audio = (r["audio_url"] as? String) != nil
            let kind = (r["publish_at"] as? String) != nil ? "Scheduled" : article ? "Article" : (r["quote_of_id"] as? String) != nil ? "Quote" : poll != nil ? "Poll" : audio ? "Voice note" : (r["aside_type"] as? String ?? "Reflection")
            return FPost(id: id, userId: r["user_id"] as? String ?? "", title: r["title"] as? String ?? "", subtitle: r["subtitle"] as? String ?? "", body: article ? body : quoteMarked(body, r["body_html"] as? String), kind: kind,
                         created: parseDate(r["created_at"]), edited: (r["edited_at"] as? String) != nil, publishAt: (r["publish_at"] as? String).map { parseDate($0) },
                         photos: article ? [] : photos, link: photos.isEmpty && !audio ? link : nil, article: article, audio: audio,
                         likes: count(likes, "aside_id", id), liked: likes.contains { $0["aside_id"] as? String == id && $0["user_id"] as? String == me },
                         replies: count(cs, "aside_id", id), saved: saved.contains { $0["aside_id"] as? String == id },
                         canReply: (r["allow_comments"] as? Bool ?? true) && (r["reply_policy"] as? String) != "none",
                         continuations: count(conts, "thread_root_id", id),
                         quoteId: q?["id"] as? String, quoteUser: q?["user_id"] as? String,
                         quoteText: q.map { (($0["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? ($0["title"] as? String ?? "") },
                         poll: poll, book: book, tags: tagRows.filter { $0["aside_id"] as? String == id }.compactMap { $0["tag"] as? String },
                         thumb: (r["thumbnail_url"] as? String).flatMap(URL.init(string:)))
        }
        return (out, rows.count)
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
        Task { @MainActor in try? await Task.sleep(nanoseconds: 5_000_000_000); if toast == t { toast = nil; undo = nil } }
    }
    private static func signedOut() -> NSError { NSError(domain: "LOTM", code: 2, userInfo: [NSLocalizedDescriptionKey: "You’re signed out."]) }
    /// Sends a change; on failure runs `back` and says what failed.
    @MainActor private func send(_ what: String, back: @escaping @MainActor () -> Void, _ run: (Supa) async throws -> Void) async {
        do { guard let a = await auth() else { throw Self.signedOut() }; try await run(Supa(a: a)) }
        catch { back(); say("Couldn’t \(what): \(error.localizedDescription)") }
        stash()
    }
    @MainActor private func flip(_ id: String, _ f: (inout FPost) -> Void) { if let k = posts.firstIndex(where: { $0.id == id }) { f(&posts[k]) } }

    @MainActor func like(_ p: FPost) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[k].liked.toggle(); posts[k].likes += posts[k].liked ? 1 : -1
        let on = posts[k].liked; if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        stash()
        await send(on ? "like it" : "take the like back", back: { [weak self] in self?.flip(p.id) { $0.liked = !on; $0.likes += on ? -1 : 1 } }) { db in
            if on { try await db.req("POST", "/rest/v1/aside_likes", json: ["aside_id": p.id, "user_id": db.a.me]) }
            else { try await db.req("DELETE", "/rest/v1/aside_likes?aside_id=eq.\(p.id)&user_id=eq.\(db.a.me)") }
        }
    }
    @MainActor func save(_ p: FPost) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[k].saved.toggle(); let on = posts[k].saved; UIImpactFeedbackGenerator(style: .light).impactOccurred()
        await send(on ? "save it" : "unsave it", back: { [weak self] in self?.flip(p.id) { $0.saved = !on } }) { db in
            if on { try await db.req("POST", "/rest/v1/saved_posts", json: ["aside_id": p.id, "user_id": db.a.me]) }
            else { try await db.req("DELETE", "/rest/v1/saved_posts?aside_id=eq.\(p.id)&user_id=eq.\(db.a.me)") }
        }
    }
    @MainActor func vote(_ p: FPost, _ i: Int) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }), var poll = posts[k].poll else { return }
        if let c = poll.closes, c < Date() { return }
        let mine = poll.votes[me]
        if mine == i { poll.votes[me] = nil } else { poll.votes[me] = i }
        posts[k].poll = poll; UISelectionFeedbackGenerator().selectionChanged()
        let me = self.me
        await send("record your vote", back: { [weak self] in self?.flip(p.id) { $0.poll?.votes[me] = mine } }) { db in
            if mine != nil { try await db.req("DELETE", "/rest/v1/poll_votes?poll_id=eq.\(poll.id)&user_id=eq.\(db.a.me)") }
            if mine != i { try await db.req("POST", "/rest/v1/poll_votes", json: ["poll_id": poll.id, "user_id": db.a.me, "option_index": i]) }
        }
    }

    /// The post's opening words, for a confirmation that says which post it is about.
    func opening(_ p: FPost) -> String {
        let src = p.showTitle ? p.title : p.body.replacingOccurrences(of: quoteMark, with: "")
        let words = src.split(whereSeparator: \.isWhitespace)
        let s = words.prefix(9).joined(separator: " ")
        return s.isEmpty ? (p.photos.isEmpty ? "this post" : "a photo post") : "“\(s)\(words.count > 9 ? "…" : "")”"
    }
    func author(_ p: FPost) -> String { p.userId == me ? "your" : ((people[p.userId]?.name).flatMap { $0.isEmpty ? nil : $0 + "’s" } ?? "this member’s") }

    /// The post leaves the feed at once and is deleted on the server only after the Undo window (5 seconds).
    /// The server keeps a copy for 30 days (Settings › Recently deleted). If the server refuses, the post comes back.
    @MainActor func delete(_ p: FPost) async {
        let at = posts.firstIndex { $0.id == p.id } ?? 0, mine = p.userId == me
        withAnimation(.snappy) { posts.removeAll { $0.id == p.id } }
        let putBack: @MainActor () -> Void = { [weak self] in
            guard let self, !self.posts.contains(where: { $0.id == p.id }) else { return }
            withAnimation(.snappy) { self.posts.insert(p, at: min(at, self.posts.count)) }
        }
        doomed[p.id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            do {
                guard let a = await self.auth() else { throw Self.signedOut() }
                let d = try await Supa(a: a).req("DELETE", "/rest/v1/asides?id=eq.\(p.id)", prefer: "return=representation")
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
    @MainActor func setReplies(_ p: FPost, on: Bool) async {
        guard let k = posts.firstIndex(where: { $0.id == p.id }) else { return }
        let was = posts[k].canReply
        posts[k].canReply = on
        await send("change who can reply", back: { [weak self] in self?.flip(p.id) { $0.canReply = was } }) { db in
            try await db.req("PATCH", "/rest/v1/asides?id=eq.\(p.id)", json: ["reply_policy": on ? "everyone" : "none", "allow_comments": on])
        }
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
