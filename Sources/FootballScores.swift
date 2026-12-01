import Foundation
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private final class ScoreCardWebView: WKWebView {
    var windowChanged: (() -> Void)?
    #if os(macOS)
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); windowChanged?() }
    #else
    override func didMoveToWindow() { super.didMoveToWindow(); windowChanged?() }
    #endif
}

/// Bridges only the bundled score card to the public SportScore team and standings feeds.
@MainActor
final class FootballScores: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    static let preference = "football.followedTeam"
    static let namePreference = "football.followedTeamName"
    static let enabledPreference = "football.showOnHome"

    static func displayName(slug: String, savedName: String) -> String {
        if !savedName.isEmpty { return savedName }
        return slug.split(separator: "-").map {
            ["fc", "afc", "sc", "cf", "psg"].contains($0) ? $0.uppercased() : $0.capitalized
        }.joined(separator: " ")
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: preference)
        defaults.removeObject(forKey: namePreference)
    }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledPreference) == nil || defaults.bool(forKey: enabledPreference)
    }

    private static let credit = URL(string: "https://sportscore.com/")!
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.urlCache = URLCache(memoryCapacity: 512 * 1024, diskCapacity: 0)
        return URLSession(configuration: config)
    }()
    private let defaults: UserDefaults
    private let isPicker: Bool
    private let selected: () -> Void
    private let navigate: (URL) -> Void
    private weak var web: WKWebView?
    private var request: Task<Void, Never>?

    private init(defaults: UserDefaults, isPicker: Bool, selected: @escaping () -> Void, navigate: @escaping (URL) -> Void) {
        self.defaults = defaults
        self.isPicker = isPicker
        self.selected = selected
        self.navigate = navigate
    }

    static func makeView(defaults: UserDefaults = .standard, isPicker: Bool = false, selected: @escaping () -> Void = {},
                         navigate: @escaping (URL) -> Void) -> WKWebView {
        let bridge = FootballScores(defaults: defaults, isPicker: isPicker, selected: selected, navigate: navigate)
        let config = WKWebViewConfiguration()
        WebPrivacy.configure(config)
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "scores")
        let web = ScoreCardWebView(frame: .zero, configuration: config)
        bridge.web = web
        web.navigationDelegate = bridge
        web.windowChanged = { [weak bridge] in
            guard let bridge else { return }
            if bridge.web?.window == nil { bridge.request?.cancel() }
            bridge.setVisible(bridge.visible)
        }
        #if os(macOS)
        web.underPageBackgroundColor = Theme.input
        let signals = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                       NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]
        #else
        web.isOpaque = false
        web.scrollView.isScrollEnabled = false
        let signals = [UIScene.didActivateNotification, UIScene.willDeactivateNotification,
                       UIScene.didEnterBackgroundNotification]
        #endif
        for signal in signals {
            NotificationCenter.default.addObserver(bridge, selector: #selector(visibilityChanged(_:)), name: signal, object: nil)
        }
        if let file = Bundle.main.url(forResource: "FootballScores", withExtension: "html"),
           let html = try? String(contentsOf: file, encoding: .utf8) {
            web.loadHTMLString(html, baseURL: nil)
        } else { web.loadHTMLString("<p lang='ko'>점수 화면을 불러올 수 없어요.</p>", baseURL: nil) }
        return web
    }

    private var visible: Bool {
        #if os(macOS)
        return NSApp.isActive && web?.window?.occlusionState.contains(.visible) == true
        #else
        return web?.window?.windowScene?.activationState == .foregroundActive
        #endif
    }

    @objc private func visibilityChanged(_ notification: Notification) {
        #if os(macOS)
        if let window = notification.object as? NSWindow, window !== web?.window { return }
        #else
        if let scene = notification.object as? UIScene, scene !== web?.window?.windowScene { return }
        if notification.name == UIScene.willDeactivateNotification {
            setVisible(false)
            return
        }
        #endif
        setVisible(visible)
    }

    private func setVisible(_ value: Bool) {
        web?.evaluateJavaScript("window.setScoreVisibility?.(" + (value ? "true" : "false") + ")")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { setVisible(visible) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.navigationType == .linkActivated && url == Self.credit {
            decisionHandler(.cancel)
            navigate(Self.credit)
        } else {
            decisionHandler(action.navigationType == .other && url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard Self.isEnabled(in: defaults), message.frameInfo.isMainFrame, message.webView === web, let data = message.body as? [String: String],
              let action = data["action"] else { replyHandler(nil, "Invalid request"); return }
        if action == "initial" {
            replyHandler(["slug": defaults.string(forKey: Self.preference) ?? "", "picker": isPicker,
                          "needsName": defaults.string(forKey: Self.namePreference) == nil], nil)
            return
        }
        guard let slug = data["slug"], slug.range(of: #"^[a-z0-9][a-z0-9-]{0,95}$"#, options: .regularExpression) != nil else {
            replyHandler(nil, "Invalid team or league"); return
        }
        let currentTeam = defaults.string(forKey: Self.preference)
        if (isPicker && action == "follow") || (!isPicker && action == "name" && slug == currentTeam) {
            guard let name = data["name"]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count <= 160
            else { replyHandler(nil, "Invalid team name"); return }
            defaults.set(name, forKey: Self.namePreference)
            if isPicker { defaults.set(slug, forKey: Self.preference) }
            replyHandler(true, nil)
            if isPicker { selected() }
            return
        }
        guard (isPicker && action == "standings") || (!isPicker && action == "team" && slug == currentTeam)
        else { replyHandler(nil, "Unknown request"); return }
        // A native team picker can temporarily take focus from the browser.
        // Only the automatic match polling depends on foreground visibility.
        guard action == "standings" || visible else { replyHandler(nil, "점수 화면이 닫혀 있어요."); return }
        var url = URLComponents(string: "https://sportscore.com/api/widget/" + action + "/")!
        url.queryItems = [URLQueryItem(name: "sport", value: "football"), URLQueryItem(name: "slug", value: slug),
                          URLQueryItem(name: "src", value: "jmb-browser")]
        if action == "team" { url.queryItems?.append(URLQueryItem(name: "limit", value: "30")) }
        request?.cancel()
        request = Task {
            do {
                let (body, response) = try await Self.session.data(from: url.url!)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, body.count <= 500_000,
                      let json = String(data: body, encoding: .utf8) else { throw URLError(.badServerResponse) }
                replyHandler(json, nil)
            } catch { replyHandler(nil, "점수를 가져올 수 없어요.") }
        }
    }
}
