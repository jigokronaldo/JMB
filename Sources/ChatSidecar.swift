import Combine
import Foundation
import WebKit

enum ChatService: String {
    case instagram, discord

    var title: String { self == .discord ? "Discord" : "Instagram DM" }
    var inbox: URL {
        switch self {
        case .discord: return URL(string: "https://discord.com/channels/@me")!
        case .instagram: return URL(string: "https://www.instagram.com/direct/inbox/")!
        }
    }
    var storeID: UUID {
        switch self {
        case .instagram: return UUID(uuidString: "7F797157-CC8C-49FB-B92B-B83F3AE394BE")!
        case .discord: return UUID(uuidString: "D655B506-61F9-4780-982A-A34F8D16AC30")!
        }
    }

    func contains(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
        switch self {
        case .discord: return host == "discord.com" || host == "www.discord.com"
        case .instagram:
            return ["instagram.com", "facebook.com", "meta.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    enum Route { case inside, newTab, cancel }
    func route(_ url: URL, mainTarget: Bool, clickedInMainFrame: Bool) -> Route {
        if contains(url) { return .inside }
        if !mainTarget && url.absoluteString == "about:blank" { return .inside }
        guard let scheme = url.scheme?.lowercased(), url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty else { return .cancel }
        if !mainTarget { return scheme == "https" ? .inside : .cancel }
        guard clickedInMainFrame, scheme == "https" || (self == .instagram && scheme == "http") else { return .cancel }
        return .newTab
    }
}

@MainActor
final class ChatSidecar: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let service: ChatService
    let privateOwner: UUID?
    @Published private(set) var error: String?
    var openLink: ((URL) -> Void)?
    private weak var web: WKWebView?

    init(_ service: ChatService, privateOwner: UUID?) {
        self.service = service
        self.privateOwner = privateOwner
    }

    func makeView() -> WKWebView {
        let config = WKWebViewConfiguration()
        if privateOwner == nil, #available(macOS 14, iOS 17, *) {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: service.storeID)
            CacheCare.use(config.websiteDataStore, profile: service.rawValue)
        } else {
            config.websiteDataStore = .nonPersistent()
        }
        if service == .discord { BrowsingActivity.configureTab(config) }
        else { WebPrivacy.configure(config) }
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        web = view
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        inbox()
        return view
    }

    func inbox() { error = nil; web?.load(URLRequest(url: service.inbox)) }
    func reload() {
        guard let web, let url = web.url, service.contains(url) else { inbox(); return }
        error = nil
        web.reload()
    }

    func stop() {
        let view = web
        web = nil
        view?.navigationDelegate = nil
        view?.uiDelegate = nil
        view?.stopLoading()
        openLink = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard webView === web, let url = action.request.url, !action.shouldPerformDownload else {
            decisionHandler(.cancel); return
        }
        let clicked = action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        switch service.route(url, mainTarget: action.targetFrame?.isMainFrame != false, clickedInMainFrame: clicked) {
        case .inside:
            TrackerRules.allowLoad(webView) { [weak self, weak webView] policy in
                guard let webView, webView === self?.web else { decisionHandler(.cancel); return }
                decisionHandler(policy)
            }
        case .newTab: decisionHandler(.cancel); openLink?(url)
        case .cancel: decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard webView === web, response.canShowMIMEType, let url = response.response.url,
              !response.isForMainFrame || service.contains(url) else { decisionHandler(.cancel); return }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        decisionHandler(disposition?.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") == true ? .cancel : .allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if webView === web, let url = action.request.url, service.contains(url), !action.shouldPerformDownload {
            webView.load(action.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(service == .discord ? .deny : .prompt)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { error = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { error = "연결이 종료됐어요. 새로고침해 주세요." }

    private func failed(_ failure: Error) {
        let issue = failure as NSError
        if issue.domain == NSURLErrorDomain && issue.code == NSURLErrorCancelled { return }
        if issue.domain == "WebKitErrorDomain" && issue.code == 102 { return }
        error = issue.localizedDescription
    }
}
