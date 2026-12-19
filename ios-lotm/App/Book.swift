import SwiftUI

// A book's own page: what it is, how the club rates it, who has it on which shelf, when the club studied it, and the
// posts about it. One record per book (`editions`) behind it; the database gathers the page in one call (book_page).

struct BookID: Identifiable, Equatable { let id: String }

/// Opens a book's page from anywhere (a post's book, a shelf, the club's books).
@MainActor final class BookOpener: ObservableObject {
    static let shared = BookOpener()
    @Published var open: BookID?
    func show(_ id: String?) { guard let id, !id.isEmpty else { return }; open = BookID(id: id) }
}

private struct BReader: Identifiable { let id: String; var name: String, avatar: URL?, status: String?, page: Int?, rating: Int?, review: String?, reviewed: Date? }
private struct BPost: Identifiable { let id: String; var name: String, avatar: URL?, text: String, at: Date }
private struct BStudy: Identifiable { let id = UUID(); var at: Date, position: String?, place: String? }

@MainActor private final class BookModel: ObservableObject {
    let id: String
    @Published var loaded = false
    @Published var failed = false
    @Published var title = ""
    @Published var author: String?
    @Published var cover: URL?
    @Published var pages: Int?
    @Published var year: Int?
    @Published var publisher: String?
    @Published var url: String?
    @Published var avg: Double?
    @Published var count = 0
    @Published var shelves: [String: Int] = [:]
    @Published var readers: [BReader] = []
    @Published var studies: [BStudy] = []
    @Published var clubRead = false
    @Published var posts: [BPost] = []
    @Published var status: String?
    @Published var myPage: Int?
    @Published var rating: Int?
    @Published var review = ""
    @Published var notes = 0
    @Published var saving = false
    init(id: String) { self.id = id }

    private func db() async -> Supa? { (await Session.shared.auth()).map { Supa(a: $0) } }
    private func date(_ v: Any?) -> Date? { (v as? String).map { parseDate($0) } }

    func load() async {
        guard let db = await db() else { failed = true; return }
        do {
            let d = try await db.req("POST", "/rest/v1/rpc/book_page", json: ["p_edition": id])
            guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let b = o["book"] as? [String: Any] else { failed = true; return }
            title = b["title"] as? String ?? ""; author = b["author"] as? String
            cover = (b["cover"] as? String).flatMap(URL.init(string:)); pages = b["pages"] as? Int; year = b["year"] as? Int
            publisher = b["publisher"] as? String; url = b["url"] as? String
            let r = o["rating"] as? [String: Any]; avg = (r?["avg"] as? NSNumber)?.doubleValue; count = r?["count"] as? Int ?? 0
            shelves = (o["shelves"] as? [String: Int]) ?? [:]
            func reader(_ x: [String: Any]) -> BReader? {
                guard let u = x["user"] as? String else { return nil }
                return BReader(id: u, name: x["name"] as? String ?? "", avatar: (x["avatar"] as? String).flatMap(URL.init(string:)), status: x["status"] as? String,
                               page: x["page"] as? Int, rating: x["rating"] as? Int, review: x["review"] as? String, reviewed: date(x["reviewed"]))
            }
            readers = ((o["readers"] as? [[String: Any]]) ?? []).compactMap(reader) + ((o["reviewers"] as? [[String: Any]]) ?? []).compactMap(reader)
            studies = ((o["club"] as? [[String: Any]]) ?? []).compactMap { x in date(x["at"]).map { BStudy(at: $0, position: x["position"] as? String, place: x["place"] as? String) } }
            clubRead = o["clubRead"] as? Bool ?? false
            posts = ((o["posts"] as? [[String: Any]]) ?? []).compactMap { x in
                guard let i = x["id"] as? String else { return nil }
                return BPost(id: i, name: x["name"] as? String ?? "", avatar: (x["avatar"] as? String).flatMap(URL.init(string:)), text: x["text"] as? String ?? "", at: date(x["at"]) ?? Date())
            }
            let m = o["mine"] as? [String: Any]
            status = m?["status"] as? String; myPage = m?["page"] as? Int; rating = m?["rating"] as? Int
            review = m?["review"] as? String ?? ""; notes = m?["notes"] as? Int ?? 0
            loaded = true; failed = false
        } catch { failed = !loaded }
    }
    /// want, reading, finished, or none to take it off the shelves.
    func shelve(_ s: String) async -> Bool {
        guard let db = await db() else { return false }
        let before = status
        status = s == "none" ? nil : s
        do { _ = try await db.req("POST", "/rest/v1/rpc/set_shelf", json: ["p_edition": id, "p_status": s] as [String: Any]); await load(); return true }
        catch { status = before; return false }
    }
    func rate(_ n: Int?, text: String) async -> Bool {
        guard let db = await db() else { return false }
        saving = true; defer { saving = false }
        let before = rating
        rating = n
        let body: [String: Any] = ["p_edition": id, "p_rating": n as Any? ?? NSNull(), "p_review": text]
        do { _ = try await db.req("POST", "/rest/v1/rpc/review_book", json: body); await load(); return true }
        catch { rating = before; return false }
    }
}

/// Stars for a rating: filled to the value (halves shown), in the club's gold.
struct Stars: View {
    let value: Double
    var size: CGFloat = 14
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: value >= Double(i) ? "star.fill" : value >= Double(i) - 0.5 ? "star.leadinghalf.filled" : "star")
                    .font(.system(size: size, weight: .semibold)).foregroundStyle(Color(rgb: 0xd9b26a))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(String(format: "%.1f out of 5 stars", value))
    }
}

struct BookScreen: View {
    @StateObject private var m: BookModel
    let openPost: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var editing = false
    @State private var note: String?
    @State private var showAll = false
    @Namespace private var pill
    @FocusState private var typing: Bool

    init(id: String, openPost: @escaping (String) -> Void) { _m = StateObject(wrappedValue: BookModel(id: id)); self.openPost = openPost }

    var body: some View {
        ScrollView {
            if m.loaded { content.transition(.opacity) }
            else if m.failed {
                VStack(spacing: 12) {
                    Text("Couldn’t open this book.").font(.serif(19)).foregroundStyle(T.ink)
                    Button("Try again") { Task { await m.load() } }.font(.sans(15, .semibold)).foregroundStyle(T.ink)
                }.padding(.top, 80).frame(maxWidth: .infinity)
            } else { skeleton }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(T.paper.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(T.ink).frame(width: 32, height: 32).background(Circle().fill(T.card)).hit44(32, 32)
            }.buttonStyle(.plain).padding(14).accessibilityLabel("Close")
        }
        .overlay(alignment: .bottom) {
            if let note { Text(note).font(.sans(14, .semibold)).foregroundStyle(T.paper).padding(.horizontal, 16).frame(height: 40).background(Capsule().fill(T.ink)).padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Motion.base, value: m.loaded)
        .task { await m.load(); draft = m.review }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("book-page")
    }

    private func say(_ s: String) {
        withAnimation(Motion.base) { note = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation(Motion.base) { if note == s { note = nil } } }
    }

    private var skeleton: some View {
        HStack(alignment: .top, spacing: 16) {
            RoundedRectangle(cornerRadius: 6).fill(T.card).frame(width: 110, height: 166)
            VStack(alignment: .leading, spacing: 10) { ForEach(0..<3, id: \.self) { i in RoundedRectangle(cornerRadius: 4).fill(T.card).frame(width: [180, 120, 90][i], height: 16) } }
            Spacer()
        }.padding(20).padding(.top, 30).redacted(reason: .placeholder)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 26) {
            header
            shelfControl
            myReview
            if !m.readers.isEmpty { members }
            if !m.studies.isEmpty || m.clubRead { club }
            if !m.posts.isEmpty { postsList }
            if m.notes > 0 {
                Label("\(m.notes) \(m.notes == 1 ? "note" : "notes") on this book in your notebook", systemImage: "book.closed")
                    .font(.sans(14)).foregroundStyle(T.muted)
            }
            if let u = m.url.flatMap(URL.init(string:)) ?? URL(string: "https://www.amazon.com/s?k=" + ((m.title + " " + (m.author ?? "")).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) {
                Link(destination: u) { Label("Find this book", systemImage: "arrow.up.right").font(.sans(14, .semibold)).foregroundStyle(T.ink) }
            }
        }
        .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 60)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            NetImage(url: m.cover) { $0.resizable().scaledToFill() } placeholder: { Color(rgb: 0x55583d) }
                .frame(width: 110, height: 166).clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(m.title).font(.serif(24, .semibold)).foregroundStyle(T.ink).fixedSize(horizontal: false, vertical: true).padding(.trailing, 30)
                if let a = m.author { Text(a).font(.serif(17, italic: true)).foregroundStyle(T.muted) }
                if m.count > 0, let avg = m.avg {
                    HStack(spacing: 6) { Stars(value: avg, size: 14); Text(String(format: "%.1f · %d %@", avg, m.count, m.count == 1 ? "rating" : "ratings")).font(.sans(13)).foregroundStyle(T.muted) }
                } else { Text("No ratings yet").font(.sans(13)).foregroundStyle(T.muted) }
                let facts = [m.pages.map { "\($0) pages" }, m.year.map(String.init)].compactMap { $0 }
                if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.sans(13)).foregroundStyle(T.muted) }
                if m.clubRead || !m.studies.isEmpty {
                    Text("Read with LOTM").font(.sans(12, .bold)).tracking(0.5).foregroundStyle(Color(rgb: 0xd9b26a)).padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().stroke(Color(rgb: 0xd9b26a).opacity(0.6)))
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Want to read · Reading · Read, with the active one held by a sliding pill. Tapping the active one asks to remove it.
    @State private var confirmOff = false
    private var shelfControl: some View {
        let opts: [(String, String)] = [("want", "Want to read"), ("reading", "Reading"), ("finished", "Read")]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(opts, id: \.0) { k, label in
                    Button {
                        if m.status == k { confirmOff = true; return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(Motion.pill) { m.status = k }
                        Task { if !(await m.shelve(k)) { say("Couldn’t update your shelf") } }
                    } label: {
                        Text(label).font(.sans(14, .semibold)).foregroundStyle(m.status == k ? T.paper : T.ink).frame(maxWidth: .infinity).frame(height: 40)
                            .background { if m.status == k { Capsule().fill(T.ink).matchedGeometryEffect(id: "pill", in: pill) } }
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("shelf-\(k)").accessibilityAddTraits(m.status == k ? .isSelected : [])
                }
            }
            .padding(3).background(Capsule().fill(T.card)).overlay(Capsule().stroke(T.border))
            if m.status == "reading", let p = m.myPage, p > 0 { Text("You’re on page \(p)\(m.pages.map { " of \($0)" } ?? "")").font(.sans(13)).foregroundStyle(T.muted).padding(.leading, 6) }
        }
        .confirmationDialog("Take this book off your shelves?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { if await m.shelve("none") { say("Removed from your shelves") } } }
        }
    }

    private var myReview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your rating").font(.serif(19, .semibold)).foregroundStyle(T.ink)
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { i in
                    Button {
                        let n = m.rating == i ? nil : i       // tap the same star again to clear
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task { if !(await m.rate(n, text: m.review)) { say("Couldn’t save your rating") } }
                    } label: {
                        Image(systemName: (m.rating ?? 0) >= i ? "star.fill" : "star").font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color(rgb: 0xd9b26a)).frame(width: 44, height: 44).contentShape(Rectangle())
                            .scaleEffect((m.rating ?? 0) == i ? 1.08 : 1).animation(Motion.spring, value: m.rating)
                    }.buttonStyle(.plain).accessibilityLabel("\(i) star\(i == 1 ? "" : "s")").accessibilityIdentifier("star-\(i)").accessibilityAddTraits((m.rating ?? 0) >= i ? .isSelected : [])
                }
            }
            if editing || !m.review.isEmpty {
                TextField("What did you make of it?", text: $draft, axis: .vertical).lineLimit(3...10).focused($typing)
                    .font(.serif(17)).foregroundStyle(T.ink).padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border))
                    .accessibilityIdentifier("review-text")
                if draft != m.review {
                    HStack {
                        Button("Cancel") { draft = m.review; typing = false; if m.review.isEmpty { editing = false } }.font(.sans(14)).foregroundStyle(T.muted)
                        Spacer()
                        Button {
                            typing = false
                            Task { if await m.rate(m.rating, text: draft) { say(draft.isEmpty ? "Review removed" : "Review saved"); draft = m.review; if m.review.isEmpty { editing = false } } else { say("Couldn’t save your review") } }
                        } label: {
                            Text(m.saving ? "Saving…" : "Save review").font(.sans(14, .bold)).foregroundStyle(T.paper).padding(.horizontal, 16).frame(height: 38).background(Capsule().fill(T.ink))
                        }.buttonStyle(Press(scale: 0.96)).disabled(m.saving).accessibilityIdentifier("review-save")
                    }
                }
            } else {
                Button { editing = true; typing = true } label: { Label("Write a review", systemImage: "square.and.pencil").font(.sans(14, .semibold)).foregroundStyle(T.ink) }
                    .accessibilityIdentifier("review-write")
            }
        }
    }

    private func shelfWord(_ r: BReader) -> String {
        switch r.status {
        case "reading": return r.page.map { $0 > 0 ? "Reading · p. \($0)" : "Reading" } ?? "Reading"
        case "finished": return "Read"
        case "want": return "Wants to read"
        default: return "Reviewed"
        }
    }
    private var members: some View {
        let list = showAll ? m.readers : Array(m.readers.prefix(6))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("In the club").font(.serif(19, .semibold)).foregroundStyle(T.ink)
                Spacer()
                let s = m.shelves
                Text([("reading", "reading"), ("finished", "read"), ("want", "want to")].compactMap { k, w in (s[k] ?? 0) > 0 ? "\(s[k]!) \(w)" : nil }.joined(separator: " · "))
                    .font(.sans(13)).foregroundStyle(T.muted)
            }
            ForEach(list) { r in
                HStack(alignment: .top, spacing: 12) {
                    Face(name: r.name, url: r.avatar, s: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(r.name).font(.sans(15, .semibold)).foregroundStyle(T.ink)
                            if let n = r.rating { Stars(value: Double(n), size: 11) }
                        }
                        Text(shelfWord(r)).font(.sans(13)).foregroundStyle(T.muted)
                        if let t = r.review, !t.isEmpty { Text(t).font(.serif(16)).foregroundStyle(T.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 3) }
                    }
                    Spacer(minLength: 0)
                }
            }
            if m.readers.count > 6 && !showAll {
                Button("Show all \(m.readers.count)") { withAnimation(Motion.base) { showAll = true } }.font(.sans(14, .semibold)).foregroundStyle(T.ink)
            }
        }
    }

    private var club: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Studied together").font(.serif(19, .semibold)).foregroundStyle(T.ink)
            if m.studies.isEmpty { Text("On the club’s list of books read.").font(.sans(14)).foregroundStyle(T.muted) }
            ForEach(m.studies.prefix(8)) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())).font(.sans(14, .semibold)).foregroundStyle(T.ink)
                    let more = [s.position.flatMap { $0 == "TBD" || $0.isEmpty ? nil : $0 }, s.place].compactMap { $0 }
                    if !more.isEmpty { Text(more.joined(separator: " · ")).font(.sans(13)).foregroundStyle(T.muted) }
                }
            }
        }
    }

    private var postsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Posts about it").font(.serif(19, .semibold)).foregroundStyle(T.ink)
            ForEach(m.posts) { p in
                Button { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openPost(p.id) } } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Face(name: p.name, url: p.avatar, s: 30)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(p.name).font(.sans(14, .semibold)).foregroundStyle(T.ink); Text(p.at.formatted(.dateTime.month(.abbreviated).day())).font(.sans(13)).foregroundStyle(T.muted) }
                            Text(p.text).font(.serif(16)).foregroundStyle(T.ink).lineLimit(4).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 14).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 14).stroke(T.border))
                }.buttonStyle(Press(scale: 0.98))
            }
        }
    }
}
