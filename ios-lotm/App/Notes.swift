import SwiftUI
import PhotosUI

// Notes (the Commonplace), native: the private notebook in the middle pane of the Library — quick capture, search,
// the list, an entry's own page, and the index.

/// A vocabulary word's dictionary entry. The server looks the word up in Wiktionary a moment after it is saved and
/// keeps the entry with the note. `none`: the dictionary has no such word. `off`: the member took the entry off.
struct NDef: Equatable {
    struct Sense: Equatable { var def = "", ex = "", label = "" }
    struct Entry: Equatable { var pos = ""; var senses: [Sense] = [] }
    var key = "", word = "", ipa = "", etym = "", form = "", url = "", none = false, off = false
    var entries: [Entry] = []
    init(key: String, off: Bool) { self.key = key; self.off = off }
    init?(_ any: Any?) {
        guard let d = any as? [String: Any] else { return nil }
        func t(_ k: String) -> String { d[k] as? String ?? "" }
        key = t("key"); word = t("word"); ipa = t("ipa"); etym = t("etym"); form = t("form"); url = t("url")
        none = d["none"] as? Bool ?? false; off = d["off"] as? Bool ?? false
        entries = (d["entries"] as? [[String: Any]] ?? []).map { e in
            Entry(pos: e["pos"] as? String ?? "", senses: (e["senses"] as? [[String: Any]] ?? []).map { Sense(def: $0["def"] as? String ?? "", ex: $0["ex"] as? String ?? "", label: $0["label"] as? String ?? "") })
        }
    }
    /// As the database keeps it.
    var json: [String: Any] {
        if off { return ["key": key, "off": true] }
        if none { return ["key": key, "none": true] }
        var d: [String: Any] = ["key": key, "word": word, "src": "Wiktionary", "url": url, "entries": entries.map { e in
            ["pos": e.pos, "senses": e.senses.map { s -> [String: String] in var x = ["def": s.def]; if !s.ex.isEmpty { x["ex"] = s.ex }; if !s.label.isEmpty { x["label"] = s.label }; return x }] as [String: Any] }]
        if !ipa.isEmpty { d["ipa"] = ipa }; if !etym.isEmpty { d["etym"] = etym }; if !form.isEmpty { d["form"] = form }
        return d
    }
    /// The entry without one of its senses (or, with none left, taken off altogether).
    func dropping(_ i: Int, _ j: Int) -> NDef {
        var x = self; guard x.entries.indices.contains(i), x.entries[i].senses.indices.contains(j) else { return x }
        x.entries[i].senses.remove(at: j); x.entries.removeAll { $0.senses.isEmpty }
        return x.entries.isEmpty ? NDef(key: key, off: true) : x
    }
}

struct NNote: Identifiable, Equatable {
    let id: String
    var kind = "thought", title = "", body = "", html: String? = nil, quotation = ""
    var bookTitle = "", bookAuthor = "", bookCover: String? = nil, page = ""
    var tags: [String] = [], source = "", images: [String] = [], linked: [String] = [], isPrivate = true
    /// The first picture (older screens, and the web, know only this one).
    var image: String? { get { images.first } set { if let v = newValue { images.append(v) } else { images = [] } } }
    var pictureURLs: [URL] { images.compactMap(URL.init(string:)) }
    var created = Date(), createdRaw = ""
    /// A vocabulary word's dictionary entry (never sent with the note's own changes: the server writes it).
    var definition: NDef? = nil
    init(id: String) { self.id = id }
    /// Words brought in from elsewhere (the share sheet, a link into the app), as the kind chosen for them:
    /// a quote keeps them as its passage, a vocabulary word as its word, a plain entry as its text.
    init(shared text: String, kind k: String, url: String) {
        id = ""; source = url
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch k {
        case "vocab": kind = "vocab"; title = t
        case "entry", "thought", "note": kind = "thought"; body = t
        default: kind = t.isEmpty ? "thought" : "quote"; quotation = t
        }
    }
    /// The note's words for reading, its quoted paragraphs marked: those written here (lines that begin ">"), or, for a
    /// note formatted on the web and not since changed, those of its formatted copy.
    var readable: String {
        if body.hasPrefix(">") || body.contains("\n>") { return quoteLines(body) }
        return quoteMarked(body, html)
    }
    /// The same for the note's card in the list: one run of text, a quoted paragraph in italics behind a bar.
    var cardText: Text {
        let size: CGFloat = kind == "quote" ? 17 : 18.5
        let paras = readable.components(separatedBy: "\n\n").prefix(6)
        var t = Text("")
        for (i, p) in paras.enumerated() {
            if i > 0 { t = t + Text("\n") }
            t = p.hasPrefix(quoteMark) ? t + Text("▎").font(.written(size)).foregroundColor(T.muted) + Text(String(p.dropFirst())).font(.written(size, italic: true))
                                       : t + Text(p).font(.written(size))
        }
        return t
    }
    /// What a note is called: on its card, and at the head of its page.
    var kindName: String { kind == "quote" ? "Quote" : kind == "vocab" ? "Vocab" : "Note" }
    init?(_ r: [String: Any]) {
        guard let i = r["id"] as? String else { return nil }
        id = i; kind = r["kind"] as? String ?? "thought"; title = r["title"] as? String ?? ""; body = r["body"] as? String ?? ""; html = r["body_html"] as? String
        quotation = r["quotation"] as? String ?? ""; bookTitle = r["book_title"] as? String ?? ""; bookAuthor = r["book_author"] as? String ?? ""; bookCover = r["book_cover_url"] as? String
        page = r["page"] as? String ?? ""; tags = r["tags"] as? [String] ?? []; source = r["source_url"] as? String ?? ""
        // (a note last saved by a screen that knows one picture only: that one is the truth)
        let one = (r["image_url"] as? String).flatMap { $0.isEmpty ? nil : $0 }, many = (r["image_urls"] as? [String] ?? []).filter { !$0.isEmpty }
        images = one.map { many.contains($0) ? many : [$0] } ?? []
        linked = r["linked_ids"] as? [String] ?? []; isPrivate = r["is_private"] as? Bool ?? true
        createdRaw = r["created_at"] as? String ?? ""; created = parseDate(r["created_at"])
        definition = NDef(r["definition"])
    }
    /// The row as the database keeps it.
    var row: [String: Any] {
        func v(_ s: String) -> Any { s.isEmpty ? NSNull() as Any : s }
        return ["kind": kind, "title": title, "body": body, "body_html": kind != "quote" ? (html ?? NSNull() as Any) : NSNull(), "quotation": kind == "quote" ? v(quotation) : NSNull(),
                "book_title": v(bookTitle), "book_author": v(bookAuthor), "book_cover_url": bookCover ?? NSNull() as Any, "page": v(page), "reference_label": page.isEmpty ? NSNull() as Any : "p. \(page)",
                "tags": tags, "source_url": v(source), "image_url": images.first ?? NSNull() as Any, "image_urls": images, "linked_ids": linked, "is_private": isPrivate]
    }
}
struct NBook: Identifiable, Equatable { var id: String { title }; let title: String, author: String, cover: String? }
enum NFilter: Equatable { case book(String), loose, author(String), tag(String), month(String)
    var label: String {
        switch self {
        case .book(let b): return b
        case .loose: return "Not linked to a book"
        case .author(let a): return a
        case .tag(let t): return "#" + t
        case .month(let m): return monthName(m)
        }
    }
}
private let NCOLS = "id,kind,title,body,body_html,quotation,book_title,book_author,book_cover_url,page,tags,source_url,image_url,image_urls,linked_ids,is_private,definition,created_at,updated_at"
private func monthName(_ ym: String) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM"
    guard let d = f.date(from: ym) else { return ym }
    return d.formatted(.dateTime.month(.wide).year())
}
private func relDay(_ d: Date) -> String {
    let cal = Calendar.current, days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
    return days == 0 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? d.formatted(.dateTime.weekday(.wide)) : d.formatted(.dateTime.month(.abbreviated).day())
}
private func tagList(_ s: String) -> [String] { s.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased() }.filter { !$0.isEmpty } }
private let NSHADES: [Color] = ([0x9c5463, 0x6f5b7d, 0xc9382f, 0xa8863f, 0x8c9469, 0x5b6b80, 0xb8752e, 0x4b3f6b] as [UInt32]).map { Color(rgb: $0) }
private struct NCover: View {
    let title: String, url: String?, w: CGFloat, h: CGFloat
    var body: some View {
        ZStack { NSHADES[title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % NSHADES.count]; if let u = url.flatMap(URL.init(string:)) { NetImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear } } }
            .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
private struct TagChip: View { let t: String; var body: some View { Text("#\(t)").font(.sans(12, .semibold)).foregroundStyle(T.sub).padding(.horizontal, 9).padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 10).fill(Color(rgb: 0x454832))) } }

@MainActor
final class NotesModel: ObservableObject {
    static let shared = NotesModel()
    @Published var notes: [NNote] = []
    @Published var loaded = false
    @Published var lib: [NBook] = []
    @Published var filter: NFilter?
    @Published var toast: String?
    var undo: (() -> Void)?
    weak var feed: FeedModel?
    private var doomed: [String: Task<Void, Never>] = [:]
    /// Sign-in for when the notebook is written to before its page has been opened (from the composer).
    var alt: (() async -> SupaAuth?)?
    private func db() async -> Supa? {
        if let a = await feed?.auth() { return Supa(a: a) }
        if let a = await alt?() { return Supa(a: a) }
        return nil
    }

    func say(_ s: String, undo u: (() -> Void)? = nil) {
        toast = s; undo = u
        // with Undo the message stays the whole Undo window (10 seconds, as for posts); a plain message for 4
        Task { try? await Task.sleep(nanoseconds: u == nil ? 4_000_000_000 : 10_000_000_000); if toast == s { toast = nil; undo = nil } }
    }
    func load() async {
        guard let db = await db() else { return }
        if let rows = try? await db.rows("/rest/v1/private_notes?user_id=eq.\(db.a.me)&select=\(NCOLS)&order=created_at.desc") {
            notes = rows.compactMap(NNote.init).filter { doomed[$0.id] == nil }
        }
        loaded = true
    }
    func loadLib() async {
        guard lib.isEmpty, let db = await db() else { return }
        async let R = db.rows("/rest/v1/current_reads?user_id=eq.\(db.a.me)&select=custom_title,custom_author,custom_cover_url,editions(title,author,cover_url)")
        async let U = db.rows("/rest/v1/club_updates?select=book_title,book_author,cover_url&order=created_at.desc&limit=40")
        async let B = db.rows("/rest/v1/books_read?select=title,author,cover_url")
        var out: [NBook] = [], seen = Set<String>()
        func add(_ t: Any?, _ a: Any?, _ c: Any?) {
            guard let t = t as? String, !t.isEmpty else { return }
            let title = t.replacingOccurrences(of: #"^Amazon\.com:\s*"#, with: "", options: [.regularExpression, .caseInsensitive]).split(separator: ":").prefix(2).joined(separator: ":").trimmingCharacters(in: .whitespaces)
            if seen.insert(title.lowercased()).inserted { out.append(NBook(title: title, author: a as? String ?? "", cover: c as? String)) }
        }
        for x in (try? await R) ?? [] { let e = x["editions"] as? [String: Any]; add(e?["title"] ?? x["custom_title"], e?["author"] ?? x["custom_author"], e?["cover_url"] ?? x["custom_cover_url"]) }
        for x in (try? await U) ?? [] { add(x["book_title"], x["book_author"], x["cover_url"]) }
        for x in (try? await B) ?? [] { add(x["title"], x["author"], x["cover_url"]) }
        lib = out
    }
    func upload(_ img: UIImage) async -> String? {
        guard let db = await db() else { return nil }
        do { return try await db.upload(img) } catch { say(error.localizedDescription); return nil }
    }
    /// Save a new note or the changes to one. Returns whether it was kept.
    func save(_ n: NNote, new: Bool) async -> Bool {
        guard let db = await db() else { say("The app isn’t ready. Try again."); return false }
        var row = n.row
        do {
            if new {
                row["user_id"] = db.a.me
                let d = try await db.req("POST", "/rest/v1/private_notes?select=\(NCOLS)", json: row, prefer: "return=representation")
                if let r = ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]])?.first, let made = NNote(r) { notes.insert(made, at: 0); if made.kind == "vocab" { awaitDefinition(made.id) } }
            } else {
                row["updated_at"] = ISO8601DateFormatter().string(from: Date())
                _ = try await db.req("PATCH", "/rest/v1/private_notes?id=eq.\(n.id)", json: row)
                if let i = notes.firstIndex(where: { $0.id == n.id }) { notes[i] = n }
                if n.kind == "vocab", n.definition?.off != true, n.definition?.key != n.title.lowercased() { awaitDefinition(n.id) }   // a new or changed word is looked up afresh
            }
            Haptic.tap(); return true
        } catch { say(error.localizedDescription); return false }
    }
    /// A vocabulary word's definition is written by the server a moment after the word is saved: fetch it then.
    func awaitDefinition(_ id: String) {
        Task { for wait in [3.0, 5.0, 8.0] { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)); if await pullDefinition(id) { return } } }
    }
    private func pullDefinition(_ id: String) async -> Bool {
        guard let db = await db(), let r = (try? await db.rows("/rest/v1/private_notes?id=eq.\(id)&select=title,definition"))?.first,
              let i = notes.firstIndex(where: { $0.id == id }), let d = NDef(r["definition"]) else { return false }
        guard d.off || d.key == notes[i].title.lowercased() || d.key.isEmpty else { return false }   // still the old word's entry
        notes[i].definition = d; return true
    }
    /// Keep a trimmed entry, take it off (`off`), or (nil) ask the server to look the word up again.
    func setDefinition(_ id: String, _ d: NDef?) {
        if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].definition = d }
        Task {
            guard let db = await db() else { return }
            do { _ = try await db.req("PATCH", "/rest/v1/private_notes?id=eq.\(id)", json: ["definition": d.map { $0.json as Any } ?? NSNull()]); if d == nil { awaitDefinition(id) } }
            catch { say(error.localizedDescription) }
        }
    }
    /// The note leaves the list at once; it is deleted for good only if Undo isn't tapped.
    func delete(_ n: NNote) {
        withAnimation(.snappy) { notes.removeAll { $0.id == n.id } }
        doomed[n.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self else { return }
            _ = try? await self.db()?.req("DELETE", "/rest/v1/private_notes?id=eq.\(n.id)")
            self.doomed[n.id] = nil
        }
        say("Note deleted") { [weak self] in
            guard let self else { return }
            self.doomed[n.id]?.cancel(); self.doomed[n.id] = nil
            withAnimation(.snappy) { self.notes.append(n); self.notes.sort { $0.created > $1.created } }
            self.toast = nil
        }
    }
}

/// Open an entry (or a new one, perhaps holding a passage shared from elsewhere) over the app.
@MainActor func openNote(_ web: WebModel, id: String? = nil, text: String = "", url: String = "", kind: String = "") {
    let m = NotesModel.shared; m.feed = web.feed
    presentSlide(NoteEntry(m: m, web: web, id: id, text: text, url: url, kind: kind))
}

// MARK: - The pane

struct NotesPane: View {
    @ObservedObject var m: NotesModel
    @ObservedObject var feed: FeedModel
    @ObservedObject var web: WebModel
    @State private var q = ""
    @State private var kind = "all"
    @State private var deleting: NNote? = nil

    private var shown: [NNote] {
        let s = q.trimmingCharacters(in: .whitespaces).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return m.notes.filter { n in
            guard kind == "all" || kind == (n.kind == "quote" || n.kind == "vocab" ? n.kind : "note") else { return false }
            switch m.filter {
            case .book(let b): if n.bookTitle != b { return false }
            case .loose: if !n.bookTitle.isEmpty { return false }
            case .author(let a): if n.bookAuthor != a { return false }
            case .tag(let t): if !n.tags.contains(t) { return false }
            case .month(let ym): if !n.createdRaw.hasPrefix(ym) { return false }
            case nil: break
            }
            return s.isEmpty || ([n.title, n.body, n.quotation, n.bookTitle, n.bookAuthor] + n.tags).contains { $0.lowercased().contains(s) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Your private notebook").font(.sans(14)).foregroundStyle(T.muted)
                    Spacer()
                    // the Drafting Board: these notes laid out on a table
                    Button { openBoard(web) } label: {
                        HStack(spacing: 6) { Image(systemName: "rectangle.on.rectangle.angled").font(.system(size: 13, weight: .bold)); Text("Board").font(.sans(14, .semibold)) }
                            .foregroundStyle(T.ink).padding(.horizontal, 14).frame(height: 34).background(Capsule().fill(Color(rgb: 0x0c0e08, 0.08)))
                    }.buttonStyle(.plain)
                    Button { presentSlide(NoteIndex(m: m)) } label: {
                        HStack(spacing: 6) { Image(systemName: "line.3.horizontal.decrease").font(.system(size: 13, weight: .bold)); Text("Index").font(.sans(14, .semibold)) }
                            .foregroundStyle(T.ink).padding(.horizontal, 14).frame(height: 34).background(Capsule().fill(Color(rgb: 0x0c0e08, 0.08)))
                    }.buttonStyle(.plain)
                }
                .padding(.leading, 20).padding(.trailing, 16).padding(.top, 12)
                HStack(spacing: 8) {
                    GlyphView(n: "search", s: 18).foregroundStyle(T.muted)
                    TextField("", text: $q, prompt: Text("Search quotes, thoughts, books, tags").foregroundColor(T.muted)).font(.sans(14)).foregroundStyle(T.ink).autocorrectionDisabled().submitLabel(.search)
                    if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(T.muted) } }
                }
                .padding(.horizontal, 14).frame(height: 48).background(RoundedRectangle(cornerRadius: 18).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 18).stroke(T.rule)).padding(.horizontal, 16).padding(.top, 10)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([("all", "All · \(m.notes.count)"), ("quote", "Quotes"), ("note", "Notes"), ("vocab", "Vocab")], id: \.0) { k, l in
                            Button { Haptic.tap(); kind = k } label: {
                                Text(l).font(.sans(14, .semibold)).foregroundStyle(kind == k ? T.paper : T.ink).padding(.horizontal, 14).frame(height: 32).background(Capsule().fill(kind == k ? T.ink : Color(rgb: 0x0c0e08, 0.07)))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 16)
                }
                .padding(.top, 10)
                if let f = m.filter {
                    HStack(spacing: 8) {
                        Text("Showing").font(.sans(14)).foregroundStyle(T.muted)
                        Text(f.label).font(.serif(16, .bold)).foregroundStyle(T.ink).lineLimit(1)
                        Spacer()
                        Button("Clear ✕") { withAnimation(.snappy) { m.filter = nil } }.font(.sans(14, .semibold)).foregroundStyle(T.muted)
                    }
                    .padding(.horizontal, 20).padding(.top, 12)
                }
                ForEach(shown) { n in
                    NoteCard(n: n, all: m.notes) { openNote(web, id: n.id) }
                        // Delete asks first (Joshua, Dec 22: nothing is deleted on one tap), then offers Undo for 10 seconds
                        .contextMenu { Button(role: .destructive) { deleting = n } label: { Label("Delete", systemImage: "trash") } }
                        .padding(.horizontal, 16).padding(.top, 10)
                        .transition(.opacity)
                }
                if !m.loaded && shown.isEmpty {
                    VStack(spacing: 0) { PostSkeleton(lines: [1, 0.8]); PostSkeleton(lines: [0.9, 1, 0.5]) }.shimmer().padding(.top, 8)
                } else if shown.isEmpty {
                    Text(m.notes.isEmpty ? "Your commonplace book is empty. Save a passage worth keeping." : "Nothing matches.")
                        .font(.serif(17)).foregroundStyle(T.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(40)
                }
                Color.clear.frame(height: 130)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await Task { await m.load() }.value }
        .overlay(alignment: .bottom) {
            if let t = m.toast {
                HStack(spacing: 14) {
                    Text(t).font(.sans(14, .semibold)).foregroundStyle(T.paper)
                    if m.undo != nil { Button("Undo") { m.undo?() }.font(.sans(14, .bold)).foregroundStyle(T.paper).underline() }
                }
                .padding(.horizontal, 16).padding(.vertical, 10).background(Capsule().fill(T.ink)).padding(.bottom, 110).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: m.toast)
        .confirmationDialog("Delete this note?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let n = deleting { m.delete(n) } }
        } message: { Text("You can undo for 10 seconds, and restore it from Settings › Recently deleted for 30 days.") }
        .task { m.feed = feed; if !m.loaded { await m.load() } }
    }
}

private struct NoteCard: View {
    let n: NNote, all: [NNote]
    let open: () -> Void
    var body: some View {
        // One card, like a post: the words (a tap opens the note), and its pictures in a row along the foot (a tap on
        // one opens that picture).
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) { words.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, n.pictureURLs.isEmpty ? 14 : 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(Press(scale: 0.985))
            if !n.pictureURLs.isEmpty { PictureStrip(urls: n.pictureURLs).padding(.bottom, 14) }
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(n.kindName + (n.isPrivate ? "" : " · Shared")).font(.sans(11, .bold)).tracking(0.9).textCase(.uppercase)
                Spacer()
                Text(relDay(n.created)).font(.sans(11, .medium))
                Button { shareNote(n) } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .medium)).frame(width: 36, height: 30).hit44(36, 30).contentShape(Rectangle()) }.buttonStyle(.plain).padding(.trailing, -8).padding(.vertical, -8).accessibilityLabel("Share")
            }.foregroundStyle(T.muted)
            if !n.quotation.isEmpty {
                Text(n.quotation).font(.written(18.5, italic: true)).foregroundStyle(T.ink).lineSpacing(writtenLead(18.5)).multilineTextAlignment(.leading).lineLimit(8)
                    .padding(.leading, 12).overlay(alignment: .leading) { T.ink.frame(width: 3) }.padding(.top, 8)
            }
            if !n.title.isEmpty { Text(n.title).font(.serif(18, .semibold)).foregroundStyle(T.ink).multilineTextAlignment(.leading).padding(.top, 6) }
            if n.kind == "vocab", let d = n.definition, let e = d.entries.first, let sn = e.senses.first {
                (Text(d.ipa.isEmpty ? "" : d.ipa + "  ").font(.sans(13)).foregroundColor(T.muted) + Text(e.pos + " ").font(.serif(16, italic: true)).foregroundColor(T.sub)
                 + Text(sn.label.isEmpty ? "" : "(\(sn.label)) ").font(.serif(16)).foregroundColor(T.muted) + Text(sn.def).font(.serif(16)).foregroundColor(T.sub))
                    .lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading).padding(.top, 4)
            }
            if !n.body.isEmpty { n.cardText.foregroundStyle(n.kind == "quote" ? T.sub : T.ink).lineSpacing(3).lineLimit(4).multilineTextAlignment(.leading).padding(.top, 6) }
            if let u = n.firstLink { LinkCard(url: u).id(u).padding(.top, 8) }
            if !n.bookTitle.isEmpty {
                HStack(spacing: 8) {
                    NCover(title: n.bookTitle, url: n.bookCover, w: 18, h: 26)
                    (Text(n.bookTitle).font(.serif(14, italic: true)).foregroundColor(T.ink) + Text((n.bookAuthor.isEmpty ? "" : " · \(n.bookAuthor)") + (n.page.isEmpty ? "" : " · p. \(n.page)")).font(.sans(13)).foregroundColor(T.sub)).lineLimit(2).multilineTextAlignment(.leading)
                }.padding(.top, 10)
            }
            // (a topic typed into the words as #topic already shows there)
            let chips = n.tags.filter { !(n.body + " " + n.quotation).lowercased().contains("#" + $0.lowercased()) }
            if !chips.isEmpty { Wrap(spacing: 6) { ForEach(chips, id: \.self) { TagChip(t: $0) } }.padding(.top, 8) }
            if !n.linked.isEmpty {
                let names = n.linked.compactMap { id in all.first { $0.id == id } }.map { x in (x.bookAuthor.isEmpty ? (x.bookTitle.isEmpty ? (x.title.isEmpty ? "entry" : x.title) : x.bookTitle) : x.bookAuthor).split(whereSeparator: { " ,:".contains($0) }).last.map(String.init) ?? "entry" }
                Text("Linked to \(n.linked.count) \(n.linked.count == 1 ? "entry" : "entries")" + (names.isEmpty ? "" : " · " + names.joined(separator: ", "))).font(.sans(13)).foregroundStyle(T.sub).padding(.top, 8)
            }
        }
    }
}

/// Which of your books a note is from.
private struct BookPicker: View {
    @ObservedObject var m: NotesModel
    let pick: (NBook?) -> Void
    @State private var q = ""
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 8) {
                Text("Which book?").font(.serif(18, .semibold)).foregroundStyle(T.ink).padding(.horizontal, 4)
                TextField("", text: $q, prompt: Text("Search your library").foregroundColor(T.muted)).font(.sans(16)).foregroundStyle(T.ink).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(height: 44).background(RoundedRectangle(cornerRadius: 12).fill(T.paper)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.softBd))
                VStack(spacing: 0) {
                    Button { pick(nil) } label: { Text("No book").font(.sans(15)).foregroundStyle(T.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 48).contentShape(Rectangle()) }.buttonStyle(.plain)
                    ForEach(m.lib.filter { q.isEmpty || $0.title.lowercased().contains(q.lowercased()) }) { b in
                        Button { pick(b) } label: {
                            HStack(spacing: 10) {
                                NCover(title: b.title, url: b.cover, w: 30, h: 44)
                                VStack(alignment: .leading, spacing: 1) { Text(b.title).font(.serif(16)).foregroundStyle(T.ink).multilineTextAlignment(.leading); if !b.author.isEmpty { Text(b.author).font(.sans(12)).foregroundStyle(T.muted) } }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8).contentShape(Rectangle()).overlay(alignment: .top) { T.groupLine.frame(height: 1) }
                        }.buttonStyle(.plain)
                    }
                    if m.lib.isEmpty { VStack(alignment: .leading, spacing: 10) { ForEach(0..<3, id: \.self) { _ in Bone(w: 200, h: 13) } }.padding(14).frame(maxWidth: .infinity, alignment: .leading).shimmer() }
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(T.group))
            }
            .padding(.horizontal, 16)
        }
        .background(T.card.ignoresSafeArea()).preferredColorScheme(.dark)
        .task { await m.loadLib() }
    }
}

/// A vocabulary word's dictionary entry, set like a printed one: the word's sound, each part of speech in italics with
/// its numbered senses, an example under a sense in italics, the word's origin at the foot.
struct DefinitionCard: View {
    let d: NDef?
    var edit = false
    /// Given when the card is the word's whole page: the word heads it, and the member's own note, link and book follow.
    var word = "", note = ""
    var link: URL? = nil
    var source = ""
    var open: ((URL) -> Void)? = nil
    var removeSense: ((Int, Int) -> Void)? = nil
    var remove: (() -> Void)? = nil
    var again: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if word.isEmpty {
                HStack(spacing: 16) {
                    Text("DEFINITION").font(.sans(11, .bold)).tracking(0.9).foregroundStyle(T.muted)
                    Spacer(minLength: 0)
                    if edit, let d {
                        if !d.entries.isEmpty, let remove { Button("Remove", action: remove).font(.sans(12, .semibold)).foregroundStyle(T.muted) }
                        if let again { Button("Look up again", action: again).font(.sans(12, .semibold)).foregroundStyle(T.ink) }
                    }
                }.buttonStyle(.plain)
            } else {
                // the headword, with how it is said beside it
                (Text(word).font(.serif(26, .semibold)).foregroundColor(T.ink) + Text(d?.ipa.isEmpty == false ? "   " + (d?.ipa ?? "") : "").font(.sans(14)).foregroundColor(T.muted))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let d, !d.entries.isEmpty {
                if (word.isEmpty && !d.ipa.isEmpty) || !d.form.isEmpty {
                    (Text(word.isEmpty ? d.ipa : "").font(.sans(14)) + Text(word.isEmpty && !d.ipa.isEmpty && !d.form.isEmpty ? " · " : "") + Text(d.form).font(.serif(15, italic: true))).foregroundStyle(T.muted).padding(.top, 6)
                }
                if !d.form.isEmpty, !d.word.isEmpty { Text(d.word).font(.serif(19, .semibold)).foregroundStyle(T.ink).padding(.top, 6) }
                ForEach(Array(d.entries.enumerated()), id: \.offset) { i, e in
                    Text(e.pos).font(.serif(17, italic: true)).foregroundStyle(T.sub).padding(.top, 10)
                    ForEach(Array(e.senses.enumerated()), id: \.offset) { j, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(j + 1).").font(.serif(17)).foregroundStyle(T.muted).frame(width: 22, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                (Text(s.label.isEmpty ? "" : s.label.uppercased() + "  ").font(.sans(11, .semibold)).foregroundColor(T.muted) + Text(s.def).font(.serif(18)).foregroundColor(T.ink))
                                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                                if !s.ex.isEmpty { Text("“\(s.ex)”").font(.serif(16, italic: true)).foregroundStyle(T.sub).fixedSize(horizontal: false, vertical: true) }
                            }
                            Spacer(minLength: 0)
                            if edit, let removeSense {
                                Button { removeSense(i, j) } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 26).hit44(30, 26).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).foregroundStyle(T.muted).accessibilityLabel("Remove this sense")
                            }
                        }.padding(.top, 5)
                    }
                }
                if !d.etym.isEmpty {
                    T.rule.frame(height: 1).padding(.top, 12)
                    (Text("ORIGIN  ").font(.sans(11, .bold)).foregroundColor(T.muted) + Text(d.etym).font(.serif(15.5)).foregroundColor(T.sub)).lineSpacing(2).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
                }
                if let u = URL(string: d.url) { Link("From Wiktionary (CC BY-SA)", destination: u).font(.sans(12)).foregroundStyle(T.muted).padding(.top, 10) }
            } else {
                // (a word whose entry was taken off shows only the word and the member's note)
                if !(d?.off == true && !word.isEmpty) { Text(d?.off == true ? "Definition removed." : d?.none == true ? "Wiktionary has no entry for this word." : "Looking it up…").font(.serif(16)).foregroundStyle(T.sub).padding(.top, 6) }
            }
            if !note.isEmpty {
                T.rule.frame(height: 1).padding(.top, 12)
                Text("YOUR NOTE").font(.sans(11, .bold)).tracking(0.9).foregroundStyle(T.muted).padding(.top, 10)
                Text(linked(note)).font(.written(18)).foregroundStyle(T.ink).tint(T.ink).lineSpacing(writtenLead(18)).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                    .environment(\.openURL, OpenURLAction { open?($0); return .handled })
            }
            if let link { LinkCard(url: link).id(link).padding(.top, 10) }
            if !source.isEmpty { Text(source).font(.sans(13)).foregroundStyle(T.muted).padding(.top, 10) }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
    }
}

// MARK: - One entry

struct NoteEntry: View {
    /// Only a note that already has a title shows the title line.
    @State private var titled = false
    /// A note's page shows its words in Apple's text face from the start: a note already written waits for a tap
    /// before the keyboard comes up; a new one opens ready to type. (The Garamond reading view is not used.)
    @State private var editing = true
    @State private var saved: NNote? = nil
    @State private var leaving = false
    @FocusState private var linkFocus: Bool
    private func ntool(_ g: String) -> some View { GlyphView(n: g, s: 24).frame(minWidth: 30, maxWidth: 44).frame(height: 42).contentShape(Rectangle()) }
    @ObservedObject var m: NotesModel
    @ObservedObject var web: WebModel
    let id: String?
    @Environment(\.closeScreen) private var close
    @State private var n: NNote
    @State private var original = ""
    @State private var pick = ""              // "", book, link, tag
    @State private var newTag = ""
    @State private var camera = false
    @State private var busy = false
    @State private var addingPicture = false
    @State private var confirm = false
    @State private var tick = 0
    @State private var photo: PhotosPickerItem?

    init(m: NotesModel, web: WebModel, id: String?, text: String = "", url: String = "", kind: String = "") {
        self.m = m; self.web = web; self.id = id
        let x = id.flatMap { i in m.notes.first { $0.id == i } } ?? NNote(shared: text, kind: kind, url: url)
        _n = State(initialValue: x); _original = State(initialValue: x.body)
        // a note already written opens to be read; Edit unlocks it. A new one opens ready to type.
        _editing = State(initialValue: id == nil); _saved = State(initialValue: id == nil ? nil : x)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(editing ? "Cancel" : "Close") { leave() }.font(.sans(16)).foregroundStyle(T.ink)
                Spacer()
                if id != nil { Button { flushTyping(); shareNote(n) } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .medium)).foregroundStyle(T.ink).frame(width: 40, height: 36).hit44(40, 36).contentShape(Rectangle()) }.accessibilityLabel("Share") }
                Button { if editing { save() } else { editing = true } } label: { Text(busy ? "…" : editing ? "Save" : "Edit").font(.sans(14, .bold)).foregroundStyle(T.paper).padding(.horizontal, 18).frame(height: 36).background(Capsule().fill(T.ink)) }.disabled(busy)
            }
            .overlay(Text(id == nil ? "New " + n.kindName.lowercased() : n.kindName).font(.serif(18, .semibold)).foregroundStyle(T.ink))
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if editing { Seg(options: ["Quote", "Note", "Vocab"], value: Binding(get: { n.kindName }, set: { flushTyping(); n.kind = $0 == "Quote" ? "quote" : $0 == "Vocab" ? "vocab" : "thought" })).padding(.horizontal, 16) }
                    Color.clear.frame(height: 0).onAppear { titled = !n.title.trimmingCharacters(in: .whitespaces).isEmpty }
                    // (a vocabulary word being read is one card, set like a dictionary entry: see below)
                    if !asEntry {
                    VStack(alignment: .leading, spacing: 0) {
                        if titled, editing, n.kind != "vocab" { WriteField(text: $n.title, hint: "Title", size: 22).padding(.bottom, 8) }
                        else if titled || (n.kind == "vocab" && !n.title.isEmpty) { Text(n.title).font(.serif(22, .semibold)).foregroundStyle(T.ink).padding(.bottom, 8) }
                        if !editing {
                            // A note opens to be read; its links can be followed. Edit, above, unlocks the words.
                            VStack(alignment: .leading, spacing: 12) {
                                if n.kind == "quote", !n.quotation.isEmpty { Text(n.quotation).font(.written(21, italic: true)).lineSpacing(writtenLead(21)).padding(.leading, 12).overlay(alignment: .leading) { T.ink.frame(width: 3) } }
                                if !n.body.isEmpty { Paras(text: n.readable, size: 20, sans: true) }
                            }
                            .foregroundStyle(T.ink).tint(T.ink).lineSpacing(5).frame(maxWidth: .infinity, minHeight: hasPictures ? 0 : 120, alignment: .topLeading)   // (no empty block above pictures)
                            .textSelection(.enabled).environment(\.openURL, OpenURLAction { openInApp($0); return .handled })
                        } else if n.kind == "vocab" {
                            // a vocabulary word: the word, and under it what it means or the sentence it was met in
                            Text("THE WORD").font(.sans(11, .bold)).tracking(0.9).foregroundStyle(T.muted)
                            WriteField(text: $n.title, hint: "The word", size: 24, minHeight: 40, focus: tick).padding(.top, 6)
                            RichField(text: $n.body, hint: "What it means, or where you met it (optional)", size: 19, color: T.sub, minHeight: 60, qmark: "> ", sans: true).padding(.top, 10)
                            Color.clear.frame(height: 1).id("typing")
                        } else if n.kind == "quote" {
                            Text("THE PASSAGE").font(.sans(11, .bold)).tracking(0.9).foregroundStyle(T.muted)
                            RichField(text: $n.quotation, hint: "Type or paste the passage", size: 20, italic: true, minHeight: 96, qmark: "> ", sans: true, focus: tick)
                                .padding(.leading, 12).overlay(alignment: .leading) { T.ink.frame(width: 3) }.padding(.top, 6)
                            RichField(text: $n.body, hint: "Your thought on it (optional)", size: 19, color: T.sub, minHeight: 44, qmark: "> ", sans: true).padding(.top, 10)
                            Color.clear.frame(height: 1).id("typing")
                        } else {
                            RichField(text: $n.body, hint: "What’s on your mind?", size: 20, minHeight: hasPictures ? 72 : 160, qmark: "> ", sans: true, focus: tick)
                            Color.clear.frame(height: 1).id("typing")
                        }
                        if let u = n.firstLink { LinkCard(url: u).id(u).padding(.top, 10) }
                        if !editing, !n.bookTitle.isEmpty { Text(n.bookTitle + (n.page.isEmpty ? "" : ", p. \(n.page)")).font(.sans(13)).foregroundStyle(T.muted).padding(.top, 10) }
                        // the same tools, in the same order, as the post writer
                        if editing { HStack(spacing: 0) {
                            PhotosPicker(selection: $photo, matching: .images) { ntool("image") }.accessibilityLabel("Photo")
                            Button { camera = true } label: { ntool("camera") }.accessibilityLabel("Camera")
                            Button { linkFocus = true } label: { ntool("link") }.foregroundStyle(n.source.isEmpty ? T.muted : T.ink).accessibilityLabel("Web link")
                            // Quote sets the paragraph being written as a quoted passage. It does not change what kind of note this is
                            // (that is the Quote / Note / Vocab choice above); a Quote's own passage is already set that way.
                            if n.kind != "quote" { Button { if WriteFocus.on { quoteTool() } else { tick += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { quoteTool() } } } label: { ntool("quote2") }.accessibilityLabel("Quoted passage") }
                            Button { pick = "book" } label: { ntool("book") }.foregroundStyle(n.bookTitle.isEmpty ? T.muted : T.ink).accessibilityLabel("Book")
                            Button { if !editing { editing = true; tick += 1 }; insertTool("#") } label: { ntool("hash") }.accessibilityLabel("Topic")
                            Button { listTool("bullet") } label: { Image(systemName: "list.bullet").font(.system(size: 19)).frame(minWidth: 30, maxWidth: 44).frame(height: 42).contentShape(Rectangle()) }.accessibilityLabel("Bullet list")
                            Button { listTool("number") } label: { Image(systemName: "list.number").font(.system(size: 19)).frame(minWidth: 30, maxWidth: 44).frame(height: 42).contentShape(Rectangle()) }.accessibilityLabel("Numbered list")
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(T.muted).buttonStyle(.plain).padding(.leading, -8).padding(.top, 6) }
                        // The note's pictures: always the last thing in its card, a row to slide through, read or edited.
                        if hasPictures {
                            PictureStrip(urls: n.pictureURLs, adding: addingPicture, remove: editing ? { u in n.images.removeAll { $0 == u.absoluteString } } : nil)
                                .padding(.horizontal, -16).padding(.top, 12)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule)).padding(.horizontal, 16).padding(.top, 14)
                    }

                    // A vocabulary word's dictionary entry. Being read, it is the whole of the word's card: the word heads it and
                    // the member's own note follows. Being edited, it sits under the card the word and note are typed in.
                    if n.kind == "vocab", id != nil {
                        DefinitionCard(d: n.definition, edit: editing, word: asEntry ? n.title : "", note: asEntry ? n.body : "", link: asEntry ? n.firstLink : nil,
                                       source: asEntry && !n.bookTitle.isEmpty ? n.bookTitle + (n.page.isEmpty ? "" : ", p. \(n.page)") : "",
                                       open: { openInApp($0) },
                                       removeSense: { i, j in if let d = n.definition { keepDefinition(d.dropping(i, j)) } },
                                       remove: { keepDefinition(NDef(key: n.definition?.key ?? n.title.lowercased(), off: true)) },
                                       again: { keepDefinition(nil) })
                            .padding(.horizontal, 16).padding(.top, 10)
                            .onChange(of: m.notes.first(where: { $0.id == n.id })?.definition) { _, d in n.definition = d; saved?.definition = d }
                    }

                    // (a vocabulary word being read has no card of words above: its pictures get a slim card of their own)
                    if asEntry, hasPictures {
                        PictureStrip(urls: n.pictureURLs, adding: addingPicture).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
                            .padding(.horizontal, 16).padding(.top, 10)
                    }

                    if editing {
                    VStack(spacing: 0) {
                        Button { pick = "book" } label: {
                            HStack(spacing: 12) {
                                if n.bookTitle.isEmpty { RoundedRectangle(cornerRadius: 3).strokeBorder(Color(rgb: 0x626546), style: StrokeStyle(lineWidth: 1, dash: [4, 3])).frame(width: 30, height: 44) } else { NCover(title: n.bookTitle, url: n.bookCover, w: 30, h: 44) }
                                VStack(alignment: .leading, spacing: 1) { Text("FROM YOUR LIBRARY").font(.sans(11, .bold)).tracking(0.9).foregroundStyle(T.muted); Text(n.bookTitle.isEmpty ? "Choose a book" : n.bookTitle).font(.serif(17)).foregroundStyle(T.ink).multilineTextAlignment(.leading) }
                                Spacer(minLength: 0); Text(n.bookTitle.isEmpty ? "›" : "Change ›").font(.sans(14)).foregroundStyle(T.chev)
                            }.rowBox()
                        }.buttonStyle(.plain)
                        if !n.bookTitle.isEmpty {
                            line
                            HStack { Text("Page").font(.sans(14)).foregroundStyle(T.ink); Spacer()
                                TextField("", text: $n.page).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation).font(.sans(14)).foregroundStyle(T.ink).padding(.horizontal, 8).frame(width: 70, height: 32)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(T.group)).overlay(RoundedRectangle(cornerRadius: 8).stroke(T.softBd)) }.rowBox()
                        }
                        line
                        HStack(spacing: 10) { Text("Web link").font(.sans(14)).foregroundStyle(T.ink)
                            TextField("", text: $n.source, prompt: Text("Where it’s from (optional)").foregroundColor(T.muted)).focused($linkFocus).multilineTextAlignment(.trailing).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.sans(14)).foregroundStyle(T.ink) }.rowBox()
                        line
                        Button { pick = "link" } label: { HStack { Text("Link to another note").font(.sans(14)).foregroundStyle(T.ink); Spacer(); Text(n.linked.isEmpty ? "None ›" : "\(n.linked.count) linked ›").font(.sans(14)).foregroundStyle(T.chev) }.rowBox() }.buttonStyle(.plain)
                        line
                        Toggle(isOn: $n.isPrivate) { Text("Private").font(.sans(14)).foregroundStyle(T.ink) }.tint(T.green).rowBox()
                    }
                    .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule)).padding(.horizontal, 16).padding(.top, 10)
                    Text("Private notes are yours alone. Turn it off to let you share this one into the feed.").font(.sans(13)).foregroundStyle(T.muted).lineSpacing(2).padding(.horizontal, 20).padding(.top, 10)
                    if !n.isPrivate { Button("Share to the feed") { share() }.buttonStyle(PillStyle()).padding(.horizontal, 16).padding(.top, 12) }
                    if id != nil { Button("Delete note") { confirm = true }.font(.sans(15, .semibold)).foregroundStyle(T.danger).frame(maxWidth: .infinity).padding(.top, 26) }
                    }
                    Color.clear.frame(height: 60)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // as a note grows past the keyboard, the line being written is kept in view above it
            .onReceive(NotificationCenter.default.publisher(for: .lotmTypedAtEnd)) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("typing", anchor: .bottom) } }
            }
            }
        }
        .background(T.paper.ignoresSafeArea()).preferredColorScheme(.dark).tint(T.ink)
        .onAppear { if id == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { tick += 1 } } }
        .fullScreenCover(isPresented: $camera) { CameraPicker { img in camera = false; if let img { addingPicture = true; Task { if let u = await m.upload(img) { n.images.append(u) }; addingPicture = false } } }.ignoresSafeArea() }
        .onChange(of: photo) { _, it in
            guard let it else { return }
            Task { if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) { addingPicture = true; if let u = await m.upload(img) { n.images.append(u) }; addingPicture = false }; photo = nil }
        }
        .sheet(isPresented: Binding(get: { pick == "book" }, set: { if !$0 { pick = "" } })) { BookPicker(m: m) { b in n.bookTitle = b?.title ?? ""; n.bookAuthor = b?.author ?? ""; n.bookCover = b?.cover; if b == nil { n.page = "" }; pick = "" } }
        .sheet(isPresented: Binding(get: { pick == "link" }, set: { if !$0 { pick = "" } })) { linker }
        .alert("Add a topic", isPresented: Binding(get: { pick == "tag" }, set: { if !$0 { pick = "" } })) {
            TextField("virtue", text: $newTag).textInputAutocapitalization(.never)
            Button("Add") { for t in tagList(newTag) where !n.tags.contains(t) { n.tags.append(t) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this note?", isPresented: $confirm, titleVisibility: .visible) { Button("Delete", role: .destructive) { let x = n; close(); m.delete(x) } }
        .confirmationDialog("Save your changes?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Save") { save(thenClose: true) }
            Button("Discard changes", role: .destructive) { close() }
            Button("Keep editing", role: .cancel) {}
        }
    }
    /// Leaving a note that has been changed asks first.
    private func leave() {
        flushTyping()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let blank = [n.quotation, n.body, n.title].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if editing, (id == nil ? !blank : saved != n) { leaving = true } else { close() }
        }
    }
    private var line: some View { Color(rgb: 0x444731).frame(height: 1) }
    private var linker: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 8) {
                Text("Link to another note").font(.serif(18, .semibold)).foregroundStyle(T.ink).padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(m.notes.filter { $0.id != n.id }) { o in
                        let on = n.linked.contains(o.id)
                        Button { if on { n.linked.removeAll { $0 == o.id } } else { n.linked.append(o.id) }; Haptic.tap() } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.quotation.isEmpty ? (o.title.isEmpty ? o.body : o.title) : o.quotation).font(.written(15)).foregroundStyle(T.ink).lineLimit(2).multilineTextAlignment(.leading)
                                    if !o.bookTitle.isEmpty { Text(o.bookTitle).font(.sans(12)).foregroundStyle(T.muted).lineLimit(1) }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? T.ink : T.muted)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle()).overlay(alignment: .top) { T.groupLine.frame(height: 1) }
                        }.buttonStyle(.plain)
                    }
                    if m.notes.count < 2 { Text("No other notes yet.").font(.sans(15)).foregroundStyle(T.muted).padding(14).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(T.group))
            }
            .padding(.horizontal, 16)
        }
        .background(T.card.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private var hasPictures: Bool { !n.pictureURLs.isEmpty || addingPicture }
    /// A vocabulary word that is being read, not edited: shown as one dictionary-entry card.
    private var asEntry: Bool { n.kind == "vocab" && !editing && id != nil }
    private func keepDefinition(_ d: NDef?) { n.definition = d; saved?.definition = d; m.setDefinition(n.id, d) }
    private func save(thenClose: Bool = false) {
        flushTyping()
        let empty = [n.quotation, n.body, n.title].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !empty else { m.say("Write something first"); close(); return }
        var x = n
        x.body = x.body.trimmingCharacters(in: .whitespacesAndNewlines); x.title = x.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if x.kind != "quote", x.kind != "vocab" { x.kind = x.title.isEmpty ? "thought" : "entry" }
        for h in hashtags(x.body + "\n" + x.quotation) where !x.tags.contains(h) { x.tags.append(h) }
        if x.body != original { x.html = nil }        // the words changed here, so any formatting set on the web no longer fits them
        busy = true
        // a new note closes once kept; one already written stays open, read-only again
        Task {
            if await m.save(x, new: id == nil) {
                if id == nil || thenClose { close() } else { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil); n = x; saved = x; original = x.body; editing = false }
            }
            busy = false
        }
    }
    private func share() {
        flushTyping()
        let t = n.kind == "quote" ? "“\(n.quotation)”" + (n.bookTitle.isEmpty ? "" : " — \(n.bookTitle)" + (n.page.isEmpty ? "" : ", p. \(n.page)")) + (n.body.isEmpty ? "" : "\n\n\(n.body)") : n.body
        let name = web.feed?.myName ?? "", avatar = web.feed?.myAvatar
        close { web.composer.present(name: name, avatar: avatar, text: t) }
    }
}
private extension View { func rowBox() -> some View { padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) } }

/// A note's pictures: a row of thumbnails along the foot of its card, slid sideways when there are more than fit.
/// A tap opens one full screen to zoom. While the note is being edited each carries a ✕.
struct PictureStrip: View {
    let urls: [URL]
    var adding = false
    var remove: ((URL) -> Void)? = nil
    @State private var openAt: Int?
    private let w: CGFloat = 148, h: CGFloat = 110
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                    Color(rgb: 0x2a2d1d).frame(width: w, height: h)
                        .overlay(NetImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear })
                        .clipShape(RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                        .onTapGesture { openAt = i }.imageMenu(u)
                        .overlay(alignment: .topTrailing) { cross(u) }
                        .accessibilityLabel("Picture \(i + 1) of \(urls.count)").accessibilityAddTraits(.isButton)
                }
                if adding {
                    RoundedRectangle(cornerRadius: 10).fill(T.soft).frame(width: w, height: h).overlay { ProgressView().tint(T.muted) }.accessibilityLabel("Adding the picture")
                }
            }
            .padding(.horizontal, 16)
        }
        // the row runs to the card's edges and fades out at the right when there is more to slide to
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .black.opacity(urls.count + (adding ? 1 : 0) > 2 ? 0 : 1), location: 1)], startPoint: .leading, endPoint: .trailing))
        .accessibilityIdentifier("note-pictures")
        .fullScreenCover(item: Binding(get: { openAt.map { PhotoIndex(v: $0) } }, set: { openAt = $0?.v })) { b in Lightbox(urls: urls, start: b.v) }
    }
    @ViewBuilder private func cross(_ u: URL) -> some View {
        if let remove { Button { remove(u) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 24, height: 24).hit44(24, 24).background(Circle().fill(Color(rgb: 0x0c0e08, 0.6))) }.buttonStyle(.plain).padding(6).accessibilityLabel("Remove this picture") }
    }
}

// MARK: - The index

struct NoteIndex: View {
    @ObservedObject var m: NotesModel
    @Environment(\.closeScreen) private var close
    @State private var tab = "Books"
    private struct Row: Identifiable { let id: String; var label: String, sub = "", cover: String? = nil, count = 1, letter: String, filter: NFilter, sort: String }
    private func key(_ s: String) -> String { s.replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: [.regularExpression, .caseInsensitive]).lowercased() }
    private func letter(_ s: String) -> String { let c = key(s).first.map { String($0).uppercased() } ?? "#"; return c.rangeOfCharacter(from: .letters) != nil ? c : "#" }
    private var rows: [Row] {
        var d: [String: Row] = [:]
        func bump(_ r: Row) { if d[r.id] != nil { d[r.id]!.count += 1 } else { d[r.id] = r } }
        for n in m.notes {
            switch tab {
            case "Books": if !n.bookTitle.isEmpty { bump(Row(id: n.bookTitle, label: n.bookTitle, sub: n.bookAuthor, cover: n.bookCover, letter: letter(n.bookTitle), filter: .book(n.bookTitle), sort: key(n.bookTitle))) }
            case "Authors": if !n.bookAuthor.isEmpty { let last = n.bookAuthor.split(separator: " ").last.map(String.init) ?? n.bookAuthor; bump(Row(id: n.bookAuthor, label: n.bookAuthor, letter: letter(last), filter: .author(n.bookAuthor), sort: key(last))) }
            case "Topics": for t in n.tags { bump(Row(id: t, label: "#" + t, letter: letter(t), filter: .tag(t), sort: key(t))) }
            default: let k = String(n.createdRaw.prefix(7)); if k.count == 7 { bump(Row(id: k, label: monthName(k), letter: String(k.prefix(4)), filter: .month(k), sort: k)) }
            }
        }
        return tab == "Dates" ? d.values.sorted { $0.sort > $1.sort } : d.values.sorted { $0.sort < $1.sort }
    }
    var body: some View {
        let rows = rows, loose = m.notes.filter { $0.bookTitle.isEmpty }.count
        VStack(spacing: 0) {
            PageBar(title: "Index", back: "Notes", onBack: { close() }) { EmptyView() }
            Seg(options: ["Books", "Authors", "Topics", "Dates"], value: $tab).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        if i == 0 || rows[i - 1].letter != r.letter { Text(r.letter).font(.sans(12, .bold)).tracking(1).foregroundStyle(T.muted).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4) }
                        Button { m.filter = r.filter; close() } label: {
                            HStack(spacing: 12) {
                                if tab == "Books" { NCover(title: r.label, url: r.cover, w: 26, h: 38) }
                                VStack(alignment: .leading, spacing: 1) { Text(r.label).font(.serif(17)).foregroundStyle(T.ink).multilineTextAlignment(.leading); if !r.sub.isEmpty { Text(r.sub).font(.sans(13)).foregroundStyle(T.muted) } }
                                Spacer(minLength: 0)
                                Text("\(r.count)").font(.sans(14, .semibold)).foregroundStyle(T.ink); Text("›").foregroundStyle(T.muted)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle()).overlay(alignment: .bottom) { T.rule.frame(height: 1) }
                        }.buttonStyle(.plain)
                    }
                    if tab == "Books" && loose > 0 {
                        Button { m.filter = .loose; close() } label: {
                            HStack(spacing: 12) {
                                Text("—").foregroundStyle(T.ink).frame(width: 30, height: 30).background(Circle().fill(Color(rgb: 0x474a33)))
                                VStack(alignment: .leading, spacing: 1) { Text("Not linked to a book").font(.serif(17)).foregroundStyle(T.ink); Text("Thoughts and entries on their own").font(.sans(13)).foregroundStyle(T.muted) }
                                Spacer(minLength: 0)
                                Text("\(loose)").font(.sans(14, .semibold)).foregroundStyle(T.ink); Text("›").foregroundStyle(T.muted)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle()).overlay(alignment: .bottom) { T.rule.frame(height: 1) }
                        }.buttonStyle(.plain)
                    }
                    if rows.isEmpty && !(tab == "Books" && loose > 0) { Text("Nothing to index yet.").font(.serif(17)).foregroundStyle(T.muted).frame(maxWidth: .infinity).padding(40) }
                }
            }
        }
        .background(T.paper.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}

extension NNote {
    /// The first web link a note carries, in its Web link field or in its words: shown as a card beneath it.
    var firstLink: URL? {
        func web(_ s: String) -> URL? {
            guard let r = s.range(of: #"https?://[^\s<>\)\]]+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
            var t = String(s[r]); while let c = t.last, ".,;:!?".contains(c) { t.removeLast() }
            return URL(string: t)
        }
        let src = source.trimmingCharacters(in: .whitespaces)
        if !src.isEmpty { return web(src) ?? (src.contains(".") && !src.contains(" ") ? URL(string: "https://" + src) : nil) }
        return web(body) ?? web(quotation)
    }
}

extension NNote {
    /// A note as plain words, for sending outside the app.
    var shareText: String {
        var parts: [String] = []
        if !title.isEmpty { parts.append(title) }
        if !quotation.isEmpty { parts.append("“\(quotation)”") }
        if !bookTitle.isEmpty { parts.append("— " + (bookAuthor.isEmpty ? "" : bookAuthor + ", ") + bookTitle + (page.isEmpty ? "" : ", p. \(page)")) }
        if !body.isEmpty { parts.append(body) }
        let src = source.trimmingCharacters(in: .whitespaces)
        if !src.isEmpty, !body.contains(src) { parts.append(src) }
        return parts.joined(separator: "\n\n")
    }
}
/// Apple's share sheet for a note: its words, and its picture if it has one.
@MainActor func shareNote(_ n: NNote) {
    Task { @MainActor in
        var items: [Any] = [n.shareText]
        for u in n.pictureURLs { if let d = try? await URLSession.shared.data(from: u).0, let img = UIImage(data: d) { items.append(img) } }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        var top = root; while let p = top?.presentedViewController { top = p }
        vc.popoverPresentationController?.sourceView = top?.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: (top?.view.bounds.midX ?? 200), y: 80, width: 1, height: 1)
        top?.present(vc, animated: true)
    }
}
