import SwiftUI
import PhotosUI
import WebKit

// The post composer, built natively so writing feels exactly like X and Threads: Apple's own text editing (selection,
// cursor, autocorrect), a bar that rides the keyboard, and the Photos picker. The app publishes the finished post itself
// (Publish, below), straight to the club's database: the web page is no longer in the way.

private extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255) }
}
private enum C {
    static let card = Color(hex: 0x414530), paper = Color(hex: 0x3b3e2a), ink = Color(hex: 0xf1eedd)
    static let muted = Color(hex: 0xc3c3a6), rule = Color(hex: 0x4d4f37), red = Color(hex: 0xe7907f), faint = Color(hex: 0x626546)
}
private let LIMIT = 100

struct DraftPost: Identifiable, Equatable {
    let id = UUID()
    var text = ""
    var images: [UIImage] = []
    /// Photos already on the server (a post being edited).
    var remote: [URL] = []
    var photoCount: Int { images.count + remote.count }
    static func == (a: DraftPost, b: DraftPost) -> Bool { a.id == b.id && a.text == b.text && a.images.count == b.images.count && a.remote == b.remote }
}

/// The words left once list and quote marks ("• ", "1. ", "> ") are taken away: a draft of marks alone is empty.
func wordsOnly(_ t: String) -> String {
    t.split(separator: "\n").map { $0.replacingOccurrences(of: #"^(\s*(•|>|\d+\.(?=\s|$)))+\s*"#, with: "", options: .regularExpression) }
        .joined().trimmingCharacters(in: .whitespacesAndNewlines)
}
private func words(_ t: String) -> Int { t.split(whereSeparator: { $0.isWhitespace }).count }
/// Split after the first n words, keeping the writer's own spacing and line breaks.
private func split(_ t: String, after n: Int) -> (String, String) {
    var count = 0, inWord = false, cut = t.endIndex
    for i in t.indices {
        let ws = t[i].isWhitespace
        if !ws && !inWord { count += 1; if count == n + 1 { cut = i; break } }
        inWord = !ws
    }
    let trim = { (s: Substring) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
    return (trim(t[..<cut]), trim(t[cut...]))
}
private extension UIImage {
    /// Photos go up at most 2048 px on the long side, as JPEG.
    func dataURL() -> String? {
        let longSide = max(size.width, size.height), scale = min(1, 2048 / max(longSide, 1))
        let out = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let img = UIGraphicsImageRenderer(size: out, format: fmt).image { _ in draw(in: CGRect(origin: .zero, size: out)) }
        return img.jpegData(compressionQuality: 0.82).map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }
}

private struct CamTarget: Identifiable { let id: UUID }
/// The post being quoted: shown under the new post's words, and linked from it (quote_of_id).
struct QuotedPost: Equatable { let id: String, name: String, avatar: URL?, text: String }
struct ComposeBook: Identifiable, Equatable { var id: String { title }; let title: String, author: String?, cover: URL? }

final class ComposeModel: ObservableObject {
    @Published var posts: [DraftPost]
    @Published var policy: String
    @Published var busy = false
    @Published var error: String?
    let name: String, avatar: URL?
    // the first post's extras, as in the web composer
    @Published var link = ""
    @Published var quote: String? = nil
    @Published var book: ComposeBook? = nil
    @Published var tags: [String] = []
    @Published var poll: [String]? = nil
    @Published var pollDays = 3
    @Published var pollEnds: Date? = nil
    /// Where this goes: out to the feed, or into your private notebook. One composer serves both.
    @Published var toNotes = false
    @Published var noteTitle = ""
    /// Set when an existing post is being edited (its id): the writer opens filled in, and Save updates that post.
    @Published var editing: String? = nil
    /// Set when quoting a post: the new post carries it.
    @Published var quoting: QuotedPost? = nil
    @Published var loading = false
    /// The saved draft this writing came from or goes to (post_drafts, shared with the website): deleted once posted.
    var draftId: String? = nil
    var auth: () async -> SupaAuth? = { nil }
    var close: () -> Void = {}
    var article: () -> Void = {}
    private static let key = "lotm.nativeDraft"

    init(name: String, avatar: URL?, editing: String? = nil, quoting: QuotedPost? = nil, draft: String? = nil) {
        self.name = name; self.avatar = avatar; self.editing = editing; self.quoting = quoting; self.draftId = draft
        // An unsent draft (its words; photos aren't kept) comes back the next time (not when editing, quoting or opening a saved draft).
        let saved = editing == nil && quoting == nil && draft == nil ? UserDefaults.standard.dictionary(forKey: Self.key) : nil
        let texts = (saved?["texts"] as? [String]) ?? []
        posts = texts.isEmpty ? [DraftPost()] : texts.map { DraftPost(text: $0) }
        // who can reply is chosen for each post: it starts at everyone, never at a choice left over from an earlier post
        policy = "everyone"
    }
    var hasContent: Bool { posts.contains { !wordsOnly($0.text).isEmpty || $0.photoCount > 0 } || !(quote ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    var canPost: Bool { hasContent && !busy && !loading && (toNotes || !posts.contains { words($0.text) > LIMIT }) }
    private var local: Bool { editing == nil && quoting == nil && draftId == nil }
    func saveDraft() { if local { UserDefaults.standard.set(["texts": posts.map(\.text)], forKey: Self.key) } }
    func clearDraft() { if local { UserDefaults.standard.removeObject(forKey: Self.key) } }

    /// Keeps the writing in Drafts (post_drafts, the same list the website shows): photos go up first. Closes at once;
    /// if the save fails the words stay on the phone and come back the next time the writer opens.
    func keepDraft() {
        let parts = posts, q = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines), link = link.trimmingCharacters(in: .whitespaces)
        let tags = allTags, id = draftId ?? UUID().uuidString.lowercased(), fallback = ["texts": posts.map(\.text)] as [String: Any]
        let key = Self.key, auth = self.auth
        close()
        Task { @MainActor in
            do {
                guard let a = await auth() else { throw Publish.fail("signed out") }
                let db = Supa(a: a)
                var images = parts.flatMap { $0.remote.map(\.absoluteString) }
                for img in parts.flatMap(\.images) { images.append(try await db.upload(img)) }
                let text = parts.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                let body = [text, q.isEmpty ? "" : "\u{201C}\(q)\u{201D}"].filter { !$0.isEmpty }.joined(separator: "\n\n")
                let html = Publish.html(text) + (q.isEmpty ? "" : "<blockquote>\(Publish.html(q))</blockquote>")
                let nul = { (v: String?) -> Any in v.map { $0 as Any } ?? NSNull() }
                let row: [String: Any] = ["id": id, "user_id": a.me, "title": NSNull(), "subtitle": NSNull(), "body": nul(body.isEmpty ? nil : body), "body_html": html,
                                          "link_url": nul(link.isEmpty ? nil : link), "aside_type": "Reflection", "tags": tags.joined(separator: ","),
                                          "thumbnail_url": nul(images.first), "image_urls": images.isEmpty ? NSNull() as Any : images as Any, "post_format": "post",
                                          "updated_at": ISO8601DateFormatter().string(from: Date())]
                try await db.req("POST", "/rest/v1/post_drafts?on_conflict=id", json: row, prefer: "resolution=merge-duplicates,return=minimal")
                UserDefaults.standard.removeObject(forKey: key)
                NotificationCenter.default.post(name: .lotmDraftsChanged, object: nil)
            } catch {
                UserDefaults.standard.set(fallback, forKey: key)
            }
        }
    }
    /// Fills the writer with a saved draft: its words (a quoted passage apart), photos, link and topics.
    @MainActor func loadDraft() async {
        guard let id = draftId else { return }
        loading = true; defer { loading = false }
        do {
            guard let a = await auth() else { throw Publish.fail("You’re signed out.") }
            guard let r = try await Supa(a: a).rows("/rest/v1/post_drafts?id=eq.\(id)&select=body,body_html,link_url,tags,thumbnail_url,image_urls").first else { throw Publish.fail("This draft was deleted.") }
            let (text, q) = Self.unquote(r["body"] as? String ?? "", html: r["body_html"] as? String ?? "")
            quote = q
            let urls = ((r["image_urls"] as? [String])?.isEmpty == false ? (r["image_urls"] as? [String] ?? []) : [r["thumbnail_url"] as? String].compactMap { $0 }).compactMap(URL.init(string:))
            posts = [DraftPost(text: text, remote: urls)]
            link = r["link_url"] as? String ?? ""
            tags = (r["tags"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        } catch {
            self.error = error.localizedDescription
        }
    }
    /// The app writes a quoted passage as the last paragraph, in curly quotes, and as a <blockquote> in the HTML.
    static func unquote(_ body: String, html: String) -> (String, String?) {
        var text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if html.contains("<blockquote>"), let cut = text.range(of: "\n\n\u{201C}", options: .backwards), text.hasSuffix("\u{201D}") {
            let q = String(text[cut.upperBound..<text.index(before: text.endIndex)]); text = String(text[..<cut.lowerBound]); return (text, q)
        } else if text.hasPrefix("\u{201C}"), text.hasSuffix("\u{201D}"), html.hasPrefix("<p></p><blockquote>") || html.hasPrefix("<blockquote>") {
            return ("", String(text.dropFirst().dropLast()))
        }
        return (text, nil)
    }
    /// Fills the writer with the post being edited: its words (a quoted passage apart), photos, link, book, topics, who can reply.
    @MainActor func loadEdit() async {
        guard let id = editing else { return }
        loading = true; defer { loading = false }
        do {
            guard let a = await auth() else { throw Publish.fail("You’re signed out.") }
            let db = Supa(a: a)
            async let P = db.rows("/rest/v1/asides?id=eq.\(id)&select=body,body_html,link_url,thumbnail_url,image_urls,reply_policy,allow_comments,selected_edition_id,related_edition_id")
            async let T = db.rows("/rest/v1/aside_tags?aside_id=eq.\(id)&select=tag")
            let (rows, tagRows) = try await (P, T)
            guard let r = rows.first else { throw Publish.fail("This post was deleted.") }
            let (text, q) = Self.unquote(r["body"] as? String ?? "", html: r["body_html"] as? String ?? "")
            quote = q
            let urls = ((r["image_urls"] as? [String])?.isEmpty == false ? (r["image_urls"] as? [String] ?? []) : [r["thumbnail_url"] as? String].compactMap { $0 }).compactMap(URL.init(string:))
            posts = [DraftPost(text: text, remote: urls)]
            link = r["link_url"] as? String ?? ""
            policy = (r["reply_policy"] as? String) == "none" || (r["allow_comments"] as? Bool) == false ? "none" : "everyone"
            tags = tagRows.compactMap { $0["tag"] as? String }
            if let eid = (r["selected_edition_id"] as? String) ?? (r["related_edition_id"] as? String),
               let e = try? await db.rows("/rest/v1/editions?id=eq.\(eid)&select=title,author,cover_url").first {
                book = ComposeBook(title: e["title"] as? String ?? "", author: e["author"] as? String, cover: (e["cover_url"] as? String).flatMap(URL.init(string:)))
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
    /// Saves the edited post (one call: edit_post), then closes.
    private func saveEdit(_ id: String) {
        busy = true; error = nil
        let p = posts[0], q = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines), policy = self.policy, link = self.link, tags = allTags, book = self.book
        Task { @MainActor in
            do {
                guard let a = await self.auth() else { throw Publish.fail("You’re signed out. Sign in, then save again.") }
                let db = Supa(a: a)
                let text = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !wordsOnly(text).isEmpty || p.photoCount > 0 || !q.isEmpty else { throw Publish.fail("Write something first") }
                var images = p.remote.map(\.absoluteString)
                for img in p.images { images.append(try await db.upload(img)) }
                let body = [text, q.isEmpty ? "" : "\u{201C}\(q)\u{201D}"].filter { !$0.isEmpty }.joined(separator: "\n\n")
                let html = Publish.html(text) + (q.isEmpty ? "" : "<blockquote>\(Publish.html(q))</blockquote>")
                let eid = try await Publish.edition(db, book.map { ($0.title, $0.author, $0.cover?.absoluteString) })
                let edition: Any = eid.map { $0 as Any } ?? NSNull()
                let args: [String: Any] = ["p_id": id, "p_body": body, "p_body_html": html, "p_link": link.trimmingCharacters(in: .whitespaces),
                                           "p_images": images, "p_policy": policy, "p_edition": edition, "p_tags": tags,
                                           "p_mentions": Publish.mentioned(body, me: a.me)]
                try await db.req("POST", "/rest/v1/rpc/edit_post", json: args)
                self.busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.success); self.close()
                NotificationCenter.default.post(name: .lotmFeedChanged, object: nil)
            } catch {
                self.busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.error); self.error = error.localizedDescription
            }
        }
    }

    /// Cancel → Delete: the writing goes, and a saved draft leaves Drafts.
    func discard() {
        clearDraft(); close()
        guard draftId != nil else { return }
        Task { @MainActor in if let a = await self.auth() { await self.dropDraft(a) } }
    }
    /// A saved draft, once posted, leaves Drafts.
    @MainActor private func dropDraft(_ a: SupaAuth) async {
        guard let id = draftId else { return }
        _ = try? await Supa(a: a).req("DELETE", "/rest/v1/post_drafts?id=eq.\(id)")
        NotificationCenter.default.post(name: .lotmDraftsChanged, object: nil)
    }
    /// The topics: any chosen before, and every #word typed into the writing.
    private var allTags: [String] { var t = tags; for h in hashtags(posts.map(\.text).joined(separator: "\n")) where !t.contains(h) { t.append(h) }; return t }
    /// Kept in the notebook instead: the words as a thought (or, with a passage, a quote), with its photo, book, topics and link.
    private func saveNote() {
        busy = true; error = nil
        var n = NNote(id: "")
        let qt = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        n.kind = qt.isEmpty ? "thought" : "quote"; n.quotation = qt
        n.body = posts.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        n.bookTitle = book?.title ?? ""; n.bookAuthor = book?.author ?? ""; n.bookCover = book?.cover?.absoluteString
        n.tags = allTags; n.source = link.trimmingCharacters(in: .whitespaces)
        let photo = posts.flatMap(\.images).first
        Task { @MainActor in
            let notes = NotesModel.shared
            if let photo { n.image = await notes.upload(photo) }
            if await notes.save(n, new: true) {
                UINotificationFeedbackGenerator().notificationOccurred(.success); self.noteTitle = ""; self.clearDraft(); self.close()
                if let a = await self.auth() { await self.dropDraft(a) }
            }
            else { self.error = notes.toast ?? "The note couldn’t be saved." }
            self.busy = false
        }
    }
    func post() {
        guard canPost else { return }
        if let id = editing { saveEdit(id); return }
        if toNotes { saveNote(); return }
        busy = true; error = nil
        var extras = Publish.Extras(link: link, quote: quote ?? "", tags: allTags)
        extras.quoteOf = quoting?.id
        if let b = book { extras.book = (b.title, b.author, b.cover?.absoluteString) }
        if let p = poll { extras.poll = (p, pollEnds.map { max(600, $0.timeIntervalSinceNow) / 86400 } ?? Double(pollDays)) }
        let parts = posts.map { ($0.text, $0.images) }, policy = self.policy
        Task { @MainActor in
            do {
                guard let a = await self.auth() else { throw Publish.fail("You’re signed out. Sign in, then post again.") }
                _ = try await Publish.post(Supa(a: a), parts: parts, policy: policy, extras: extras)
                self.busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.success); self.clearDraft(); self.close()
                await self.dropDraft(a)
                NotificationCenter.default.post(name: .lotmFeedChanged, object: nil)
            } catch {
                self.busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.error); self.error = error.localizedDescription
            }
        }
    }
}

struct ComposeView: View {
    @ObservedObject var m: ComposeModel
    @State private var focus: UUID?
    @State private var confirmCancel = false
    @State private var choosingPolicy = false
    @State private var sheet: ComposeSheet?
    @State private var cameraFor: UUID?

    private var current: DraftPost { m.posts.first { $0.id == focus } ?? m.posts[0] }
    /// The post the tools act on: the one being written, else the one written in last, else the latest.
    private var target: DraftPost { m.posts.first { $0.id == (focus ?? lastFocus) } ?? m.posts[m.posts.count - 1] }
    @State private var lastFocus: UUID?
    @State private var picks: [PhotosPickerItem] = []
    private func barTool(_ n: String) -> some View { GlyphView(n: n, s: 24).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle()) }

    var body: some View {
        VStack(spacing: 0) {
            // top bar
            ZStack {
                // One composer for both: out to the feed, or into your private notebook.
                if m.editing != nil || m.quoting != nil { Text(m.editing != nil ? "Edit post" : "Quote").font(.sans(16, .semibold)).foregroundStyle(C.ink) } else {
                HStack(spacing: 0) {
                    ForEach([false, true], id: \.self) { notes in
                        let on = m.toNotes == notes
                        Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.snappy(duration: 0.22)) { m.toNotes = notes } } label: {
                            Text(notes ? "Note" : "Post").font(.sans(14, on ? .bold : .regular)).foregroundStyle(C.ink).frame(width: 62, height: 30)
                                .background(Capsule().fill(on ? Color(hex: 0x50533a) : .clear)).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier(notes ? "compose-kind-note" : "compose-kind-post")
                    }
                }
                .padding(2).background(Capsule().fill(Color(hex: 0x0c0e08).opacity(0.18)))
                }
                HStack {
                    Button("Cancel") { flushTyping(); if m.hasContent && !m.loading { confirmCancel = true } else { m.close() } }
                        .font(.sans(17)).foregroundStyle(C.ink)
                    Spacer()
                    // (Articles are set aside for now: there is no way into the article editor from here.)
                    Color.clear.frame(width: 60, height: 32)
                }
            }
            .padding(.horizontal, 16).frame(height: 54)
            .overlay(alignment: .bottom) { C.rule.frame(height: 0.5) }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // editing: the writer appears once the post's words are in (so the cursor starts after them)
                        if !m.loading { ForEach($m.posts) { $p in
                            let i = m.posts.firstIndex(where: { $0.id == p.id }) ?? 0
                            PostRow(post: $p, index: i, name: m.name, avatar: m.avatar, showLine: true, focus: $focus,
                                    remove: i > 0 ? { withAnimation(.snappy) { m.posts.removeAll { $0.id == p.id } } } : nil,
                                    splitOver: { flushTyping(); let (a, b) = split(p.text, after: LIMIT); p.text = a
                                                 let n = DraftPost(text: b); m.posts.insert(n, at: i + 1); focus = n.id },
                                    m: m, openSheet: { focus = nil; sheet = $0 }, camera: { cameraFor = p.id })
                                .id(p.id)
                        } }
                        Color.clear.frame(height: 24).id("foot")
                    }
                    .padding(.top, 16)
                }
                // The keyboard stays while the page is scrolled, as in X: Cancel or Post puts it away.
                .scrollDismissesKeyboard(.never)
                // typing at the end of the last post keeps that line clear of the bars pinned below
                .onReceive(NotificationCenter.default.publisher(for: .lotmTypedAtEnd)) { _ in if (focus ?? lastFocus) == m.posts.last?.id { proxy.scrollTo("foot", anchor: .bottom) } }
            }
        }
        .background(C.card.ignoresSafeArea())
        // The bottom bar sits on the keyboard and moves with it, as in X and Threads.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
            HStack(spacing: 0) {
                PhotosPicker(selection: $picks, maxSelectionCount: max(1, 10 - target.photoCount), matching: .images) { barTool("image") }.disabled(target.photoCount >= 10)
                Button { cameraFor = target.id } label: { barTool("camera") }
                Button { focus = nil; sheet = .link } label: { barTool("link") }.foregroundStyle(m.link.isEmpty ? C.muted : C.ink)
                Button { if m.quote == nil { withAnimation(.snappy) { m.quote = "" } } } label: { barTool("quote2") }.foregroundStyle(m.quote == nil ? C.muted : C.ink)
                Button { focus = nil; sheet = .book } label: { barTool("book") }.foregroundStyle(m.book == nil ? C.muted : C.ink)
                Button { if focus == nil { focus = target.id }; insertTool("#") } label: { barTool("hash") }
                if !m.toNotes && m.editing == nil { Button { withAnimation(.snappy) { if m.poll == nil { m.poll = ["", ""] } } } label: { barTool("pollbars") }.foregroundStyle(m.poll == nil ? C.muted : C.ink).accessibilityLabel("Poll") }
                Button { listTool("bullet") } label: { Image(systemName: "list.bullet").font(.system(size: 19)).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle()) }.accessibilityLabel("Bullet list")
                Button { listTool("number") } label: { Image(systemName: "list.number").font(.system(size: 19)).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle()) }.accessibilityLabel("Numbered list")
                if !m.toNotes && m.editing == nil {
                    let canAdd = !(m.posts.last?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) || (m.posts.last?.images.isEmpty == false)
                    Button {
                        flushTyping(); guard canAdd else { return }
                        let n = DraftPost(); withAnimation(.snappy) { m.posts.append(n) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = n.id }
                    } label: { Image(systemName: "plus.circle").font(.system(size: 21)).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle()) }
                    .opacity(canAdd ? 1 : 0.4).accessibilityLabel("Add to thread")
                }
            }
            .foregroundStyle(C.muted).buttonStyle(.plain).padding(.horizontal, 8)
            .background(C.card).overlay(alignment: .top) { C.rule.frame(height: 0.5) }
            .onChange(of: focus) { _, f in if let f { lastFocus = f } }
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                let id = target.id
                Task {
                    var out: [UIImage] = []
                    for it in items { if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) { out.append(img) } }
                    await MainActor.run { if let k = m.posts.firstIndex(where: { $0.id == id }) { withAnimation(.snappy) { m.posts[k].images.append(contentsOf: out.prefix(10 - m.posts[k].photoCount)) } }; picks = [] }
                }
            }
            MentionBar(text: Binding(get: { current.text }, set: { v in if let k = m.posts.firstIndex(where: { $0.id == current.id }) { m.posts[k].text = v } })).background(C.card)
            HStack(spacing: 12) {
                // Who can reply: the button opens the two choices; nothing changes until one is picked.
                Button { UISelectionFeedbackGenerator().selectionChanged(); choosingPolicy = true } label: {
                    let off = m.policy == "none"
                    HStack(spacing: 6) {
                        GlyphView(n: off ? "mute" : "reply", s: 15, w: 2)
                        Text(off ? "No one can reply" : "Anyone can reply").font(.sans(14, .semibold)).contentTransition(.opacity)
                    }
                    .foregroundStyle(off ? C.muted : C.ink).padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(off ? .clear : Color(hex: 0x50533a)))
                    .overlay(Capsule().stroke(Color(hex: 0x50533a), lineWidth: 1))
                }
                .accessibilityLabel(m.policy == "none" ? "No one can reply. Tap to choose." : "Anyone can reply. Tap to choose.").accessibilityIdentifier("compose-policy")
                .confirmationDialog("Who can reply?", isPresented: $choosingPolicy, titleVisibility: .visible) {
                    Button("Anyone in the club" + (m.policy == "none" ? "" : " ✓")) { withAnimation(.snappy(duration: 0.2)) { m.policy = "everyone" } }
                    Button("No one: replies off" + (m.policy == "none" ? " ✓" : "")) { withAnimation(.snappy(duration: 0.2)) { m.policy = "none" } }
                    Button("Cancel", role: .cancel) {}
                }
                .opacity(m.toNotes ? 0 : 1).disabled(m.toNotes)
                .overlay(alignment: .leading) { if m.toNotes { HStack(spacing: 6) { Image(systemName: "lock.fill").font(.system(size: 11)); Text("Only you see this").font(.sans(14, .semibold)) }.foregroundStyle(C.muted).fixedSize() } }
                Spacer(minLength: 8)
                let n = words(current.text)
                Text("\(n)/\(LIMIT)").font(.sans(14).monospacedDigit())
                    .foregroundStyle(n > LIMIT ? C.red : n > LIMIT - 30 ? C.ink : C.muted).opacity(m.toNotes ? 0 : 1)
                Button {
                    // End editing first (the keyboard commits its last word), then copy what is on screen into the post and send
                    // a beat later. Sending straight away once posted only the first word of what had been typed.
                    flushTyping(); focus = nil
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { flushTyping(); DispatchQueue.main.async { m.post() } }
                } label: {
                    Group { if m.busy { ProgressView().tint(C.paper) } else { Text(m.toNotes || m.editing != nil ? "Save" : "Post").font(.sans(16, .semibold)) } }
                        .frame(minWidth: 44).padding(.horizontal, 18).frame(height: 38)
                        .foregroundStyle(m.canPost ? C.paper : C.faint)
                        .background(Capsule().fill(m.canPost ? C.ink : .clear))
                        .overlay(Capsule().stroke(m.canPost ? .clear : Color(hex: 0x50533a), lineWidth: 1))
                }
                .disabled(!m.canPost).accessibilityIdentifier("compose-send")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(C.card)
            .overlay(alignment: .top) { C.rule.frame(height: 0.5) }            }
        }
        .tint(C.ink)
        .preferredColorScheme(.dark)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = m.posts.last?.id } }
        // editing: the post's own words replace the empty first post once they arrive; the keyboard comes back to them
        .onChange(of: m.loading) { was, still in if was && !still { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = m.posts.last?.id } } }
        .overlay { if m.loading { ProgressView().tint(C.ink).accessibilityIdentifier("compose-loading") } }
        // The draft is kept a moment after the typing pauses, not on every letter.
        .task(id: m.posts.map(\.text)) { try? await Task.sleep(nanoseconds: 700_000_000); if !Task.isCancelled { m.saveDraft() } }
        .confirmationDialog("", isPresented: $confirmCancel, titleVisibility: .hidden) {
            if m.editing != nil {
                Button("Discard changes", role: .destructive) { m.close() }
                Button("Keep editing", role: .cancel) {}
            } else {
                Button(m.draftId != nil ? "Delete draft" : "Delete post", role: .destructive) { m.discard() }
                Button("Save draft") { m.keepDraft() }
                Button("Keep writing", role: .cancel) {}
            }
        }
        .alert(m.toNotes || m.editing != nil ? "Couldn’t save" : "Couldn’t post", isPresented: Binding(get: { m.error != nil }, set: { if !$0 { m.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(m.error ?? "") }
        .interactiveDismissDisabled(m.hasContent)
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .link: LinkSheet(m: m)
                case .book: BookSheet(m: m)
                case .tags: TagSheet(m: m)
                }
            }
            .presentationDetents(s == .link ? [.medium] : [.medium, .large])
        }
        .fullScreenCover(item: Binding(get: { cameraFor.map { CamTarget(id: $0) } }, set: { cameraFor = $0?.id })) { t in
            CameraPicker { img in
                if let img, let k = m.posts.firstIndex(where: { $0.id == t.id }) { m.posts[k].images.append(img) }
                cameraFor = nil
            }
            .ignoresSafeArea()
        }
    }
}

private struct PostRow: View {
    @Binding var post: DraftPost
    let index: Int, name: String, avatar: URL?, showLine: Bool
    @Binding var focus: UUID?
    let remove: (() -> Void)?
    let splitOver: () -> Void
    @ObservedObject var m: ComposeModel
    let openSheet: (ComposeSheet) -> Void
    let camera: () -> Void
    @FocusState private var quoteFocus: Bool
    @FocusState private var titleFocus: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                Avatar(url: avatar, name: name, size: 40)
                if showLine { C.rule.frame(width: 2).frame(maxHeight: .infinity).clipShape(Capsule()) }
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(name).font(.sans(17, .semibold)).foregroundStyle(C.ink)
                    Spacer()
                    if let remove { Button(action: remove) { Text("×").font(.sans(20)).foregroundStyle(C.muted).frame(width: 28, height: 28).hit44(28, 28) } }
                }
                // Apple's own text view: as the writing grows, the page keeps the cursor's line above the keyboard.
                WriteField(text: $post.text, hint: index == 0 ? (m.quoting != nil ? "Add a comment" : "What’s on your mind?") : "Say more…", size: 20, active: focus == post.id,
                           onFocus: { on in let id = post.id; DispatchQueue.main.async { if on { focus = id } else if focus == id { focus = nil } } })
                    .padding(.trailing, 14)      // room between the words and the edge of the screen
                if index == 0 { extras }
                if index == 0, let q = m.quoting { QuotedCard(q: q).padding(.top, 8) }
                if post.photoCount > 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(post.remote.enumerated()), id: \.element) { k, u in
                                NetImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x444530) }
                                    .frame(width: post.photoCount > 1 ? 150 : 260, height: post.photoCount > 1 ? 190 : 300).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(C.rule, lineWidth: 1))
                                    .overlay(alignment: .topTrailing) {
                                        Button { withAnimation(.snappy) { _ = post.remote.remove(at: k) } } label: {
                                            Text("×").font(.sans(16)).foregroundStyle(.white).frame(width: 26, height: 26).background(Circle().fill(Color(rgb: 0x0a0c06, 0.72)))
                                        }.padding(6).accessibilityLabel("Remove photo")
                                    }
                            }
                            ForEach(Array(post.images.enumerated()), id: \.offset) { k, img in
                                Image(uiImage: img).resizable().scaledToFill()
                                    .frame(width: post.photoCount > 1 ? 150 : 260, height: post.photoCount > 1 ? 190 : 300).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(C.rule, lineWidth: 1))
                                    .overlay(alignment: .topTrailing) {
                                        Button { withAnimation(.snappy) { _ = post.images.remove(at: k) } } label: {
                                            Text("×").font(.sans(16)).foregroundStyle(.white).frame(width: 26, height: 26).background(Circle().fill(Color(rgb: 0x0a0c06, 0.72)))
                                        }.padding(6)
                                    }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                let n = words(post.text)
                if n > LIMIT && !m.toNotes && m.editing != nil {
                    Text("Over \(LIMIT) words: shorten it to save").font(.sans(15, .semibold)).foregroundStyle(C.red).padding(.top, 4)
                } else if n > LIMIT && !m.toNotes {
                    Button(action: splitOver) {
                        Text("Over \(LIMIT) words — continue as a thread").font(.sans(15, .semibold)).foregroundStyle(C.red)
                    }.padding(.top, 4)
                }
                Color.clear.frame(height: 14)
            }
        }
        .padding(.horizontal, 16)
    }

    // A quoted passage, the tagged book, topics, a poll and a link card: the first post's extras.
    @ViewBuilder private var extras: some View {
        if let q = m.quote {
            HStack(alignment: .top, spacing: 0) {
                C.ink.frame(width: 3)
                TextField("Quote a passage", text: Binding(get: { q }, set: { m.quote = $0 }), axis: .vertical)
                    .font(.serif(20, italic: true)).foregroundStyle(C.ink).focused($quoteFocus).padding(.leading, 14)
                Button { quoteFocus = false; m.quote = nil; let id = post.id; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focus = id } } label: {
                    Text("×").font(.sans(15)).foregroundStyle(C.ink).frame(width: 24, height: 24).background(Circle().fill(Color(rgb: 0x0c0e08, 0.08)))
                }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
            .onAppear { if q.isEmpty { quoteFocus = true } }
        }
        if let b = m.book {
            HStack(spacing: 10) {
                NetImage(url: b.cover) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0xc9c7af) }.frame(width: 26, height: 38).clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 1) {
                    Text(b.title).font(.serif(14, italic: true)).foregroundStyle(C.ink)
                    Text([b.author, "tagged book"].compactMap { $0 }.joined(separator: " · ")).font(.sans(12)).foregroundStyle(C.muted)
                }
                Spacer(minLength: 0)
                Button { m.book = nil } label: { Text("×").font(.sans(16)).foregroundStyle(C.ink).frame(width: 28, height: 28).hit44(28, 28).background(Circle().fill(Color(rgb: 0x0c0e08, 0.08))) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x444530))).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(rgb: 0x54563c)))
            .padding(.top, 8)
        }
        if let p = m.poll { pollEditor(p) }
        if !m.tags.isEmpty {
            HStack(spacing: 10) { ForEach(m.tags, id: \.self) { t in Button { m.tags.removeAll { $0 == t } } label: { Text("#\(t) ×").font(.sans(13)).foregroundStyle(Color(rgb: 0xd0ceb9)) } } }.padding(.top, 6)
        }
        if let u = URL(string: m.link.trimmingCharacters(in: .whitespaces)), !m.link.isEmpty {
            LinkCard(url: u).overlay(alignment: .topTrailing) {
                Button { m.link = "" } label: { Text("×").font(.sans(15)).foregroundStyle(.white).frame(width: 26, height: 26).hit44(26, 26).background(Circle().fill(Color(rgb: 0x0a0c06, 0.72))) }.padding(8)
            }
            .padding(.top, 8)
        }
    }
    private func pollEditor(_ p: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(p.indices, id: \.self) { i in
                TextField("Choice \(i + 1)", text: Binding(get: { m.poll?[safe: i] ?? "" }, set: { v in if m.poll != nil, i < m.poll!.count { m.poll![i] = v } }))
                    .font(.sans(15)).foregroundStyle(C.ink).padding(.horizontal, 12).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(rgb: 0x3b3e2a))).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(rgb: 0x50533a)))
            }
            PollEndPicker(days: $m.pollDays, custom: $m.pollEnds).padding(.top, 4)
            HStack(spacing: 8) {
                if p.count < 4 { Button("Add choice") { m.poll?.append("") }.buttonStyle(SmallGhost()) }
                Spacer()
                Button("Remove") { withAnimation(.snappy) { m.poll = nil } }.buttonStyle(SmallGhost())
            }
        }
        .padding(12).overlay(RoundedRectangle(cornerRadius: 14).stroke(C.rule)).padding(.top, 8)
    }

}

/// The quoted post, as it will show under the new one.
private struct QuotedCard: View {
    let q: QuotedPost
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) { Avatar(url: q.avatar, name: q.name, size: 20); Text(q.name).font(.sans(14, .semibold)).foregroundStyle(C.ink) }
            Text(q.text).font(.serif(16)).foregroundStyle(C.ink).lineLimit(4).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x444530))).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(rgb: 0x54563c)))
        .accessibilityElement(children: .combine).accessibilityIdentifier("compose-quoted")
    }
}

private struct SmallGhost: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.sans(14)).foregroundStyle(C.ink).padding(.horizontal, 12).frame(height: 32).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(rgb: 0x50533a))).opacity(c.isPressed ? 0.7 : 1)
    }
}
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

enum ComposeSheet: String, Identifiable { case link, book, tags; var id: String { rawValue } }

/// Add a link: the post shows its card.
private struct LinkSheet: View {
    @ObservedObject var m: ComposeModel
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var f: Bool
    private var fixed: String { let t = draft.trimmingCharacters(in: .whitespaces); return t.isEmpty ? "" : (t.lowercased().hasPrefix("http") ? t : "https://" + t) }
    private var ok: Bool { fixed.range(of: #"^https?://[^/\s]+\.[^/\s]{2,}"#, options: .regularExpression) != nil }
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a link").font(.serif(20, .semibold)).foregroundStyle(C.ink)
                TextField("", text: $draft, prompt: Text("Paste or type a web address").foregroundColor(C.muted)).focused($f)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit { if ok { m.link = fixed; dismiss() } }
                    .font(.sans(16)).foregroundStyle(C.ink).padding(.horizontal, 12).frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x3b3e2a))).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(rgb: 0x50533a)))
                if ok, let u = URL(string: fixed) { LinkCard(url: u) }
                Button { m.link = fixed; dismiss() } label: { Text(m.link.isEmpty ? "Add link" : "Update link").font(.sans(16, .semibold)).foregroundStyle(C.paper).frame(maxWidth: .infinity).frame(height: 48).background(RoundedRectangle(cornerRadius: 14).fill(ok ? C.ink : C.muted.opacity(0.4))) }.disabled(!ok)
                if !m.link.isEmpty { Button { m.link = ""; dismiss() } label: { Text("Remove link").font(.sans(16)).foregroundStyle(C.ink).frame(maxWidth: .infinity).frame(height: 44) } }
            }
            .padding(.horizontal, 20)
        }
        .onAppear { draft = m.link; f = true }
    }
}

/// Tag a book from your library, the club's books and books read.
private struct BookSheet: View {
    @ObservedObject var m: ComposeModel
    @State private var q = ""
    @State private var books: [ComposeBook] = []
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tag a book").font(.serif(20, .semibold)).foregroundStyle(C.ink).padding(.horizontal, 20)
                TextField("", text: $q, prompt: Text("Search your library").foregroundColor(C.muted)).font(.sans(16)).foregroundStyle(C.ink)
                    .padding(.horizontal, 12).frame(height: 44).background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x3b3e2a))).padding(.horizontal, 20)
                Card14 {
                    ForEach(Array(books.filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || ($0.author ?? "").localizedCaseInsensitiveContains(q) }.enumerated()), id: \.element.id) { k, b in
                        if k > 0 { GroupLine() }
                        Button { m.book = b; Haptic.tap(); dismiss() } label: {
                            HStack(spacing: 12) {
                                NetImage(url: b.cover) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x9c5463) }.frame(width: 30, height: 44).clipShape(RoundedRectangle(cornerRadius: 3))
                                VStack(alignment: .leading, spacing: 1) { Text(b.title).font(.serif(16)).foregroundStyle(C.ink).multilineTextAlignment(.leading); if let a = b.author { Text(a).font(.sans(12)).foregroundStyle(C.muted) } }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .task { await load() }
    }
    @MainActor private func load() async {
        guard let a = await m.auth() else { return }; let db = Supa(a: a)
        async let R = db.rows("/rest/v1/current_reads?user_id=eq.\(a.me)&select=custom_title,custom_author,custom_cover_url,editions(title,author,cover_url)")
        async let U = db.rows("/rest/v1/club_updates?select=book_title,book_author,cover_url&order=created_at.desc&limit=40")
        async let B = db.rows("/rest/v1/books_read?select=title,author,cover_url")
        guard let res = try? await (R, U, B) else { return }
        let (r, u, b) = res
        var seen = Set<String>(), out: [ComposeBook] = []
        func add(_ t: String?, _ au: String?, _ c: String?) {
            guard let t, !t.isEmpty else { return }
            let clean = t.replacingOccurrences(of: #"^Amazon\.com:\s*"#, with: "", options: .regularExpression).components(separatedBy: ":").prefix(2).joined(separator: ":").trimmingCharacters(in: .whitespaces)
            if seen.insert(clean.lowercased()).inserted { out.append(ComposeBook(title: clean, author: au, cover: c.flatMap(URL.init(string:)))) }
        }
        for x in r { let e = x["editions"] as? [String: Any]; add((e?["title"] as? String) ?? (x["custom_title"] as? String), (e?["author"] as? String) ?? (x["custom_author"] as? String), (e?["cover_url"] as? String) ?? (x["custom_cover_url"] as? String)) }
        for x in u { add(x["book_title"] as? String, x["book_author"] as? String, x["cover_url"] as? String) }
        for x in b { add(x["title"] as? String, x["author"] as? String, x["cover_url"] as? String) }
        books = out
    }
}

/// Topics (#tags): type one, or pick from those already in use.
private struct TagSheet: View {
    @ObservedObject var m: ComposeModel
    @State private var draft = ""
    @State private var known: [String] = []
    @FocusState private var f: Bool
    private func add(_ t: String) {
        let c = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "").lowercased().replacingOccurrences(of: " ", with: "-")
        if !c.isEmpty && !m.tags.contains(c) { m.tags.append(c); Haptic.tap() }
        draft = ""
    }
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 12) {
                Text("Topics").font(.serif(20, .semibold)).foregroundStyle(C.ink)
                TextField("", text: $draft, prompt: Text("Add a topic").foregroundColor(C.muted)).focused($f).submitLabel(.done).onSubmit { add(draft) }
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.sans(16)).foregroundStyle(C.ink).padding(.horizontal, 12).frame(height: 46).background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x3b3e2a)))
                if !m.tags.isEmpty {
                    FlowTags(tags: m.tags.map { "#\($0) ×" }) { i in m.tags.remove(at: i) }
                }
                let pick = known.filter { !m.tags.contains($0) && (draft.isEmpty || $0.contains(draft.lowercased())) }
                if !pick.isEmpty {
                    Eyebrow(t: "In use")
                    FlowTags(tags: pick.prefix(16).map { "#\($0)" }) { i in add(Array(pick.prefix(16))[i]) }
                }
            }
            .padding(.horizontal, 20)
        }
        .onAppear { f = true }
        .task {
            guard let a = await m.auth(), let rows = try? await Supa(a: a).rows("/rest/v1/aside_tags?select=tag&limit=400") else { return }
            var c: [String: Int] = [:]; for r in rows { if let t = r["tag"] as? String { c[t, default: 0] += 1 } }
            known = c.sorted { $0.value > $1.value }.map(\.key)
        }
    }
}
private struct FlowTags: View {
    let tags: [String]
    let tap: (Int) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(tags.enumerated()), id: \.offset) { i, t in
                Button { tap(i) } label: { Text(t).font(.sans(14, .semibold)).foregroundStyle(C.ink).lineLimit(1).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(Color(rgb: 0x454832))) }.buttonStyle(.plain)
            }
        }
    }
}

/// The camera, for a photo straight into the post.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}

private struct Avatar: View {
    let url: URL?, name: String, size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0x2d301f))
            Text(name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased())
                .font(.sans(size * 0.36, .semibold)).foregroundStyle(C.ink)
            if let url { NetImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
        }
        .frame(width: size, height: size).clipShape(Circle())
    }
}

/// window.webkit.messageHandlers.compose.postMessage('{"name":…,"avatar":…}') → the composer slides up.
final class ComposeHandler: NSObject, WKScriptMessageHandler {
    weak var web: WKWebView?
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        let info = (m.body as? String).flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let name = info["name"] as? String ?? "", avatar = (info["avatar"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        DispatchQueue.main.async { self.present(name: name, avatar: avatar) }
    }
    func present(name: String, avatar: URL?, text: String = "", toNotes: Bool = false, edit: String? = nil, quoting: QuotedPost? = nil, draft: String? = nil, tries: Int = 0) {
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        var top = root; while let p = top?.presentedViewController { top = p }
        // A sheet still sliding away (the post's menu, just closed) can't present anything: wait until it has gone.
        if let t = top, t.isBeingDismissed || t.isBeingPresented, tries < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.present(name: name, avatar: avatar, text: text, toNotes: toNotes, edit: edit, quoting: quoting, draft: draft, tries: tries + 1) }
            return
        }
        guard let top, !(top is UIHostingController<ComposeView>) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let model = ComposeModel(name: name, avatar: avatar, editing: edit, quoting: quoting, draft: draft)
        if !text.isEmpty, !model.posts.isEmpty { model.posts[0].text = text }
        model.toNotes = toNotes
        model.auth = { await Session.shared.auth() }
        NotesModel.shared.alt = model.auth
        if edit != nil { Task { @MainActor in await model.loadEdit() } }
        if draft != nil { Task { @MainActor in await model.loadDraft() } }
        let vc = UIHostingController(rootView: ComposeView(m: model))
        vc.overrideUserInterfaceStyle = .dark
        vc.view.backgroundColor = UIColor(red: 0.255, green: 0.271, blue: 0.188, alpha: 1)
        vc.modalPresentationStyle = .pageSheet
        vc.sheetPresentationController?.prefersGrabberVisible = false
        model.close = { [weak vc] in vc?.dismiss(animated: true) }
        model.article = { [weak vc, weak self] in
            vc?.dismiss(animated: true) { self?.web?.evaluateJavaScript("window.lotmNativeGo && window.lotmNativeGo('/write?mode=article')") }
        }
        top.present(vc, animated: true)
    }
}

/// Publishing a post, as the web app did before (same rows, same order), now done by the app itself:
/// photos up, the book found or added, the post and any thread parts, then tagged members, topics and a poll.
enum Publish {
    struct Extras { var link = "", quote = "", tags: [String] = []; var book: (String, String?, String?)?; var poll: ([String], Double)?; var quoteOf: String? }
    static func fail(_ m: String) -> NSError { NSError(domain: "LOTM", code: 3, userInfo: [NSLocalizedDescriptionKey: m]) }
    static func esc(_ t: String) -> String { t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    /// Paragraphs (a blank line apart) as <p>, single line breaks as <br>: the web's textToHtml.
    static func html(_ t: String) -> String {
        t.replacingOccurrences(of: #"\n{2,}"#, with: "\u{1}", options: .regularExpression)
            .components(separatedBy: "\u{1}").map { "<p>" + esc($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>" }.joined()
    }
    static func firstWords(_ t: String, _ n: Int = 12) -> String { t.split(whereSeparator: \.isWhitespace).prefix(n).joined(separator: " ") }
    /// A value for a JSON row: the text, or null (never a Swift optional, which the encoder can't write).
    private static func val(_ v: String?) -> Any { v ?? NSNull() }
    private static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
    private static func one(_ d: Data) -> [String: Any]? {
        let o = try? JSONSerialization.jsonObject(with: d)
        return (o as? [[String: Any]])?.first ?? (o as? [String: Any])
    }

    /// The book's record (found by title, else added), or nil with no book.
    static func edition(_ db: Supa, _ b: (String, String?, String?)?) async throws -> String? {
        guard let b, !b.0.isEmpty else { return nil }
        if let id = try await db.rows("/rest/v1/editions?title=ilike.\(enc(b.0))&select=id&limit=1").first?["id"] as? String { return id }
        let d = try await db.req("POST", "/rest/v1/editions?select=id", json: ["title": b.0, "author": val(b.1), "cover_url": val(b.2), "created_by": db.a.me] as [String: Any], prefer: "return=representation")
        return one(d)?["id"] as? String
    }
    /// Members tagged by @first name in the words (never oneself).
    static func mentioned(_ all: String, me: String) -> [String] {
        Array(Set(Roster.ids.filter { name, id in id != me && all.contains("@" + (name.split(separator: " ").first.map(String.init) ?? name)) }.map(\.value)))
    }

    /// Returns the new post's id.
    static func post(_ db: Supa, parts raw: [(String, [UIImage])], policy: String, extras: Extras) async throws -> String {
        var parts = raw.map { (text: $0.0.trimmingCharacters(in: .whitespacesAndNewlines), images: $0.1) }
            .map { wordsOnly($0.text).isEmpty ? (text: "", images: $0.images) : $0 }
            .filter { !$0.text.isEmpty || !$0.images.isEmpty }
        guard !parts.isEmpty else { throw fail("Write something first") }
        if parts.contains(where: { $0.text.split(whereSeparator: \.isWhitespace).count > LIMIT }) { throw fail("Each post is up to \(LIMIT) words") }
        let me = db.a.me
        // photos first, all at once
        let urls: [[String]] = try await withThrowingTaskGroup(of: (Int, Int, String).self) { g in
            for (i, p) in parts.enumerated() { for (k, img) in p.images.enumerated() { g.addTask { (i, k, try await db.upload(img)) } } }
            var out = parts.map { Array(repeating: "", count: $0.images.count) }
            for try await (i, k, u) in g { out[i][k] = u }
            return out
        }
        let q = extras.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstText = parts[0].text
        if !q.isEmpty { parts[0].text = [firstText, "\u{201C}\(q)\u{201D}"].filter { !$0.isEmpty }.joined(separator: "\n\n") }
        let edition = try await Self.edition(db, extras.book)
        let title = String((firstWords(parts[0].text).isEmpty ? "Photo" : firstWords(parts[0].text)).prefix(140))
        func row(_ t: String, _ imgs: [String]) -> [String: Any] {
            ["user_id": me, "title": title, "body": t, "body_html": html(t), "aside_type": "Reflection",
             "thumbnail_url": val(imgs.first), "image_urls": imgs.count > 1 ? imgs as Any : NSNull(),
             "allow_comments": policy != "none", "reply_policy": policy, "post_format": "note", "visibility": "public"]
        }
        var first = row(parts[0].text, urls[0])
        first["body_html"] = html(firstText) + (q.isEmpty ? "" : "<blockquote>\(html(q))</blockquote>")
        let link = extras.link.trimmingCharacters(in: .whitespaces)
        first["link_url"] = link.isEmpty ? NSNull() : link
        first["selected_edition_id"] = val(edition)
        first["quote_of_id"] = val(extras.quoteOf)
        guard let root = one(try await db.req("POST", "/rest/v1/asides?select=id", json: first, prefer: "return=representation"))?["id"] as? String else { throw fail("The post wasn’t saved. Try again.") }
        var prev = root
        for i in parts.indices.dropFirst() {
            var r = row(parts[i].text, urls[i]); r["thread_root_id"] = root; r["thread_parent_id"] = prev; r["thread_position"] = i + 1
            guard let id = one(try await db.req("POST", "/rest/v1/asides?select=id", json: r, prefer: "return=representation"))?["id"] as? String else { throw fail("Part \(i + 1) of the thread wasn’t saved.") }
            prev = id
        }
        // the extras: members tagged by @first name, topics, a poll
        let all = parts.map(\.text).joined(separator: "\n")
        let tagged = mentioned(all, me: me)
        let opts = (extras.poll?.0 ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        try await withThrowingTaskGroup(of: Void.self) { g in
            if !tagged.isEmpty { g.addTask { _ = try await db.req("POST", "/rest/v1/aside_member_tags", json: Array(Set(tagged)).map { ["aside_id": root, "user_id": $0, "tagged_by": me] }, prefer: "return=minimal") } }
            if !extras.tags.isEmpty { g.addTask { _ = try await db.req("POST", "/rest/v1/aside_tags", json: extras.tags.map { ["aside_id": root, "tag": $0] }, prefer: "return=minimal") } }
            if opts.count >= 2 {
                let closes = ISO8601DateFormatter().string(from: Date().addingTimeInterval((extras.poll?.1 ?? 3) * 86400))
                g.addTask { _ = try await db.req("POST", "/rest/v1/polls", json: ["aside_id": root, "options": opts, "closes_at": closes] as [String: Any], prefer: "return=minimal") }
            }
            try await g.waitForAll()
        }
        return root
    }
}
