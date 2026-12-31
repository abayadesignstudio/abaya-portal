import SwiftUI
import Security
import WebKit

/// The member's sign-in, kept by the app itself (in the Keychain), not borrowed from the web page.
///
/// The app is the only thing that ever renews the session. The web page still runs inside the app for a few screens;
/// when it wants to renew, it asks the app (`AuthHandler`), which answers with the session it already holds. Two
/// renewers holding one renewal token is what used to sign members out at random.
@MainActor final class Session: ObservableObject {
    static let shared = Session()
    static let url = "https://keyelnsyogvcxolrmbey.supabase.co"
    static let key = "sb_publishable_76pO8qwW49SUA7kLUqzyqw_N88y0LmV"

    enum State: Equatable { case starting, signedOut, signedIn }
    @Published private(set) var state: State = .starting
    /// The member's approval: nil until known; false shows "waiting for approval".
    @Published private(set) var approved: Bool?

    private struct Tokens { var raw: [String: Any]
        var access: String { raw["access_token"] as? String ?? "" }
        var refresh: String { raw["refresh_token"] as? String ?? "" }
        var user: String { (raw["user"] as? [String: Any])?["id"] as? String ?? Session.subject(access) ?? "" }
        var expires: Double { (raw["expires_at"] as? Double) ?? (raw["expires_at"] as? Int).map(Double.init) ?? Session.expiry(access) ?? 0 }
    }
    private var tok: Tokens?
    private var renewing: Task<Bool, Never>?
    weak var web: WKWebView?

    var me: String? { tok?.user }

    private init() {
        if let raw = Vault.load() { tok = Tokens(raw: raw); state = .signedIn }
    }

    /// At launch: the app's own session, or (the first time after updating) the one the web page already has.
    func start(_ web: WKWebView) async {
        self.web = web
        if tok != nil { state = .signedIn; pushToWeb(); await loadApproval(); return }
        for _ in 0..<16 {
            if let o = await webSession(), let a = o["access"] as? String, let r = o["refresh"] as? String, !a.isEmpty, !r.isEmpty {
                adopt(["access_token": a, "refresh_token": r, "expires_at": (o["expires_at"] as? Double) ?? Self.expiry(a) ?? 0, "user": ["id": o["me"] as? String ?? Self.subject(a) ?? ""]])
                if await renew(force: false) { await loadApproval() }
                return
            }
            if tok != nil { return }                      // the page asked to renew meanwhile, and that adopted it
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        if tok == nil { state = .signedOut }
    }

    /// A valid session for a request, renewed first when it has less than a minute left.
    func auth() async -> SupaAuth? {
        guard tok != nil else { return nil }
        if Date().timeIntervalSince1970 > (tok?.expires ?? 0) - 60 { _ = await renew(force: true) }
        guard let t = tok, !t.access.isEmpty else { return nil }
        return SupaAuth(token: t.access, me: t.user, url: Self.url, key: Self.key)
    }

    // MARK: signing in and out

    func signIn(email: String, password: String) async throws {
        let d = try await Self.call("/auth/v1/token?grant_type=password", ["email": email.trimmingCharacters(in: .whitespaces), "password": password])
        adopt(d); pushToWeb(); await loadApproval()
    }
    func signUp(email: String, password: String, name: String) async throws {
        _ = try await Self.call("/auth/v1/signup", ["email": email.trimmingCharacters(in: .whitespaces), "password": password, "data": ["display_name": name]])
    }
    func resetPassword(email: String) async throws {
        _ = try await Self.call("/auth/v1/recover?redirect_to=https%3A%2F%2Flotmstudy.org%2F", ["email": email.trimmingCharacters(in: .whitespaces)])
    }
    /// Settings › Change password (Joshua, Dec 31): the current password is checked first, so an unlocked phone alone
    /// can't change it. The check opens a session of its own, which is closed again straight away.
    func changePassword(current: String, new: String) async throws {
        func fail(_ m: String, _ c: Int = 400) -> NSError { NSError(domain: "LOTM", code: c, userInfo: [NSLocalizedDescriptionKey: m]) }
        guard let a = await auth() else { throw fail("Sign in again first.", 401) }
        var g = URLRequest(url: URL(string: Self.url + "/auth/v1/user")!); g.timeoutInterval = 25
        g.setValue(Self.key, forHTTPHeaderField: "apikey"); g.setValue("Bearer \(a.token)", forHTTPHeaderField: "Authorization")
        let (gd, _) = try await URLSession.shared.data(for: g)
        guard let email = ((try? JSONSerialization.jsonObject(with: gd)) as? [String: Any])?["email"] as? String, !email.isEmpty else { throw fail("Couldn’t read your account. Try again.") }
        let check: [String: Any]
        do { check = try await Self.call("/auth/v1/token?grant_type=password", ["email": email, "password": current]) }
        catch { throw fail(error.localizedDescription.contains("don’t match") ? "That isn’t your current password." : error.localizedDescription) }
        if let t = check["access_token"] as? String {
            var o = URLRequest(url: URL(string: Self.url + "/auth/v1/logout?scope=local")!); o.httpMethod = "POST"
            o.setValue(Self.key, forHTTPHeaderField: "apikey"); o.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: o)
        }
        var p = URLRequest(url: URL(string: Self.url + "/auth/v1/user")!); p.httpMethod = "PUT"; p.timeoutInterval = 25
        p.setValue(Self.key, forHTTPHeaderField: "apikey"); p.setValue("Bearer \(a.token)", forHTTPHeaderField: "Authorization")
        p.setValue("application/json", forHTTPHeaderField: "Content-Type")
        p.httpBody = try JSONSerialization.data(withJSONObject: ["password": new])
        let (pd, resp) = try await URLSession.shared.data(for: p)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code >= 400 {
            let o = ((try? JSONSerialization.jsonObject(with: pd)) as? [String: Any]) ?? [:]
            throw fail((o["msg"] as? String) ?? (o["error_description"] as? String) ?? (o["message"] as? String) ?? "Couldn’t change the password (\(code)).", code)
        }
    }
    func signOut() async {
        if let t = tok {
            var r = URLRequest(url: URL(string: Self.url + "/auth/v1/logout?scope=local")!); r.httpMethod = "POST"
            r.setValue(Self.key, forHTTPHeaderField: "apikey"); r.setValue("Bearer \(t.access)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: r)
        }
        clear()
        web?.evaluateJavaScript("window.lotmSignOut && window.lotmSignOut()", completionHandler: nil)
    }
    /// The account is gone or the renewal token was refused: forget it here.
    func clear() {
        tok = nil; approved = nil; Vault.clear(); state = .signedOut
        UserDefaults.standard.removeObject(forKey: "lotm.me")
    }

    // MARK: renewal (one at a time)

    @discardableResult func renew(force: Bool) async -> Bool {
        if let r = renewing { return await r.value }
        guard let t = tok else { return false }
        if !force && Date().timeIntervalSince1970 < t.expires - 300 { return true }
        let task = Task<Bool, Never> { @MainActor in
            defer { self.renewing = nil }
            do {
                let d = try await Self.call("/auth/v1/token?grant_type=refresh_token", ["refresh_token": t.refresh])
                self.adopt(d); self.pushToWeb(); return true
            } catch let e as AuthRefused {
                _ = e; if self.tok?.refresh == t.refresh { self.clear(); self.web?.evaluateJavaScript("window.lotmSignOut && window.lotmSignOut()", completionHandler: nil) }
                return false
            } catch { return false }   // offline: keep the session, try again next time
        }
        renewing = task
        return await task.value
    }

    /// What the web page gets when it asks to renew: the session the app holds (renewed if near its end). The first
    /// time, before the app has one, the page's own renewal token is used, and the result becomes the app's.
    func answerWeb(refreshToken: String) async -> [String: Any] {
        if tok == nil, !refreshToken.isEmpty {
            do { let d = try await Self.call("/auth/v1/token?grant_type=refresh_token", ["refresh_token": refreshToken]); adopt(d); Task { await loadApproval() } }
            catch is AuthRefused { state = .signedOut; return ["signedOut": true] }
            catch { return ["offline": true] }
        }
        guard tok != nil else { return ["signedOut": true] }
        if Date().timeIntervalSince1970 > (tok?.expires ?? 0) - 120 { _ = await renew(force: true) }
        guard let t = tok else { return ["signedOut": true] }
        let now = Date().timeIntervalSince1970
        if now > t.expires - 10 { return ["offline": true] }
        // the shape the server gives on renewal, which the page's library checks for
        var o = t.raw
        o["expires_in"] = Int(t.expires - now); o["expires_at"] = Int(t.expires); o["token_type"] = "bearer"
        if o["user"] == nil { o["user"] = ["id": t.user] }
        return ["ok": o]
    }

    private func adopt(_ d: [String: Any]) {
        var raw = d
        if raw["expires_at"] == nil, let s = raw["expires_in"] as? Double { raw["expires_at"] = Date().timeIntervalSince1970 + s }
        if raw["expires_at"] == nil, let s = raw["expires_in"] as? Int { raw["expires_at"] = Date().timeIntervalSince1970 + Double(s) }
        let t = Tokens(raw: raw)
        guard !t.access.isEmpty, !t.refresh.isEmpty else { return }
        tok = t; Vault.save(raw); state = .signedIn
        UserDefaults.standard.set(t.user, forKey: "lotm.me")
    }
    /// The web page is given the same session, so its few remaining screens are signed in as the same member.
    func pushToWeb() {
        guard let t = tok, let web else { return }
        web.callAsyncJavaScript("if (window.lotmNativeSession) await window.lotmNativeSession(a, r); else window.__lotmSession = [a, r]",
                                arguments: ["a": t.access, "r": t.refresh], in: nil, in: .page) { _ in }
    }
    private func webSession() async -> [String: Any]? {
        guard let web else { return nil }
        return await withCheckedContinuation { k in
            web.callAsyncJavaScript("return window.lotmNativeAuth ? await window.lotmNativeAuth() : ''", arguments: [:], in: nil, in: .page) { r in
                guard case .success(let v) = r, let s = v as? String, let d = s.data(using: .utf8) else { return k.resume(returning: nil) }
                k.resume(returning: (try? JSONSerialization.jsonObject(with: d)) as? [String: Any])
            }
        }
    }
    func loadApproval() async {
        guard let a = await auth() else { return }
        if let r = try? await Supa(a: a).rows("/rest/v1/profiles?id=eq.\(a.me)&select=status"), let s = r.first?["status"] as? String { approved = s == "approved" }
    }

    // MARK: the auth server

    struct AuthRefused: Error {}
    private static func call(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: url + path)!); r.httpMethod = "POST"; r.timeoutInterval = 25
        r.setValue(key, forHTTPHeaderField: "apikey"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any]) ?? [:]
        if code >= 400 {
            if path.contains("refresh_token") && code < 500 { throw AuthRefused() }
            let m = (o["msg"] as? String) ?? (o["error_description"] as? String) ?? (o["message"] as? String) ?? "Something went wrong (\(code))"
            throw NSError(domain: "LOTM", code: code, userInfo: [NSLocalizedDescriptionKey: m == "Invalid login credentials" ? "That email and password don’t match." : m])
        }
        return o
    }
    nonisolated private static func claims(_ jwt: String) -> [String: Any]? {
        let p = jwt.split(separator: "."); guard p.count > 1 else { return nil }
        var s = String(p[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    nonisolated static func subject(_ jwt: String) -> String? { claims(jwt)?["sub"] as? String }
    nonisolated static func expiry(_ jwt: String) -> Double? { (claims(jwt)?["exp"] as? Double) ?? (claims(jwt)?["exp"] as? Int).map(Double.init) }
}

/// The session in the Keychain (this phone only).
private enum Vault {
    static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.lotmstudy.session", kSecAttrAccount as String: "member"]
    static func save(_ raw: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: raw) else { return }
        SecItemDelete(base as CFDictionary)
        var add = base; add[kSecValueData as String] = d; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let s = SecItemAdd(add as CFDictionary, nil)
        #if targetEnvironment(simulator)
        if s != errSecSuccess { UserDefaults.standard.set(d, forKey: "lotm.simSession") }   // unsigned test builds have no keychain
        #else
        _ = s
        #endif
    }
    static func load() -> [String: Any]? {
        var q = base; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        var d = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
        #if targetEnvironment(simulator)
        if d == nil { d = UserDefaults.standard.data(forKey: "lotm.simSession") }
        #endif
        return d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    static func clear() {
        SecItemDelete(base as CFDictionary)
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: "lotm.simSession")
        #endif
    }
}

/// The web page's requests to renew its session come here, and are answered with the app's.
final class AuthHandler: NSObject, WKScriptMessageHandlerWithReply {
    @MainActor func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) async -> (Any?, String?) {
        let o = (m.body as? String).flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        switch o["op"] as? String {
        case "refresh":
            let r = await Session.shared.answerWeb(refreshToken: o["token"] as? String ?? "")
            return ((try? JSONSerialization.data(withJSONObject: r)).flatMap { String(data: $0, encoding: .utf8) }, nil)
        case "signout":
            if Session.shared.state == .signedIn { await Session.shared.signOut() }
            return ("ok", nil)
        default: return (nil, "unknown")
        }
    }
}

// MARK: - The sign-in screen

struct SignInScreen: View {
    @ObservedObject var s = Session.shared
    @State private var mode = "in"            // in, up, reset
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var busy = false
    @State private var note: String?
    @State private var shakes = 0
    @FocusState private var f: Int?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Spacer(); Wordmark(size: 40, of: 14, ofTop: 11, gap: 8); Spacer() }.padding(.top, 40).padding(.bottom, 12)
                Text(mode == "up" ? "Ask to join a reading circle for books worth the time." : "A reading circle for books worth the time. Sign in with your lotmstudy.org account.")
                    .font(.serif(19)).foregroundStyle(T.ink).fixedSize(horizontal: false, vertical: true)
                if mode == "up" { field("Name", $name, id: 0).textContentType(.name).accessibilityIdentifier("login-name") }
                field("Email", $email, id: 1).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("login-email")
                if mode != "reset" {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Password").font(.sans(13, .semibold)).foregroundStyle(T.muted)
                        SecureField("", text: $password).textContentType(mode == "up" ? .newPassword : .password).focused($f, equals: 2)
                            .submitLabel(.go).onSubmit(go).font(.sans(17)).foregroundStyle(T.ink)
                            .padding(.horizontal, 14).frame(height: 50).background(RoundedRectangle(cornerRadius: 12).fill(T.card))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border, lineWidth: 1))
                            .accessibilityIdentifier("login-password")
                    }
                }
                Button(action: go) {
                    Group { if busy { ProgressView().tint(T.paper) } else { Text(mode == "in" ? "Sign in" : mode == "up" ? "Request membership" : "Send reset link").font(.sans(17, .semibold)) } }
                        .frame(maxWidth: .infinity).frame(height: 50).foregroundStyle(T.paper).background(Capsule().fill(T.ink))
                }
                .buttonStyle(Press(scale: 0.97)).disabled(busy || !ready).opacity(ready ? 1 : 0.5).accessibilityIdentifier("login-submit")
                .shake(shakes)
                if let note { Text(note).font(.sans(15)).foregroundStyle(T.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("login-note") }
                if mode == "up" {
                    Text("By requesting membership you agree to the [Terms of Use](https://lotmstudy.org/terms), which allow no objectionable content or abusive behaviour, and the [Privacy Policy](https://lotmstudy.org/privacy).")
                        .font(.sans(13)).foregroundStyle(T.muted).tint(T.ink)
                }
                HStack {
                    Button(mode == "in" ? "Request membership" : "Sign in") { withAnimation(Motion.fast) { mode = mode == "in" ? "up" : "in"; note = nil } }
                    Spacer()
                    if mode == "in" { Button("Forgot password?") { withAnimation(Motion.fast) { mode = "reset"; note = nil } } }
                }
                .font(.sans(15, .semibold)).foregroundStyle(T.ink).padding(.top, 4)
            }
            .padding(.horizontal, 22).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(T.paper.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
    private var ready: Bool { email.contains("@") && (mode == "reset" || password.count >= 6) && (mode != "up" || !name.trimmingCharacters(in: .whitespaces).isEmpty) }
    private func field(_ label: String, _ v: Binding<String>, id: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.sans(13, .semibold)).foregroundStyle(T.muted)
            TextField("", text: v).focused($f, equals: id).submitLabel(.next).onSubmit { f = id + 1 }
                .font(.sans(17)).foregroundStyle(T.ink).padding(.horizontal, 14).frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 12).fill(T.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border, lineWidth: 1))
        }
    }
    private func go() {
        guard ready, !busy else { return }
        busy = true; note = nil; f = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                switch mode {
                case "in": try await s.signIn(email: email, password: password); UINotificationFeedbackGenerator().notificationOccurred(.success)
                case "up": try await s.signUp(email: email, password: password, name: name); note = "Check your email to confirm. An administrator will then approve your membership."
                default: try await s.resetPassword(email: email); note = "A reset link is on its way."
                }
            } catch {
                note = error.localizedDescription; withAnimation(.easeOut(duration: 0.4)) { shakes += 1 }; UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
}

/// Shown to a member whose account an administrator hasn't approved yet.
struct WaitingScreen: View {
    var body: some View {
        VStack(spacing: 18) {
            Wordmark(size: 40, of: 14, ofTop: 11, gap: 8)
            Text("Your membership is waiting for an administrator’s approval.").font(.serif(19)).foregroundStyle(T.ink).multilineTextAlignment(.center)
            Button("Check again") { Task { await Session.shared.loadApproval() } }.font(.sans(16, .semibold)).foregroundStyle(T.ink)
            Button("Sign out") { Task { await Session.shared.signOut() } }.font(.sans(15)).foregroundStyle(T.muted)
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(T.paper.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}
