import AppKit
import WebKit

/// A separate top-level WebKit surface with its own cookie store and no script bridge.
@MainActor
final class DirectPanel: NSView, WKNavigationDelegate, WKUIDelegate {
    static let inbox = URL(string: "https://www.instagram.com/direct/inbox/")!
    let web: WKWebView
    let status = NSTextField(wrappingLabelWithString: "")
    var dismiss: (() -> Void)?
    var openLink: ((URL) -> Void)?

    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        WebPrivacy.configure(config)
        if #available(macOS 14.0, *) {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "7F797157-CC8C-49FB-B92B-B83F3AE394BE")!)
        } else { config.websiteDataStore = .nonPersistent() }
        if config.websiteDataStore.isPersistent { CacheCare.use(config.websiteDataStore, profile: "instagram") }
        web = WKWebView(frame:.zero, configuration:config)
        super.init(frame:frame)
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        let title = label("Instagram DM",size:16,weight:.semibold)
        let header = stack([title,NSView(),button("tray","받은 메시지함",self,#selector(inbox)),button("arrow.clockwise","DM 새로고침",self,#selector(reload)),button("xmark","DM 닫기",self,#selector(closePanel))],spacing:3)
        header.edgeInsets = .init(top:4,left:12,bottom:4,right:8)
        header.heightAnchor.constraint(equalToConstant:42).isActive = true
        status.textColor = .secondaryLabelColor; status.font = .systemFont(ofSize:12); status.isHidden = true
        let layout = stack([header,line(),status,web],vertical:true,spacing:0)
        fill(layout,in:self)
        for v in layout.arrangedSubviews { v.widthAnchor.constraint(equalTo:layout.widthAnchor).isActive = true }
        inbox()
    }
    required init?(coder:NSCoder) { fatalError() }
    @objc func inbox() { status.isHidden = true; web.load(URLRequest(url:Self.inbox)) }
    @objc func reload() { if web.url == nil { inbox() } else { web.reload() } }
    @objc func closePanel() { dismiss?() }
    func stop() { web.navigationDelegate = nil; web.uiDelegate = nil; web.stopLoading() }
    private func isLoginOrInbox(_ url: URL) -> Bool {
        guard url.scheme == "https", let h = url.host?.lowercased() else { return false }
        return ["instagram.com","facebook.com","meta.com"].contains { h == $0 || h.hasSuffix("." + $0) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, action.targetFrame?.isMainFrame == true || action.targetFrame == nil else { TrackerRules.allowLoad(webView, decision: decisionHandler); return }
        if isLoginOrInbox(url) { TrackerRules.allowLoad(webView, decision: decisionHandler) }
        else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, Browser.isWeb(url) { openLink?(url) }
        }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, isLoginOrInbox(url) { web.load(action.request) }
        return nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { status.isHidden = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { status.stringValue = "  연결이 종료되었습니다. 새로고침해 주세요."; status.isHidden = false }
    private func failed(_ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        status.stringValue = "  " + error.localizedDescription; status.isHidden = false
    }
}
