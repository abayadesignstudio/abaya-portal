import SwiftUI

// The paper airplane under a post (as Threads): send the post into one or more chats, with a note if you like.
// The post travels as a card sealed inside an ordinary chat message (`ps` in the message), end-to-end encrypted like
// the rest; tapping the card opens the post.

/// Opens a post from anywhere (a chat card): the same post screen the feed opens.
@MainActor func openPostFromChat(_ id: String) {
    guard let web = AppDelegate.web else { return }
    web.openPost(id, people: web.feed?.people ?? [:], reply: false)
}

/// A post sent into a chat: who wrote it, the start of its words, its first photo. Tap opens it.
struct ChatPostCard: View {
    let ref: CPostRef
    let author: CMember?
    var body: some View {
        Button { Haptic.tap(); openPostFromChat(ref.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Face(name: author?.name ?? "", url: author?.avatar, s: 22)
                    Text(author?.name ?? "Member").font(.memberName(14)).foregroundStyle(T.ink).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.top, 10)
                if !ref.text.isEmpty {
                    Text(ref.text).font(.written(16)).foregroundStyle(T.ink).lineLimit(5).multilineTextAlignment(.leading)
                        .padding(.horizontal, 12).padding(.top, 6)
                }
                if let ph = ref.photo {
                    NetImage(url: ph) { $0.resizable().scaledToFill() } placeholder: { T.rule.opacity(0.4) }
                        .frame(width: 226, height: 150).clipShape(RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12).padding(.top, 8)
                }
                Text("View post").font(.sans(12, .semibold)).foregroundStyle(T.muted).padding(.horizontal, 12).padding(.vertical, 9)
            }
            .frame(width: 250, alignment: .leading)
            .background(T.card).clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
        }
        .buttonStyle(Press(scale: 0.98)).accessibilityLabel("Post by \(author?.name ?? "a member")").accessibilityIdentifier("chat-post")
    }
}

/// Pick chats or members, add a note, send.
struct SendPostSheet: View {
    let post: CPostRef
    @ObservedObject private var s = ChatSession.shared
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String] = []          // "c:<chat id>" or "u:<member id>", in the order picked
    @State private var note = ""
    @State private var query = ""
    @State private var sending = false
    @State private var problem: String?

    private var chats: [Convo] {
        let q = query.lowercased()
        return s.convos.filter { $0.kind != "direct" && (q.isEmpty || s.name($0).lowercased().contains(q)) }
    }
    private var members: [CMember] {
        let q = query.lowercased()
        return s.people.values.filter { $0.id != s.me && !s.blocked.contains($0.id) && (q.isEmpty || $0.name.lowercased().contains(q)) }
            .sorted { (recent[$0.id] ?? .distantPast, $1.name) > (recent[$1.id] ?? .distantPast, $0.name) }
    }
    /// When you last talked with each member one to one: those come first.
    private var recent: [String: Date] {
        var out: [String: Date] = [:]
        for c in s.convos where c.kind == "direct" { if let o = c.members.first(where: { $0 != s.me }) { out[o] = c.last } }
        return out
    }

    var body: some View {
        NavigationStack {
            Group {
                switch s.stage {
                case .ready: list
                case .loading: ListSkeleton(rows: 7, face: 40)
                case .failed(let why): message(why)
                default: message("Open Chat once to set up your chat key; then you can send posts to members.")
                }
            }
            .background(T.paper)
            .navigationTitle("Send in chat").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("send-cancel") } }
        }
        .accessibilityIdentifier("send-sheet")
        .task { if s.stage != .ready { await s.start(AppDelegate.web?.view) } }
    }

    private func message(_ t: String) -> some View {
        Text(t).font(.sans(15)).foregroundStyle(T.muted).multilineTextAlignment(.center).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(T.muted)
                TextField("Search", text: $query).font(.sans(16)).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .padding(.horizontal, 12).frame(height: 38).background(Capsule().fill(T.card)).padding(.horizontal, 16).padding(.vertical, 8)
            List {
                if !chats.isEmpty {
                    Section("Chats") { ForEach(chats) { c in row("c:" + c.id, s.name(c), sub: c.kind == "club" ? "Everyone in the club" : "\(c.members.count) people") { ConvoFace(s: s, c: c, size: 40) } } }
                }
                Section("Members") {
                    ForEach(members, id: \.id) { p in
                        row("u:" + p.id, p.name, sub: p.agree == nil ? "Hasn’t opened chat yet" : nil, off: p.agree == nil) { Face(name: p.name, url: p.avatar, s: 40) }
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            if !picked.isEmpty { footer.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.snappy, value: picked.isEmpty)
    }

    private func row<F: View>(_ key: String, _ name: String, sub: String?, off: Bool = false, @ViewBuilder face: () -> F) -> some View {
        let on = picked.contains(key)
        return Button {
            Haptic.tap()
            if on { picked.removeAll { $0 == key } } else { picked.append(key) }
        } label: {
            HStack(spacing: 12) {
                face()
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.sans(16, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                    if let sub { Text(sub).font(.sans(13)).foregroundStyle(T.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(on ? T.ink : T.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(off).opacity(off ? 0.45 : 1)
        .listRowBackground(Color.clear)
        .accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let problem { Text(problem).font(.sans(13)).foregroundStyle(T.danger) }
            HStack(spacing: 10) {
                TextField("Add a note", text: $note, axis: .vertical).font(.sans(16)).lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 20).fill(T.card))
                Button { Task { await send() } } label: {
                    Group { if sending { ProgressView().tint(T.paper) } else { GlyphView(n: "send", s: 18, w: 2) } }
                        .foregroundStyle(T.paper).frame(width: 40, height: 40).background(Circle().fill(T.ink))
                }
                .buttonStyle(Press(scale: 0.92)).disabled(sending).accessibilityLabel("Send").accessibilityIdentifier("send-post")
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .background(T.paper.shadow(.drop(color: .black.opacity(0.25), radius: 8, y: -2)))
    }

    private func send() async {
        sending = true; problem = nil
        defer { sending = false }
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var failed: [String] = []
        for key in picked {
            let id = String(key.dropFirst(2))
            var c: Convo? = s.convos.first(where: { $0.id == id })
            if key.hasPrefix("u:") { c = await s.direct(with: id) }
            guard let c else { failed.append(key); continue }
            let m = s.model(c)
            guard await m.ready() else { failed.append(key); continue }
            m.send(words, attach: nil, replyTo: nil, post: post)
        }
        // one send counts once on the post's paper airplane, however many chats it went to (the server can't see
        // inside a message, so the app says so itself)
        if failed.count < picked.count {
            if let db = s.db { _ = try? await db.req("POST", "/rest/v1/post_sends", json: ["aside_id": post.id], prefer: "return=minimal") }
            NotificationCenter.default.post(name: .lotmSent, object: nil, userInfo: ["id": post.id])
        }
        if failed.isEmpty {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } else {
            picked = failed
            problem = failed.count == 1 ? "Couldn’t send to that chat yet. Try again in a moment." : "Couldn’t send to \(failed.count) chats yet. Try again in a moment."
        }
    }
}

extension CPostRef {
    init(_ p: FPost) {
        let words = p.showTitle ? p.title + "\n" + p.body : p.body
        self.init(id: p.id, user: p.userId, text: words.trimmingCharacters(in: .whitespacesAndNewlines), photo: p.photos.first ?? p.thumb)
    }
    init(_ p: NPost) {
        let words = p.showTitle ? p.title + "\n" + p.body : p.body
        self.init(id: p.id, user: p.userId, text: words.trimmingCharacters(in: .whitespacesAndNewlines), photo: p.photos.first)
    }
}
