import SwiftUI
import UIKit
import WebKit

/// The health app, full screen, in a native shell. Everything on screen is the web app at jabaya.me/health;
/// the shell keeps the sign-in between launches, opens outside links in Safari, and offers a retry when offline.
@main
struct HealthApp: App {
    var body: some Scene {
        WindowGroup {
            HealthView().ignoresSafeArea().background(Color(red: 11 / 255, green: 13 / 255, blue: 16 / 255))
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
        web.load(URLRequest(url: healthURL))

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(returned), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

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
        web.load(URLRequest(url: web.url ?? healthURL))
    }
}
