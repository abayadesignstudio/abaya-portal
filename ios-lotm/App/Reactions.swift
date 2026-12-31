import Foundation

/// A member's like or save on a post, sent the one way every screen shares.
///
/// - Each tap says what the member wants ("liked" / "not liked"), never "flip it": a screen showing an old copy still
///   sends what the member saw and meant, and a like already on the server is not an error.
/// - Taps on one post go one at a time, and the last tap wins: two quick taps can't arrive out of order.
/// - Every screen showing the post (feed, post screen, member page, search) is told at once (`.lotmReaction`).
extension Notification.Name {
    static let lotmReaction = Notification.Name("lotmReaction")
    /// A post was sent into a chat (userInfo "id"): its paper airplane counts one more on every screen showing it.
    static let lotmSent = Notification.Name("lotmSent")
}

struct Reaction { enum Kind: String { case like, save }; let kind: Kind, id: String, on: Bool }

@MainActor final class Reactions {
    static let shared = Reactions()
    private var want: [String: Bool] = [:]
    private var busy: Set<String> = []

    /// Whether a like or save on this post is still on its way (a refresh then leaves the post as the member set it).
    func pending(_ id: String) -> Bool { busy.contains("like" + id) || busy.contains("save" + id) }

    /// Sets the member's like or save on a post. Returns nil once the server holds the latest tap, or the error.
    func set(_ kind: Reaction.Kind, _ id: String, _ on: Bool, auth: @escaping () async -> SupaAuth?) async -> Error? {
        let key = kind.rawValue + id
        want[key] = on
        NotificationCenter.default.post(name: .lotmReaction, object: nil, userInfo: ["r": Reaction(kind: kind, id: id, on: on)])
        if busy.contains(key) { return nil }          // the loop already running sends it
        busy.insert(key); defer { busy.remove(key) }
        var sent: Bool? = nil
        while let w = want[key], w != sent {
            do {
                guard let a = await auth() else { throw NSError(domain: "LOTM", code: 2, userInfo: [NSLocalizedDescriptionKey: "You’re signed out."]) }
                try await Self.send(Supa(a: a), kind, id, w)
                sent = w
            } catch {
                want[key] = nil
                return error
            }
        }
        want[key] = nil
        return nil
    }

    private static func send(_ db: Supa, _ kind: Reaction.Kind, _ id: String, _ on: Bool) async throws {
        let table = kind == .like ? "aside_likes" : "saved_posts", conflict = kind == .like ? "aside_id,user_id" : "user_id,aside_id"
        if on {
            try await db.req("POST", "/rest/v1/\(table)?on_conflict=\(conflict)", json: ["aside_id": id, "user_id": db.a.me], prefer: "resolution=ignore-duplicates,return=minimal")
        } else {
            try await db.req("DELETE", "/rest/v1/\(table)?aside_id=eq.\(id)&user_id=eq.\(db.a.me)")
        }
    }
}
