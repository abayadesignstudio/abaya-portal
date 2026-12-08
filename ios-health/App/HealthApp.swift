import ObjectiveC
import Security
import SwiftUI
import UIKit
import WebKit
import WidgetKit
import HealthKit

/// The health app, full screen, in a native shell. Everything on screen is the web app at jabaya.me/health;
/// the shell keeps the sign-in between launches, opens outside links in Safari, and offers a retry when offline.
@main
struct HealthApp: App {
    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.bool(forKey: "widgetPreview") {
                WidgetPreviewScreen()      // simulator test only: shows the widget layouts
            } else {
                HealthView().ignoresSafeArea().background(Color(red: 11 / 255, green: 13 / 255, blue: 16 / 255))
            }
        }
    }
}

let healthURL = URL(string: "https://jabaya.me/health/")!
/// Pages that stay inside the app. Anything else opens in Safari.
private let insideHosts: Set<String> = ["jabaya.me", "www.jabaya.me"]

struct HealthView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> HealthController { HealthController() }
    func updateUIViewController(_ controller: HealthController, context: Context) {}
}

final class HealthController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private var web: WKWebView!
    private let dark = UIColor(red: 11 / 255, green: 13 / 255, blue: 16 / 255, alpha: 1)
    private var offline: UIView?
    private var leftAt: Date?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = dark

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // keeps the sign-in between launches
        config.allowsInlineMediaPlayback = true
        // A native app doesn't zoom: pin the page's scale before it draws (pinch, double-tap and focus zoom all go).
        let lock = """
        (function(){var m=document.querySelector('meta[name=viewport]');if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.documentElement).appendChild(m);}
        m.setAttribute('content','width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover');})();
        """
        config.userContentController.addUserScript(WKUserScript(source: lock, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        // Garmin refuses token requests from the sync server's cloud host, so the phone asks for the token itself.
        config.userContentController.addScriptMessageHandler(GarminBridge(), contentWorld: .page, name: "garmin")
        // The page hands over today's summary for the home-screen widget.
        config.userContentController.addScriptMessageHandler(WidgetBridge(), contentWorld: .page, name: "widget")
        // Blood-pressure readings from Apple Health (e.g. ones Garmin Connect writes there), read-only.
        config.userContentController.addScriptMessageHandler(HealthBridge(), contentWorld: .page, name: "health")
        web = WKWebView(frame: view.bounds, configuration: config)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = dark
        web.scrollView.backgroundColor = dark
        web.scrollView.contentInsetAdjustmentBehavior = .never   // the page handles the notch and home bar itself
        web.allowsBackForwardNavigationGestures = false
        web.allowsLinkPreview = false

        let refresh = UIRefreshControl()
        refresh.tintColor = .lightGray
        refresh.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh

        view.addSubview(web)
        web.hideKeyboardAccessoryBar()
        lockZoom()
        web.load(URLRequest(url: startURL()))

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(returned), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    /// The automated simulator test launches with `-healthURL https://jabaya.me/health/?demo=1` (made-up data).
    /// Only the app's own site is accepted.
    private func startURL() -> URL {
        if let s = UserDefaults.standard.string(forKey: "healthURL"), let u = URL(string: s),
           u.scheme == "https", insideHosts.contains(u.host?.lowercased() ?? "") { return u }
        return healthURL
    }

    @objc private func pulled(_ control: UIRefreshControl) {
        web.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { control.endRefreshing() }
    }

    @objc private func left() { leftAt = Date() }

    /// After a long stretch in the background iOS may have discarded the page; load it again so the screen is never blank.
    @objc private func returned() {
        if web.url == nil || offline != nil { retry(); return }
        if let t = leftAt, Date().timeIntervalSince(t) > 4 * 3600 { web.reload() }
    }

    // MARK: Links

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { decisionHandler(.allow); return }
        if scheme == "about" || scheme == "blob" || scheme == "data" { decisionHandler(.allow); return }
        let inside = (scheme == "https") && insideHosts.contains(url.host?.lowercased() ?? "")
        // Sub-frames and in-page requests are left alone; only a tap that would leave the app goes to Safari.
        if inside || action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if action.navigationType == .linkActivated || action.targetFrame == nil {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// target="_blank" links: open inside when they are ours, in Safari otherwise.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if insideHosts.contains(url.host?.lowercased() ?? "") { webView.load(URLRequest(url: url)) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    // MARK: Offline

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        showOffline()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        offline?.removeFromSuperview(); offline = nil
        webView.hideKeyboardAccessoryBar()   // WebKit can rebuild its content view on a new page
        lockZoom()
    }

    private func lockZoom() {
        let sv = web.scrollView
        sv.minimumZoomScale = 1; sv.maximumZoomScale = 1; sv.zoomScale = 1
        sv.pinchGestureRecognizer?.isEnabled = false
        sv.bouncesZoom = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    private func showOffline() {
        guard offline == nil else { return }
        let box = UIView(frame: view.bounds)
        box.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.backgroundColor = dark

        let label = UILabel()
        label.text = "Can't reach jabaya.me.\nCheck your connection."
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = UIColor(white: 0.72, alpha: 1)
        label.font = .systemFont(ofSize: 16)

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Try again"
        cfg.baseBackgroundColor = UIColor(red: 61 / 255, green: 220 / 255, blue: 151 / 255, alpha: 1)
        cfg.baseForegroundColor = dark
        cfg.cornerStyle = .large
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 22, bottom: 12, trailing: 22)
        let button = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in self?.retry() })

        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -24),
        ])
        view.addSubview(box)
        offline = box
    }

    private func retry() {
        web.load(URLRequest(url: web.url ?? startURL()))
    }
}

// iOS puts its own "‹ › Done" bar above the keyboard for web text fields; a native app doesn't have one.
// Swap WebKit's content view for a subclass that returns no accessory view (same as the Abaya and Life of the Mind apps).
private final class NoAccessory: NSObject { @objc var inputAccessoryView: AnyObject? { nil } }
extension WKWebView {
    func hideKeyboardAccessoryBar() {
        guard let content = scrollView.subviews.first(where: { String(describing: type(of: $0)).hasPrefix("WKContent") }),
              let base = object_getClass(content) else { return }
        if String(describing: base).hasSuffix("_HealthNoAccessory") { return }
        let name = "\(base)_HealthNoAccessory"
        var cls: AnyClass? = NSClassFromString(name)
        if cls == nil, let c = objc_allocateClassPair(base, name, 0) {
            if let m = class_getInstanceMethod(NoAccessory.self, #selector(getter: NoAccessory.inputAccessoryView)) {
                class_addMethod(c, #selector(getter: NoAccessory.inputAccessoryView), method_getImplementation(m), method_getTypeEncoding(m))
            }
            objc_registerClassPair(c); cls = c
        }
        if let cls { object_setClass(content, cls) }
        content.inputAssistantItem.leadingBarButtonGroups = []
        content.inputAssistantItem.trailingBarButtonGroups = []
    }
}

// MARK: Garmin token bridge
// The page asks the phone for a Garmin access token; the phone sends the request from its own connection, which Garmin
// accepts. The Personal API key is typed once in Settings and kept in this phone's keychain. It is never sent back to the page.
// Only the app's own pages (https://jabaya.me, main frame) may use the bridge.
final class GarminBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let tokenURL = URL(string: "https://personal.connectapi.garmin.com/personalapitoken-service/personal-api/personal-api-key/token")!

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https", insideHosts.contains(origin.host.lowercased()) else {
            replyHandler(nil, "not allowed"); return
        }
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else {
            replyHandler(nil, "bad request"); return
        }
        switch action {
        case "status":
            replyHandler(["hasKey": GarminKey.read() != nil], nil)
        case "setKey":
            let key = (body["key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, key.count < 4096 else { replyHandler(nil, "empty key"); return }
            replyHandler(["ok": GarminKey.save(key)], nil)
        case "clearKey":
            GarminKey.delete(); replyHandler(["ok": true], nil)
        case "token":
            guard let key = GarminKey.read() else { replyHandler(nil, "no key on this iPhone"); return }
            var req = URLRequest(url: tokenURL, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("ApiKey \(key)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req) { data, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                DispatchQueue.main.async {
                    if let error { replyHandler(nil, error.localizedDescription) }
                    else { replyHandler(["status": status, "body": String(text.prefix(20000))], nil) }
                }
            }.resume()
        default:
            replyHandler(nil, "unknown action")
        }
    }
}

enum GarminKey {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "me.jabaya.health.garmin",
                                              kSecAttrAccount as String: "personal-api-key"]
    static func read() -> String? {
        var q = base; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ key: String) -> Bool {
        delete()
        var q = base
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func delete() { SecItemDelete(base as CFDictionary) }
}

// MARK: Widget bridge
/// Keeps the page's summary (JSON) for the home-screen widget and asks iOS to redraw it. App pages only.
final class WidgetBridge: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https", insideHosts.contains(origin.host.lowercased()),
              let text = message.body as? String, text.utf8.count < 16_000, let data = text.data(using: .utf8) else {
            replyHandler(["saved": false, "error": "not allowed"], nil); return
        }
        let result = WidgetStore.save(data)
        WidgetCenter.shared.reloadAllTimelines()
        replyHandler(["saved": result == nil, "error": result ?? ""], nil)
    }
}

// MARK: Apple Health bridge (read-only)
/// The page asks for blood-pressure readings stored in Apple Health. Only the app's own pages may ask.
/// Nothing is written to Apple Health.
final class HealthBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let store = HKHealthStore()
    private let sys = HKQuantityType(.bloodPressureSystolic)
    private let dia = HKQuantityType(.bloodPressureDiastolic)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https", insideHosts.contains(origin.host.lowercased()),
              let body = message.body as? [String: Any], let action = body["action"] as? String else { replyHandler(nil, "not allowed"); return }
        guard HKHealthStore.isHealthDataAvailable() else { replyHandler(nil, "Apple Health is not available on this device"); return }
        switch action {
        case "connect":
            store.requestAuthorization(toShare: [], read: [sys, dia]) { ok, error in
                DispatchQueue.main.async { if let error { replyHandler(nil, error.localizedDescription) } else { replyHandler(["ok": ok], nil) } }
            }
        case "bp":
            let days = min(365, max(1, (body["days"] as? Int) ?? 30))
            let since = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
            let type = HKCorrelationType(.bloodPressure)
            let pred = HKQuery.predicateForSamples(withStart: since, end: nil)
            let q = HKSampleQuery(sampleType: type, predicate: pred, limit: 1000,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { [sys, dia] _, samples, error in
                let mmHg = HKUnit.millimeterOfMercury()
                let iso = ISO8601DateFormatter()
                let out: [[String: Any]] = (samples as? [HKCorrelation] ?? []).compactMap { c in
                    guard let s = (c.objects(for: sys).first as? HKQuantitySample)?.quantity.doubleValue(for: mmHg),
                          let d = (c.objects(for: dia).first as? HKQuantitySample)?.quantity.doubleValue(for: mmHg) else { return nil }
                    return ["uuid": c.uuid.uuidString, "start": iso.string(from: c.startDate), "sys": Int(s.rounded()), "dia": Int(d.rounded()),
                            "source": c.sourceRevision.source.name]
                }
                DispatchQueue.main.async {
                    if let error, out.isEmpty { replyHandler(nil, error.localizedDescription) } else { replyHandler(["readings": out], nil) }
                }
            }
            store.execute(q)
        default:
            replyHandler(nil, "unknown action")
        }
    }
}
