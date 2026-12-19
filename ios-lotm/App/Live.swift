import Foundation
import UIKit

// Live updates: one Realtime connection (the database's Phoenix socket) that tells the feeds when a post, a like or a reply
// changes. The database applies its row policies to what each member is sent, so the test member's rows stay hidden.
// Each change arrives as a `.lotmLive` notification (userInfo["change"]: LiveChange). After the connection comes back
// (a lost network, the app back from the background) `.lotmLiveResync` asks the feeds to load again, for what was missed.

struct LiveChange {
    /// asides, aside_likes or comments; INSERT, UPDATE or DELETE.
    let table: String, type: String
    /// The new row. A removed row arrives with its id only (`old`), so a removed like or reply doesn't say which post.
    let record: [String: Any], old: [String: Any]
}
extension Notification.Name {
    static let lotmLive = Notification.Name("lotmLive")
    static let lotmLiveResync = Notification.Name("lotmLiveResync")
}

@MainActor final class Live {
    static let shared = Live()
    private var task: URLSessionWebSocketTask?
    private var beat: Task<Void, Never>?
    private var ref = 0
    private var joinRef = ""
    private var wanted = false
    private var joinedOnce = false
    private var retry = 0
    /// Each connection's number: what an older connection reports is ignored.
    private var gen = 0
    private let topic = "realtime:lotm-feed"
    private var watching: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        watching = [
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in Task { @MainActor in Live.shared.drop() } },
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in Task { @MainActor in if Live.shared.wanted { Live.shared.connect() } } },
        ]
    }

    /// Signed in, with the feed loaded: connect (once).
    func start() { wanted = true; if task == nil { connect() } }
    /// Signed out.
    func stop() { wanted = false; joinedOnce = false; retry = 0; drop() }

    private func drop() {
        gen += 1; beat?.cancel(); beat = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
    }

    private func connect() {
        drop()
        let g = gen
        Task { @MainActor in
            guard let a = await Session.shared.auth(), g == self.gen, self.wanted else { return }
            let host = a.url.replacingOccurrences(of: "https://", with: "wss://")
            guard let url = URL(string: "\(host)/realtime/v1/websocket?apikey=\(a.key)&vsn=1.0.0") else { return }
            let t = URLSession.shared.webSocketTask(with: url)
            self.task = t; t.resume()
            self.listen(t, g)
            let tables: [[String: Any]] = ["asides", "aside_likes", "comments"].map { ["event": "*", "schema": "public", "table": $0] }
            let config: [String: Any] = ["broadcast": ["self": false], "presence": ["key": ""], "postgres_changes": tables, "private": false]
            self.joinRef = self.next()
            self.send(["topic": self.topic, "event": "phx_join", "ref": self.joinRef, "join_ref": self.joinRef,
                       "payload": ["config": config, "access_token": a.token] as [String: Any]])
            self.beat = Task { @MainActor in
                var n = 0
                while !Task.isCancelled && g == self.gen {
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    guard !Task.isCancelled && g == self.gen else { return }
                    self.send(["topic": "phoenix", "event": "heartbeat", "payload": [String: Any](), "ref": self.next()])
                    n += 1
                    // The session is renewed about hourly: every few minutes, hand the connection the current token.
                    if n % 8 == 0, let a = await Session.shared.auth(), g == self.gen {
                        self.send(["topic": self.topic, "event": "access_token", "payload": ["access_token": a.token], "ref": self.next(), "join_ref": self.joinRef])
                    }
                }
            }
        }
    }

    private func next() -> String { ref += 1; return String(ref) }

    private func send(_ m: [String: Any]) {
        guard let t = task, let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { _ in }
    }

    private func listen(_ t: URLSessionWebSocketTask, _ g: Int) {
        Task { @MainActor in
            while g == self.gen {
                guard let msg = try? await t.receive() else { self.lost(g); return }
                guard g == self.gen else { return }
                if case .string(let s) = msg, let d = s.data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    self.handle(m, g)
                }
            }
        }
    }

    private func handle(_ m: [String: Any], _ g: Int) {
        let event = m["event"] as? String ?? "", payload = m["payload"] as? [String: Any] ?? [:]
        switch event {
        case "phx_reply" where m["ref"] as? String == joinRef:
            if payload["status"] as? String == "ok" {
                retry = 0
                if joinedOnce { NotificationCenter.default.post(name: .lotmLiveResync, object: nil) }
                joinedOnce = true
            } else { lost(g) }
        case "postgres_changes":
            guard let d = payload["data"] as? [String: Any] else { return }
            let c = LiveChange(table: d["table"] as? String ?? "", type: d["type"] as? String ?? "",
                               record: d["record"] as? [String: Any] ?? [:], old: d["old_record"] as? [String: Any] ?? [:])
            NotificationCenter.default.post(name: .lotmLive, object: nil, userInfo: ["change": c])
        case "system":
            if payload["status"] as? String == "error" { lost(g) }
        case "phx_error", "phx_close":
            if m["topic"] as? String == topic { lost(g) }
        default: break
        }
    }

    /// The connection failed or closed: try again, waiting longer each time (2, 4, 8 … 60 seconds).
    private func lost(_ g: Int) {
        guard g == gen else { return }
        drop()
        guard wanted else { return }
        let wait = min(60, pow(2, Double(min(retry, 6)) + 1)); retry += 1
        let now = gen
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard now == self.gen, self.wanted, UIApplication.shared.applicationState != .background else { return }
            self.connect()
        }
    }
}
