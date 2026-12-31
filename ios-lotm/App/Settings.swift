import SwiftUI
import PhotosUI
import WebKit

// The Settings tab, native and in the app's own design: your profile, notifications and devotion reminders, drafts,
// saved posts, muted members, and (for administrators) members waiting for approval and reports.

struct Me { var name = "", bio = "", avatar: URL? = nil, role = "member", since = "" }
struct Pref: Equatable { var tagged = true, likes = true, study = true, reading = true, email = false }
struct Reminders: Equatable { var morning = false, noon = false, evening = false, morningAt = "07:00", noonAt = "12:00", eveningAt = "19:00" }
private struct Draft: Identifiable { let id: String, title: String, when: Date, scheduled: Bool; var article = false }
private struct Report: Identifiable { let id: String, reporter: String, reason: String, post: String?, created: Date }

/// A post or note the server is keeping for 30 days after it was deleted.
struct Binned: Identifiable { let id: String, note: Bool, user: String, by: String?, text: String, deleted: Date, kind: String }

private enum SettingsSheet: String, Identifiable { case profile, members, notifications, drafts, mutes, reports, seasons, bin, guests, tickets, password; var id: String { rawValue } }

final class SettingsModel: ObservableObject {
    @Published var me = Me()
    @Published var prefs = Pref()
    @Published var reminders = Reminders()
    @Published fileprivate var drafts: [Draft] = []
    @Published var mutes: [String] = []
    @Published var members: [(String, Person, String)] = []      // id, person, role
    @Published var pending: [(String, Person)] = []
    @Published fileprivate var reports: [Report] = []
    @Published var bin: [Binned] = []
    @Published var binError: String?
    @Published var loaded = false
    var admin: Bool { me.role == "administrator" }
    weak var feed: FeedModel?

    @MainActor func load() async {
        guard let a = await feed?.auth() else { return }; let db = Supa(a: a)
        async let P = db.rows("/rest/v1/profiles?id=eq.\(a.me)&select=display_name,bio,avatar_url,role,created_at")
        async let N = db.rows("/rest/v1/notification_preferences?user_id=eq.\(a.me)&select=*")
        async let R = db.rows("/rest/v1/devotion_reminders?user_id=eq.\(a.me)&select=morning,noon,evening,morning_at,noon_at,evening_at")
        async let D = db.rows("/rest/v1/post_drafts?user_id=eq.\(a.me)&select=id,title,body,updated_at,post_format&order=updated_at.desc")
        async let SC = db.rows("/rest/v1/asides?user_id=eq.\(a.me)&publish_at=not.is.null&select=id,title,publish_at&order=publish_at")
        async let M = db.rows("/rest/v1/member_mutes?user_id=eq.\(a.me)&select=muted_user_id")
        async let ALL = db.rows("/rest/v1/profiles?select=id,display_name,avatar_url,role,status&order=display_name")
        guard let res = try? await (P, N, R, D, SC, M, ALL) else { return }
        let (p, n, r, d, sc, m, all) = res
        if let x = p.first {
            me = Me(name: x["display_name"] as? String ?? "", bio: x["bio"] as? String ?? "", avatar: (x["avatar_url"] as? String).flatMap(URL.init(string:)),
                    role: x["role"] as? String ?? "member", since: String((x["created_at"] as? String ?? "").prefix(4)))
        }
        if let x = n.first {
            prefs = Pref(tagged: x["tagged_posts"] as? Bool ?? true, likes: x["likes"] as? Bool ?? true, study: x["next_study"] as? Bool ?? true,
                         reading: x["reading_changes"] as? Bool ?? true, email: x["email_notifications"] as? Bool ?? false)
        }
        if let x = r.first {
            let t = { (k: String, d: String) in String((x[k] as? String ?? d).prefix(5)) }
            reminders = Reminders(morning: x["morning"] as? Bool ?? false, noon: x["noon"] as? Bool ?? false, evening: x["evening"] as? Bool ?? false,
                                  morningAt: t("morning_at", "07:00"), noonAt: t("noon_at", "12:00"), eveningAt: t("evening_at", "19:00"))
        }
        drafts = sc.map { Draft(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "Untitled", when: parseDate($0["publish_at"]), scheduled: true) }
            + d.map { x in Draft(id: x["id"] as? String ?? "", title: (x["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String((x["body"] as? String ?? "Untitled").prefix(60)), when: parseDate(x["updated_at"]), scheduled: false, article: x["post_format"] as? String == "article") }
        mutes = m.compactMap { $0["muted_user_id"] as? String }
        let person = { (x: [String: Any]) in Person(name: x["display_name"] as? String ?? "", avatar: (x["avatar_url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }) }
        members = all.filter { $0["status"] as? String == "approved" }.map { ($0["id"] as? String ?? "", person($0), $0["role"] as? String ?? "member") }
        if admin {
            pending = all.filter { $0["status"] as? String == "pending" }.map { ($0["id"] as? String ?? "", person($0)) }
            let rep = (try? await db.rows("/rest/v1/reports?status=eq.open&select=id,reporter_id,reason,aside_id,created_at&order=created_at.desc")) ?? []
            reports = rep.map { Report(id: $0["id"] as? String ?? "", reporter: $0["reporter_id"] as? String ?? "", reason: $0["reason"] as? String ?? "", post: $0["aside_id"] as? String, created: parseDate($0["created_at"])) }
        }
        loaded = true
        await loadBin()
    }
    @MainActor func savePrefs() async {
        guard let a = await feed?.auth() else { return }
        _ = try? await Supa(a: a).req("POST", "/rest/v1/notification_preferences?on_conflict=user_id", json: ["user_id": a.me, "tagged_posts": prefs.tagged, "likes": prefs.likes, "next_study": prefs.study,
            "reading_changes": prefs.reading, "email_notifications": prefs.email, "updated_at": ISO8601DateFormatter().string(from: Date())], prefer: "resolution=merge-duplicates")
    }
    @MainActor func saveReminders() async {
        guard let a = await feed?.auth() else { return }
        _ = try? await Supa(a: a).req("POST", "/rest/v1/devotion_reminders?on_conflict=user_id", json: ["user_id": a.me, "morning": reminders.morning, "noon": reminders.noon, "evening": reminders.evening,
            "morning_at": reminders.morningAt, "noon_at": reminders.noonAt, "evening_at": reminders.eveningAt, "tz": TimeZone.current.identifier,
            "updated_at": ISO8601DateFormatter().string(from: Date())], prefer: "resolution=merge-duplicates")
    }
    @MainActor func saveProfile(name: String, bio: String) async -> String? {
        guard let a = await feed?.auth() else { return "You’re signed out." }
        do { try await Supa(a: a).req("PATCH", "/rest/v1/profiles?id=eq.\(a.me)", json: ["display_name": name, "bio": bio.isEmpty ? NSNull() as Any : bio as Any]); me.name = name; me.bio = bio; await feed?.load(quiet: true); return nil }
        catch { return error.localizedDescription }
    }
    @MainActor func setPhoto(_ img: UIImage, field: String) async -> String? {
        guard let a = await feed?.auth() else { return "You’re signed out." }; let db = Supa(a: a)
        do {
            let url = try await db.upload(img, bucket: "avatars")
            try await db.req("PATCH", "/rest/v1/profiles?id=eq.\(a.me)", json: [field: url])
            if field == "avatar_url" { me.avatar = URL(string: url) }
            await feed?.load(quiet: true); return nil
        } catch { return error.localizedDescription }
    }
    @MainActor func decide(_ id: String, approve: Bool) async {
        pending.removeAll { $0.0 == id }
        guard let a = await feed?.auth() else { return }
        _ = try? await Supa(a: a).req("PATCH", "/rest/v1/profiles?id=eq.\(id)", json: ["status": approve ? "approved" : "rejected"])
        await load()
    }
    @MainActor func unmute(_ id: String) async {
        mutes.removeAll { $0 == id }; ChatSession.shared.blocked.remove(id)
        guard let a = await feed?.auth() else { return }
        _ = try? await Supa(a: a).req("DELETE", "/rest/v1/member_mutes?user_id=eq.\(a.me)&muted_user_id=eq.\(id)")
        await feed?.load(quiet: true)
    }
    /// Deletes rows and throws unless at least one actually went (a refused delete reports no error by itself).
    private func deleteChecked(_ db: Supa, _ path: String, via: String) async throws {
        let d = try await db.req("DELETE", path, prefer: "return=representation", extra: ["X-LOTM-Via": via])
        if ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] ?? []).isEmpty { throw db.err("The server didn’t allow it.") }
    }
    @MainActor fileprivate func deleteScheduled(_ d: Draft) async {
        guard let a = await feed?.auth() else { binError = "You’re signed out."; return }
        do { try await deleteChecked(Supa(a: a), "/rest/v1/asides?id=eq.\(d.id)", via: "settings: scheduled post > Delete > confirmed"); drafts.removeAll { $0.id == d.id }; await loadBin() }
        catch { binError = "Couldn’t delete it: \(error.localizedDescription)" }
    }
    @MainActor fileprivate func resolve(_ r: Report, removePost: Bool) async {
        guard let a = await feed?.auth() else { binError = "You’re signed out."; return }; let db = Supa(a: a)
        do {
            if removePost, let p = r.post { try await deleteChecked(db, "/rest/v1/asides?id=eq.\(p)", via: "settings: report > Remove post") }
            try await db.req("PATCH", "/rest/v1/reports?id=eq.\(r.id)", json: ["status": removePost ? "resolved" : "dismissed"])
            reports.removeAll { $0.id == r.id }
            if removePost { await feed?.load(quiet: true); await loadBin() }
        } catch { binError = "Couldn’t \(removePost ? "remove the post" : "dismiss the report"): \(error.localizedDescription)" }
    }

    // MARK: Recently deleted
    @MainActor func loadBin() async {
        guard let a = await feed?.auth() else { return }; let db = Supa(a: a)
        do {
            // members see their own; administrators see every member's deleted posts (row-level policy)
            async let P = db.rows("/rest/v1/deleted_asides?select=id,user_id,deleted_by,deleted_at,post&order=deleted_at.desc&limit=80")
            async let N = db.rows("/rest/v1/deleted_notes?user_id=eq.\(a.me)&select=id,user_id,deleted_at,note&order=deleted_at.desc&limit=80")
            let (ps, ns) = try await (P, N)
            let ids = Set(ps.compactMap { $0["id"] as? String })
            func clip(_ t: String) -> String { let w = t.split(whereSeparator: \.isWhitespace); return w.prefix(16).joined(separator: " ") + (w.count > 16 ? "…" : "") }
            let posts = ps.compactMap { x -> Binned? in
                let post = x["post"] as? [String: Any] ?? [:]
                if let root = post["thread_root_id"] as? String, ids.contains(root) { return nil }   // a thread's later parts come back with its first
                let t = ((post["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? post["body"] as? String ?? "")
                return (x["id"] as? String).map { Binned(id: $0, note: false, user: x["user_id"] as? String ?? "", by: x["deleted_by"] as? String,
                                                         text: clip(t.isEmpty ? (((post["thumbnail_url"] as? String) != nil || !((post["image_urls"] as? [String]) ?? []).isEmpty) ? "(photo post)" : "(no text)") : t), deleted: parseDate(x["deleted_at"]), kind: "Post") }
            }
            let notes = ns.compactMap { x -> Binned? in
                let n = x["note"] as? [String: Any] ?? [:]
                let t = ((n["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? n["body"] as? String ?? "")
                return (x["id"] as? String).map { Binned(id: $0, note: true, user: a.me, by: a.me, text: clip(t.isEmpty ? "(empty note)" : t), deleted: parseDate(x["deleted_at"]), kind: (n["kind"] as? String).map { $0.capitalized } ?? "Note") }
            }
            bin = (posts + notes).sorted { $0.deleted > $1.deleted }
        } catch { binError = "Couldn’t load Recently deleted: \(error.localizedDescription)" }
    }
    @MainActor func restore(_ b: Binned) async -> Bool {
        guard let a = await feed?.auth() else { binError = "You’re signed out."; return false }
        do {
            try await Supa(a: a).req("POST", "/rest/v1/rpc/\(b.note ? "restore_note" : "restore_aside")", json: ["p_id": b.id])
            bin.removeAll { $0.id == b.id }
            if b.note { await NotesModel.shared.load() } else { NotificationCenter.default.post(name: .lotmFeedChanged, object: nil) }
            return true
        } catch { binError = "Couldn’t restore it: \(error.localizedDescription)"; return false }
    }
}

struct SettingsScreen: View {
    @ObservedObject var feed: FeedModel
    @ObservedObject var web: WebModel
    @StateObject private var m = SettingsModel()
    @State private var sheet: SettingsSheet?
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var deletingAccount = false
    @State private var deleteError: String?
    /// A draft to open in the writer once the Drafts sheet has gone (iOS can't present over a closing sheet).
    @State private var draftAfter: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings").font(.serif(20, .semibold)).tracking(-0.2).foregroundStyle(T.ink).padding(.horizontal, 20).padding(.top, 12)
                    Button { Haptic.tap(); openProfileEdit(feed) } label: {
                        HStack(spacing: 14) {
                            Face(name: m.me.name, url: m.me.avatar, s: 60)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.me.name).font(.sans(17, .bold)).foregroundStyle(T.ink)
                                Text("\(m.me.role.capitalized)\(m.me.since.isEmpty ? "" : " · since \(m.me.since)")").font(.sans(14)).foregroundStyle(T.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Chevron()
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
                        .padding(.horizontal, 16).padding(.top, 10)
                    }.buttonStyle(Press(scale: 0.98))

                    Card14 {
                        GroupRow(icon: "members", label: "Members", action: { sheet = .members }) { HStack(spacing: 8) { CountText(n: m.members.count); LikeBadge(n: m.admin ? m.pending.count : 0); Chevron() } }; GroupLine()
                        GroupRow(icon: "bell", label: "Notifications", action: { sheet = .notifications }) { Chevron() }; GroupLine()
                        GroupRow(icon: "pencil", label: "Drafts and scheduled", action: { sheet = .drafts }) { HStack(spacing: 8) { CountText(n: m.drafts.count); Chevron() } }; GroupLine()
                        GroupRow(icon: "bookmark", label: "Saved posts", action: { presentSlide(SavedScreen(feed: feed)) }) { Chevron() }; GroupLine()
                        GroupRow(icon: "trash", label: "Recently deleted", action: { sheet = .bin }) { HStack(spacing: 8) { CountText(n: m.bin.count); Chevron() } }; GroupLine()
                        GroupRow(icon: "calendar", label: "Past tickets", action: { sheet = .tickets }) { Chevron() }
                    }
                    .padding(.top, 12)
                    Card14 {
                        GroupRow(icon: "mute", label: "Blocked members", action: { sheet = .mutes }) { HStack(spacing: 8) { CountText(n: m.mutes.count); Chevron() } }
                        if m.admin { GroupLine(); GroupRow(icon: "flag", label: "Reports", action: { sheet = .reports }) { HStack(spacing: 8) { LikeBadge(n: m.reports.count); Chevron() } } }
                        if m.admin { GroupLine(); GroupRow(icon: "calendar", label: "Seasonal header", action: { sheet = .seasons }) { Chevron() } }
                        if m.admin { GroupLine(); GroupRow(icon: "members", label: "Concert tickets", action: { sheet = .guests }) { Chevron() } }
                    }
                    .padding(.top, 12)
                    if m.admin { Text("Reports, the seasonal header and the concert guest list are shown to administrators only.").font(.sans(12)).foregroundStyle(T.muted).padding(.horizontal, 30).padding(.top, 6) }
                    Card14 {
                        GroupRow(icon: "link", label: "Open the classic site", action: { openInApp(URL(string: "https://lotmstudy.org/?classic=1")!) }) { Text("↗").font(.sans(15)).foregroundStyle(T.chev) }; GroupLine()
                        GroupRow(icon: "link", label: "Terms of Use", action: { openInApp(URL(string: "https://lotmstudy.org/terms")!) }) { Text("↗").font(.sans(15)).foregroundStyle(T.chev) }; GroupLine()
                        GroupRow(icon: "link", label: "Privacy Policy", action: { openInApp(URL(string: "https://lotmstudy.org/privacy")!) }) { Text("↗").font(.sans(15)).foregroundStyle(T.chev) }; GroupLine()
                        GroupRow(icon: "link", label: "Help and support", action: { openInApp(URL(string: "https://lotmstudy.org/support")!) }) { Text("↗").font(.sans(15)).foregroundStyle(T.chev) }; GroupLine()
                        GroupRow(icon: "settings", label: "Change password", action: { sheet = .password }) { Chevron() }; GroupLine()
                        GroupRow(icon: "logout", label: "Sign out", danger: true, action: { confirmSignOut = true }) { EmptyView() }
                    }
                    .padding(.top, 12)
                    Card14 {
                        GroupRow(icon: "trash", label: deletingAccount ? "Deleting…" : "Delete account", danger: true, action: { if !deletingAccount { confirmDelete = true } }) { EmptyView() }
                    }
                    .padding(.top, 12)
                    Text("Deleting your account permanently removes your profile, posts, replies, notes and chat keys.").font(.sans(12)).foregroundStyle(T.muted).padding(.horizontal, 30).padding(.top, 6)
                    Text("Life of the Mind · version 2.0").font(.sans(12)).foregroundStyle(T.muted).frame(maxWidth: .infinity).padding(.top, 14)
                    Color.clear.frame(height: 110)
                }
            }
            .refreshable { await Task { await m.load() }.value }
        }
        .background(T.paper.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { m.feed = feed; await m.load() }
        .onReceive(NotificationCenter.default.publisher(for: .lotmProfileChanged)) { _ in Task { await m.load() } }
        .onReceive(NotificationCenter.default.publisher(for: .lotmDraftsChanged)) { _ in Task { await m.load() } }
        .sheet(item: $sheet, onDismiss: {
            if let id = draftAfter { draftAfter = nil; web.composer.present(name: feed.myName, avatar: feed.myAvatar, draft: id) }
        }) { s in sheetView(s).presentationDetents([.medium, .large]) }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete my account", role: .destructive) { Task { await deleteAccount() } }
        } message: { Text("This permanently removes your profile, posts, replies, notes and chat keys. It cannot be undone.") }
        .alert("Something went wrong", isPresented: Binding(get: { m.binError != nil && sheet == nil }, set: { if !$0 { m.binError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(m.binError ?? "") }
        .alert("Couldn’t delete the account", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(deleteError ?? "") }
        .confirmationDialog("Sign out of Life of the Mind?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task { await Session.shared.signOut() }
                web.select(.feed)
            }
        }
    }

    private func deleteAccount() async {
        guard let a = await feed.auth() else { deleteError = "You’re not signed in."; return }
        deletingAccount = true; defer { deletingAccount = false }
        do {
            _ = try await Supa(a: a).req("POST", "/functions/v1/delete-account", json: ["confirm": "DELETE"])
            UserDefaults.standard.removeObject(forKey: "lotm.me"); UserDefaults.standard.removeObject(forKey: "lotm.feed." + a.me)
            await Session.shared.signOut()
            web.select(.feed)
        } catch { deleteError = error.localizedDescription }
    }

    @ViewBuilder private func sheetView(_ s: SettingsSheet) -> some View {
        switch s {
        case .profile: ProfileSheet(m: m) { sheet = nil; web.go("/member/\(feed.me)") }
        case .members: MembersSheet(m: m) { id in sheet = nil; web.go("/member/\(id)") }
        case .notifications: NotificationsSheet(m: m)
        case .drafts: DraftsSheet(m: m) { d in
            // Posts open in the app's writer; articles still in the website's editor.
            if d.article { sheet = nil; web.go("/write?draft=\(d.id)") } else { draftAfter = d.id; sheet = nil }
        }
        case .mutes: MutesSheet(m: m, people: feed.people)
        case .reports: ReportsSheet(m: m, people: feed.people) { id in sheet = nil; feed.open(id, false) }
        case .seasons: SeasonsSheet(auth: { await feed.auth() })
        case .bin: BinSheet(m: m, people: feed.people)
        case .guests: GuestsSheet(auth: { await feed.auth() })
        case .tickets: PastTicketsSheet(auth: { await feed.auth() })
        case .password: PasswordSheet { sheet = nil }
        }
    }
}

// MARK: - Sheets (the app's .sheet: card colour, grab bar, .group lists)

private struct SheetEyebrow: View {
    let t: String
    var body: some View { Eyebrow(t: t).padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 2) }
}
private struct Note: View {
    let t: String
    var body: some View { Text(t).font(.sans(12.5)).foregroundStyle(T.muted).lineSpacing(3).padding(.horizontal, 30).padding(.top, 6) }
}
/// Settings › Change password: the current password, then the new one twice.
private struct PasswordSheet: View {
    let done: () -> Void
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var said = ""
    @State private var changed = false
    private var ready: Bool { !current.isEmpty && new.count >= 8 && new == again && !busy }
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 12) {
                Text("Change password").font(.serif(22, .semibold)).foregroundStyle(T.ink)
                if changed {
                    Text("Your password is changed. Use the new one the next time you sign in.").font(.sans(15)).foregroundStyle(T.ink).accessibilityIdentifier("password-changed")
                    Button { done() } label: { Text("Done").font(.sans(16, .semibold)).foregroundStyle(T.paper).frame(maxWidth: .infinity).frame(height: 46).background(Capsule().fill(T.ink)) }.buttonStyle(.plain)
                } else {
                    secret("Current password", $current, .password, "password-current")
                    secret("New password (8 characters or more)", $new, .newPassword, "password-new")
                    secret("New password again", $again, .newPassword, "password-again")
                    if !said.isEmpty { Text(said).font(.sans(14)).foregroundStyle(T.like).accessibilityIdentifier("password-said") }
                    else if !again.isEmpty && new != again { Text("The two new passwords don’t match.").font(.sans(14)).foregroundStyle(T.muted) }
                    Button {
                        busy = true; said = ""
                        Task {
                            do { try await Session.shared.changePassword(current: current, new: new); changed = true }
                            catch { said = error.localizedDescription }
                            busy = false
                        }
                    } label: {
                        Text(busy ? "Saving…" : "Save password").font(.sans(16, .semibold)).foregroundStyle(T.paper).frame(maxWidth: .infinity).frame(height: 46)
                            .background(Capsule().fill(T.ink)).opacity(ready ? 1 : 0.4)
                    }
                    .buttonStyle(.plain).disabled(!ready).accessibilityIdentifier("password-save")
                    Text("Forgotten the current one? Sign out and use “Forgot password?” on the sign-in screen.").font(.sans(13)).foregroundStyle(T.muted)
                }
            }
            .padding(.horizontal, 16)
        }
        .background(T.card.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private func secret(_ label: String, _ text: Binding<String>, _ kind: UITextContentType, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.sans(13, .semibold)).foregroundStyle(T.muted)
            SecureField("", text: text).textContentType(UserDefaults.standard.bool(forKey: "lotmStill") ? nil : kind)   // the checks type here; the strong-password panel would cover the field.font(.sans(16)).foregroundStyle(T.ink)
                .padding(.horizontal, 12).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12).fill(T.paper)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.softBd))
                .accessibilityIdentifier(id)
        }
    }
}

private struct Field: View {
    let label: String
    @Binding var text: String
    var lines = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.sans(13, .semibold)).foregroundStyle(T.muted)
            TextField("", text: $text, axis: lines > 1 ? .vertical : .horizontal).lineLimit(lines...max(lines, 6))
                .font(.sans(16)).foregroundStyle(T.ink).padding(.horizontal, 12).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12).fill(T.paper)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.softBd))
        }
    }
}
/// .btn — the solid button.
private struct SolidButton: ButtonStyle {
    var ghost = false
    var h: CGFloat = 48
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.sans(16, .semibold)).foregroundStyle(ghost ? T.ink : T.paper)
            .frame(maxWidth: .infinity).frame(height: h)
            .background(RoundedRectangle(cornerRadius: 14).fill(ghost ? .clear : T.ink))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ghost ? T.softBd : .clear))
            .scaleEffect(c.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}

private struct ProfileSheet: View {
    @ObservedObject var m: SettingsModel
    let viewProfile: () -> Void
    @State private var name = ""
    @State private var bio = ""
    @State private var pickAvatar: PhotosPickerItem?
    @State private var pickBanner: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetBody {
            VStack(spacing: 12) {
                PhotosPicker(selection: $pickAvatar, matching: .images) {
                    VStack(spacing: 4) { Face(name: m.me.name, url: m.me.avatar, s: 84); Text(busy ? "Uploading…" : "Change photo").font(.sans(13)).foregroundStyle(T.muted) }
                }
                Field(label: "Name", text: $name)
                Field(label: "Bio", text: $bio, lines: 3)
                PhotosPicker(selection: $pickBanner, matching: .images) { Text("Change banner image").font(.sans(16, .semibold)).foregroundStyle(T.ink).frame(maxWidth: .infinity).frame(height: 48).overlay(RoundedRectangle(cornerRadius: 14).stroke(T.softBd)) }
                Button("Save") {
                    Task { busy = true; error = await m.saveProfile(name: name.trimmingCharacters(in: .whitespaces), bio: bio.trimmingCharacters(in: .whitespacesAndNewlines)); busy = false; if error == nil { Haptic.tap(); dismiss() } }
                }
                .buttonStyle(SolidButton()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                if let error { Text(error).font(.sans(14)).foregroundStyle(T.danger) }
                Button("View my profile", action: viewProfile).font(.sans(14)).foregroundStyle(T.muted)
            }
            .padding(.horizontal, 20)
        }
        .onAppear { name = m.me.name; bio = m.me.bio }
        .onChange(of: pickAvatar) { _, it in upload(it, "avatar_url") }
        .onChange(of: pickBanner) { _, it in upload(it, "background_url") }
    }
    private func upload(_ it: PhotosPickerItem?, _ field: String) {
        guard let it else { return }
        Task {
            busy = true
            if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) { error = await m.setPhoto(img, field: field) }
            busy = false; pickAvatar = nil; pickBanner = nil
            if error == nil { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }
}

private struct MembersSheet: View {
    @ObservedObject var m: SettingsModel
    let open: (String) -> Void
    var body: some View {
        SheetBody {
            if m.admin && !m.pending.isEmpty {
                SheetEyebrow(t: "Waiting for approval")
                Card14 {
                    ForEach(m.pending, id: \.0) { item in
                        HStack(spacing: 10) {
                            Face(item.1, s: 34)
                            Text(item.1.name).font(.sans(15)).foregroundStyle(T.ink).frame(maxWidth: .infinity, alignment: .leading)
                            Button("Decline") { Task { await m.decide(item.0, approve: false) } }.font(.sans(14, .semibold)).foregroundStyle(T.muted)
                            Button("Approve") { Task { await m.decide(item.0, approve: true) } }.font(.sans(14, .semibold)).foregroundStyle(T.paper).padding(.horizontal, 12).frame(height: 32).background(RoundedRectangle(cornerRadius: 10).fill(T.ink))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
            Card14 {
                ForEach(Array(m.members.enumerated()), id: \.element.0) { k, item in
                    if k > 0 { GroupLine() }
                    Button { Haptic.tap(); open(item.0) } label: {
                        HStack(spacing: 14) {
                            Face(item.1, s: 34)
                            Text(item.1.name).font(.sans(15)).foregroundStyle(T.ink).frame(maxWidth: .infinity, alignment: .leading)
                            if item.2 != "member" { Text(item.2.capitalized).font(.sans(13)).foregroundStyle(T.muted) }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.top, 10)
        }
    }
}

private struct NotificationsSheet: View {
    @ObservedObject var m: SettingsModel
    var body: some View {
        SheetBody {
            Card14 {
                Text("Notifications are on for the iPhone app. To turn them off or change how they appear, go to iPhone Settings › Notifications › LOTM.")
                    .font(.sans(14)).foregroundStyle(T.ink).lineSpacing(3).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
            Card14 {
                toggle("When I am mentioned", $m.prefs.tagged); GroupLine()
                toggle("Likes on my posts", $m.prefs.likes); GroupLine()
                toggle("Next study reminders", $m.prefs.study); GroupLine()
                toggle("Reading changes", $m.prefs.reading); GroupLine()
                toggle("Also by email", $m.prefs.email)
            }
            .padding(.top, 10)
            SheetEyebrow(t: "Devotion").padding(.top, 4)
            Card14 {
                reminder("Morning Prayer", $m.reminders.morning, $m.reminders.morningAt); GroupLine()
                reminder("Noonday Prayer", $m.reminders.noon, $m.reminders.noonAt); GroupLine()
                reminder("Evening Prayer", $m.reminders.evening, $m.reminders.eveningAt)
            }
            Note(t: "A notification arrives when each prayer is ready to be prayed, while a devotional is running. Tap it to open that office.")
        }
        .onChange(of: m.prefs) { _, _ in Task { await m.savePrefs() } }
        .onChange(of: m.reminders) { _, _ in Task { await m.saveReminders() } }
    }
    private func toggle(_ label: String, _ on: Binding<Bool>) -> some View {
        GroupRow(label: label, action: { on.wrappedValue.toggle() }) { Switch(on: on.wrappedValue) }
    }
    private func reminder(_ label: String, _ on: Binding<Bool>, _ at: Binding<String>) -> some View {
        VStack(spacing: 0) {
            toggle(label, on)
            if on.wrappedValue {
                HStack {
                    Text("Remind me at").font(.sans(15)).foregroundStyle(T.muted)
                    Spacer()
                    DatePicker("", selection: Binding(get: { time(at.wrappedValue) }, set: { at.wrappedValue = hhmm($0) }), displayedComponents: .hourAndMinute).labelsHidden()
                }
                .padding(.leading, 32).padding(.trailing, 16).frame(minHeight: 44)
            }
        }
    }
    private func time(_ s: String) -> Date { let p = s.split(separator: ":").compactMap { Int($0) }; return Calendar.current.date(bySettingHour: p.first ?? 7, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date() }
    private func hhmm(_ d: Date) -> String { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
}

private struct DraftsSheet: View {
    @ObservedObject var m: SettingsModel
    let open: (Draft) -> Void
    @State private var deleting: Draft?
    var body: some View {
        SheetBody {
            let sched = m.drafts.filter(\.scheduled), drafts = m.drafts.filter { !$0.scheduled }
            if !sched.isEmpty {
                SheetEyebrow(t: "Scheduled")
                Card14 { ForEach(Array(sched.enumerated()), id: \.element.id) { k, d in if k > 0 { GroupLine() }; row(d, d.when.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) { deleting = d } } }
            }
            SheetEyebrow(t: "Drafts").padding(.top, 8)
            Card14 {
                if drafts.isEmpty { Text("No drafts.").font(.sans(15)).foregroundStyle(T.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(Array(drafts.enumerated()), id: \.element.id) { k, d in if k > 0 { GroupLine() }; row(d, ago(d.when)) { open(d) } }
            }
        }
        .confirmationDialog("Delete this scheduled post?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let d = deleting { Task { await m.deleteScheduled(d) } } }
        }
        .alert("Something went wrong", isPresented: Binding(get: { m.binError != nil }, set: { if !$0 { m.binError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(m.binError ?? "") }
    }
    private func row(_ d: Draft, _ sub: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); run() } label: {
            HStack { Text(d.title).font(.serif(16)).foregroundStyle(T.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); Text(sub).font(.sans(13)).foregroundStyle(T.muted) }
                .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Posts and notes deleted in the last 30 days, each with Restore. Administrators also see members' deleted posts.
private struct BinSheet: View {
    @ObservedObject var m: SettingsModel
    let people: [String: Person]
    @State private var busy: String?
    var body: some View {
        SheetBody {
            Text(m.admin ? "Deleted posts and notes are kept for 30 days. As an administrator you also see members’ deleted posts." : "Deleted posts and notes are kept for 30 days, then removed for good.")
                .font(.sans(13)).foregroundStyle(T.muted).padding(.horizontal, 4).padding(.bottom, 8)
            Card14 {
                if m.bin.isEmpty { Text("Nothing deleted in the last 30 days.").font(.sans(15)).foregroundStyle(T.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(Array(m.bin.enumerated()), id: \.element.id) { k, b in
                    if k > 0 { GroupLine() }
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.text).font(.serif(15)).foregroundStyle(T.ink).lineLimit(3)
                            Text(line(b)).font(.sans(12)).foregroundStyle(T.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button(busy == b.id ? "…" : "Restore") { Haptic.tap(); busy = b.id; Task { _ = await m.restore(b); busy = nil } }
                            .buttonStyle(SolidButton(h: 32)).disabled(busy != nil).accessibilityIdentifier("restore-\(b.id)")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("binned")
                }
            }
        }
        .task { await m.loadBin() }
        .alert("Something went wrong", isPresented: Binding(get: { m.binError != nil }, set: { if !$0 { m.binError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(m.binError ?? "") }
    }
    private func line(_ b: Binned) -> String {
        var s = "\(b.kind) · deleted \(ago(b.deleted))"
        if !b.note, b.user != m.feed?.me { s += " · by \(people[b.user]?.name ?? "a member")" }
        if let by = b.by, by != b.user { s += " · removed by \(people[by]?.name ?? "an administrator")" }
        return s
    }
}

/// Administrators: who has reserved concert tickets, with name and email (the server's concert_guests(), administrators only).
private struct GuestsSheet: View {
    struct Guest: Identifiable { let id: Int, name: String, email: String, tickets: Int, reserved: Date, member: String? }
    let auth: () async -> SupaAuth?
    @State private var rows: [Guest]?
    @State private var title = "Concert tickets"
    @State private var when: Date?
    @State private var err: String?
    @State private var copied = false
    var body: some View {
        SheetBody {
            Text(title).font(.serif(20, .semibold)).foregroundStyle(T.ink).padding(.horizontal, 4)
            if let when { Text(when.formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute())).font(.sans(13)).foregroundStyle(T.muted).padding(.horizontal, 4) }
            if let err { Text(err).font(.sans(14)).foregroundStyle(T.danger).padding(.horizontal, 4).padding(.top, 8) }
            else if let rows {
                let total = rows.reduce(0) { $0 + $1.tickets }
                Text("\(total) \(total == 1 ? "ticket" : "tickets") reserved by \(rows.count) \(rows.count == 1 ? "person" : "people")").font(.sans(14, .semibold)).foregroundStyle(T.ink).padding(.horizontal, 4).padding(.vertical, 8)
                Card14 {
                    if rows.isEmpty { Text("No one has reserved tickets yet.").font(.sans(15)).foregroundStyle(T.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { k, g in
                        if k > 0 { GroupLine() }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.name.isEmpty ? "(no name)" : g.name).font(.sans(15, .semibold)).foregroundStyle(T.ink)
                                if g.email.isEmpty { Text("no email").font(.sans(13)).foregroundStyle(T.muted) }
                                else if let u = URL(string: "mailto:\(g.email)") { Link(g.email, destination: u).font(.sans(13)).foregroundStyle(T.muted).textSelection(.enabled) }
                                if let mem = g.member, mem != g.name { Text("Member: \(mem)").font(.sans(12)).foregroundStyle(T.muted) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(g.tickets)").font(.sans(17, .bold)).foregroundStyle(T.ink)
                                Text(g.reserved.formatted(.dateTime.month(.abbreviated).day())).font(.sans(11)).foregroundStyle(T.muted)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
                if !rows.isEmpty {
                    Button(copied ? "Copied" : "Copy all emails") {
                        UIPasteboard.general.string = Array(Set(rows.map(\.email).filter { !$0.isEmpty })).sorted().joined(separator: ", "); Haptic.tap(); copied = true
                    }.buttonStyle(SolidButton(ghost: true, h: 44)).padding(.top, 12)
                }
            } else { ListSkeleton(rows: 4, face: 32) }
        }
        .task { await load() }
    }
    @MainActor private func load() async {
        guard let a = await auth() else { err = "You’re signed out."; return }
        do {
            let d = try await Supa(a: a).req("POST", "/rest/v1/rpc/concert_guests", json: [String: Any]())
            let xs = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] ?? []
            if let e = xs.first(where: { $0["event_title"] is String }) { title = e["event_title"] as? String ?? title; when = (e["starts_at"] as? String).map { parseDate($0) } }
            rows = xs.enumerated().map { k, x in Guest(id: k, name: x["name"] as? String ?? "", email: x["email"] as? String ?? "", tickets: x["tickets"] as? Int ?? 0,
                                                       reserved: parseDate(x["reserved_at"]), member: x["member"] as? String) }
        } catch { err = "Couldn’t load the guest list: \(error.localizedDescription)" }
    }
}

private struct MutesSheet: View {
    @ObservedObject var m: SettingsModel
    let people: [String: Person]
    var body: some View {
        SheetBody {
            Card14 {
                if m.mutes.isEmpty { Text("You haven’t blocked anyone.").font(.sans(15)).foregroundStyle(T.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(Array(m.mutes.enumerated()), id: \.element) { k, id in
                    if k > 0 { GroupLine() }
                    Button { Haptic.tap(); Task { await m.unmute(id) } } label: {
                        HStack(spacing: 14) { Face(people[id], s: 30); Text(people[id]?.name ?? "Member").font(.sans(15)).foregroundStyle(T.ink).frame(maxWidth: .infinity, alignment: .leading); Text("Unmute").font(.sans(13)).foregroundStyle(T.muted) }
                            .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

/// Administrators: when each seasonal header shows at the top of the app, for everyone.
private struct SeasonsSheet: View {
    let auth: () async -> SupaAuth?
    @ObservedObject private var seasons = Seasons.shared
    @State private var error: String?
    var body: some View {
        SheetBody {
            VStack(alignment: .leading, spacing: 0) {
                Text("Seasonal header").font(.serif(22, .semibold)).foregroundStyle(T.ink)
                Text("A decoration at the top of the app for part of the year. Turn a season on and set its first and last day; everyone sees it between them.")
                    .font(.sans(14)).foregroundStyle(T.muted).lineSpacing(2).padding(.top, 4).padding(.bottom, 12).fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(.sans(13)).foregroundStyle(T.danger).padding(.bottom, 8) }
                ForEach(Seasons.all) { s in
                    let r = seasons.row(s.id), on = r.from != nil && r.to != nil
                    T.rule.frame(height: 1)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(s.name).font(.sans(16, .semibold)).foregroundStyle(T.ink)
                            if seasons.now == s.id { Text("SHOWING NOW").font(.sans(11, .bold)).tracking(0.7).foregroundStyle(T.like) }
                            Spacer(minLength: 0)
                            if s.ready {
                                Toggle("", isOn: Binding(get: { on }, set: { v in
                                    let a = Date(), b = Calendar.current.date(byAdding: .month, value: 3, to: a) ?? a
                                    keep(Seasons.Row(season: s.id, from: v ? Seasons.day(a) : nil, to: v ? Seasons.day(b) : nil))
                                })).labelsHidden().tint(T.green).accessibilityLabel("\(s.name) header on the calendar")
                            }
                        }
                        Text(s.what).font(.sans(13)).foregroundStyle(T.muted)
                        if s.ready, on, let a = Seasons.date(r.from), let b = Seasons.date(r.to) {
                            DatePicker("First day", selection: Binding(get: { a }, set: { d in keep(Seasons.Row(season: s.id, from: Seasons.day(d), to: Seasons.day(max(d, b)))) }), displayedComponents: .date).font(.sans(15)).foregroundStyle(T.ink)
                            DatePicker("Last day", selection: Binding(get: { b }, set: { d in keep(Seasons.Row(season: s.id, from: Seasons.day(min(a, d)), to: Seasons.day(d))) }), displayedComponents: .date).font(.sans(15)).foregroundStyle(T.ink)
                        }
                    }
                    .padding(.vertical, 12).opacity(s.ready ? 1 : 0.55)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
        }
        .tint(T.ink)
    }
    private func keep(_ r: Seasons.Row) {
        Task {
            guard let a = await auth() else { error = "Couldn’t reach the club."; return }
            do { try await seasons.save(r, db: Supa(a: a)); error = nil; Haptic.tap() } catch let e { error = e.localizedDescription }
        }
    }
}

private struct ReportsSheet: View {
    @ObservedObject var m: SettingsModel
    let people: [String: Person]
    let openPost: (String) -> Void
    @State private var removing: Report?
    var body: some View {
        SheetBody {
            VStack(spacing: 10) {
                if m.reports.isEmpty { Text("No open reports.").font(.sans(15)).foregroundStyle(T.muted).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(m.reports) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(people[r.reporter]?.name ?? "A member") · \(r.created.formatted(date: .numeric, time: .omitted))").font(.sans(13)).foregroundStyle(T.muted)
                        Text(r.reason.isEmpty ? "(no reason given)" : r.reason).font(.sans(15)).foregroundStyle(T.ink)
                        if let p = r.post { Button("View post") { openPost(p) }.font(.sans(15)).foregroundStyle(T.ticker) }
                        HStack(spacing: 8) {
                            Button("Dismiss") { Task { await m.resolve(r, removePost: false) } }.buttonStyle(SolidButton(ghost: true, h: 34))
                            if r.post != nil { Button("Delete post") { removing = r }.buttonStyle(SolidButton(h: 34)) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14).background(RoundedRectangle(cornerRadius: 16).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
                }
            }
            .padding(.horizontal, 16)
        }
        .confirmationDialog("Delete the reported post for everyone?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Delete post", role: .destructive) { if let r = removing { Task { await m.resolve(r, removePost: true) } } }
        }
        .alert("Something went wrong", isPresented: Binding(get: { m.binError != nil }, set: { if !$0 { m.binError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(m.binError ?? "") }
    }
}

// MARK: - Saved posts

private struct SavedHit: Identifiable { let id: String, userId: String, title: String, text: String, created: Date; var key = ""; var uid: String { key.isEmpty ? id : key } }

struct SavedScreen: View {
    @ObservedObject var feed: FeedModel
    @Environment(\.closeScreen) private var close
    @State private var items: [SavedHit] = []
    @State private var loaded = false
    var body: some View {
        VStack(spacing: 0) {
            PageBar(title: "Saved posts", back: "Settings") { close() }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.uid) { h in HitRow(person: feed.people[h.userId], title: h.title, text: h.text, created: h.created) { feed.open(h.id, false) } }
                    if loaded && items.isEmpty { Text("Nothing saved yet.").font(.serif(17)).foregroundStyle(T.muted).frame(maxWidth: .infinity).padding(40) }
                    if !loaded { ListSkeleton(rows: 5, face: 36) }
                }
            }
            .refreshable { await Task { await load() }.value }
        }
        .background(T.paper.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await load() }
    }
    @MainActor private func load() async {
        guard let a = await feed.auth() else { loaded = true; return }; let db = Supa(a: a)
        let ids = ((try? await db.rows("/rest/v1/saved_posts?user_id=eq.\(a.me)&select=aside_id")) ?? []).compactMap { $0["aside_id"] as? String }
        let saved = (try? await db.rows("/rest/v1/saved_comments?user_id=eq.\(a.me)&select=comments(id,aside_id,user_id,body,created_at)&order=created_at.desc")) ?? []
        let comments: [SavedHit] = saved.compactMap { $0["comments"] as? [String: Any] }.map { c in
            SavedHit(id: c["aside_id"] as? String ?? "", userId: c["user_id"] as? String ?? "", title: "Reply", text: c["body"] as? String ?? "", created: parseDate(c["created_at"]), key: "c" + (c["id"] as? String ?? ""))
        }
        if ids.isEmpty { items = comments; loaded = true; return }
        let rows = (try? await db.rows("/rest/v1/asides?id=in.(\(ids.joined(separator: ",")))&select=id,user_id,title,body,created_at&order=created_at.desc")) ?? []
        items = comments + rows.map { r in
            let title = r["title"] as? String ?? "", body = r["body"] as? String ?? ""
            return SavedHit(id: r["id"] as? String ?? "", userId: r["user_id"] as? String ?? "", title: body.lowercased().hasPrefix(title.lowercased().prefix(20)) ? "" : title, text: body, created: parseDate(r["created_at"]))
        }
        items.sort { $0.created > $1.created }
        loaded = true
    }
}

/// A post in a list (search results, saved posts): face, name and time, title, a few lines of the writing.
struct HitRow: View {
    let person: Person?, title: String, text: String, created: Date
    let tap: () -> Void
    var body: some View {
        Button { Haptic.tap(); tap() } label: {
            HStack(alignment: .top, spacing: 12) {
                Face(person, s: 36)
                VStack(alignment: .leading, spacing: 3) {
                    (Text(person?.name ?? "Member").font(.sans(14, .semibold)).foregroundColor(T.ink) + Text(" · \(stamp(created))").font(.sans(14)).foregroundColor(T.muted))
                    if !title.isEmpty { Text(title).font(.serif(18, .semibold)).foregroundStyle(T.ink).lineLimit(2).multilineTextAlignment(.leading) }
                    Text(text).font(.serif(17)).foregroundStyle(T.ink).lineLimit(4).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).overlay(alignment: .bottom) { T.rule.frame(height: 1) }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
