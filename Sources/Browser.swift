import AppKit
import WebKit

private let inputTracker = """
if (!window.__jmbTracksEdits) {
    window.__jmbTracksEdits = true;
    addEventListener('input', event => {
        if (event.isTrusted) webkit.messageHandlers.edited.postMessage(true);
    }, {capture:true, passive:true});
}
"""
final class Tab: NSObject, WKScriptMessageHandler {
    let id = UUID()
    let isPrivate: Bool
    lazy var store: WKWebsiteDataStore = isPrivate ? .nonPersistent() : .default()
    var url: URL?
    var title: String = "새 탭"
    var view: WKWebView?
    var documentRevision = 0
    var provisionalNavigation: WKNavigation?
    var state: Any?
    var dirty = false
    var lastUsed = Date()
    var observers: [NSKeyValueObservation] = []
    var error: String?
    var failedURL: URL?
    init(url: URL? = nil, title: String = "새 탭", isPrivate: Bool = false) { self.url = url; self.title = title; self.isPrivate = isPrivate }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { dirty = true }
    func releaseView() {
        observers.removeAll()
        provisionalNavigation = nil
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "edited", contentWorld: .defaultClient)
        view?.navigationDelegate = nil; view?.uiDelegate = nil
        view?.stopLoading(); view?.removeFromSuperview(); view = nil
    }
}

@MainActor
final class Browser: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let window: NSWindow
    let vpn = ProtonVPN()
    let address = searchField("주소 또는 검색어")
    let page = NSView()
    private let columns = NSSplitViewController()
    var row: NSSplitView { columns.splitView }
    let tabBar = NSStackView()
    let tabsScroll = NSScrollView()
    let notice = NSTextField(wrappingLabelWithString: "")
    private var noticeBar: NSStackView!
    private var retry: NSButton!
    private var alternate: NSButton!
    var searchEngine: SearchEngine {
        get { SearchEngine(rawValue:defaults.string(forKey:"searchEngine") ?? "") ?? .google }
        set {
            defaults.set(newValue.rawValue,forKey:"searchEngine")
            updateSearchHints()
        }
    }
    var tabs: [Tab] = []
    var current = 0
    var active: Tab { tabs[current] }
    var direct: DirectPanel?
    private var chatWidths: [ChatService: CGFloat] = [:]
    var panel: SidePanel?
    var panelWindow: NSWindow?
    var startPage: StartPage?
    private var back: NSButton!, forward: NSButton!, reload: NSButton!
    private let idleDelay: TimeInterval
    private var idleWork: DispatchWorkItem?
    private var lastTabSwitch = Date()
    private var pressure: DispatchSourceMemoryPressure?
    private var saveWork: DispatchWorkItem?
    private var checks = Set<UUID>()
    private var downloads: [ObjectIdentifier: WKDownload] = [:]
    private var gptWidth: CGFloat = 320
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, idleDelay: TimeInterval = 120) {
        self.idleDelay = idleDelay
        self.defaults = defaults
        window = NSWindow(contentRect: .init(x:0,y:0,width:1060,height:720), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing:.buffered, defer:false)
        super.init()
        window.title = "JMB"; window.minSize = .init(width:740,height:420); window.center()
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("JMBMainWindow")
        window.delegate = self
        build()
        restore()
        updateSearchHints()
        displayTab()
        let signal = DispatchSource.makeMemoryPressureSource(eventMask: [.warning,.critical], queue:.main)
        signal.setEventHandler { [weak self] in self?.trim(keep: 1) }
        signal.resume(); pressure = signal
    }
    func show() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    private func build() {
        let root = NSView()
        window.contentView = root
        back = button("chevron.left","뒤로 (⌘[)",self,#selector(goBack))
        forward = button("chevron.right","앞으로 (⌘])",self,#selector(goForward))
        reload = button("arrow.clockwise","새로고침 (⌘R)",self,#selector(refresh))
        address.target = self; address.action = #selector(enterAddress(_:))
        address.controlSize = .regular; address.font = .systemFont(ofSize:13)
        address.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let ai = NSButton(title:"GPT",image:NSImage(systemSymbolName:"sidebar.right",accessibilityDescription:nil)!,target:self,action:#selector(togglePanel))
        ai.imagePosition = .imageLeading; ai.bezelStyle = .rounded; ai.toolTip = "GPT 사이드카 (⌥⌘S)"; ai.setAccessibilityLabel("GPT 사이드카")
        let dm = NSButton(title:"DM",image:NSImage(systemSymbolName:"bubble.left",accessibilityDescription:nil)!,target:self,action:#selector(toggleDirect))
        dm.imagePosition = .imageLeading; dm.bezelStyle = .rounded; dm.toolTip = "Instagram DM (⌥⌘I)"; dm.setAccessibilityLabel("Instagram DM")
        let discord = button("bubble.left.and.bubble.right", "Discord 사이드카 (⌥⌘D)", self, #selector(toggleDiscord))
        vpn.onIssue = { [weak self] message in self?.vpnIssue(message) }
        let nav = stack([dm,discord,back,forward,reload,address,vpn.button,ai],spacing:5)
        nav.edgeInsets = .init(top:1,left:10,bottom:1,right:10)
        nav.heightAnchor.constraint(equalToConstant: 34).isActive = true
        address.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let add = button("plus","새 탭 (⌘T)",self,#selector(addTab))
        tabsScroll.drawsBackground = false
        tabsScroll.hasHorizontalScroller = true; tabsScroll.autohidesScrollers = true
        tabsScroll.scrollerStyle = .overlay
        tabBar.orientation = .horizontal; tabBar.alignment = .centerY; tabBar.spacing = 4
        tabsScroll.documentView = tabBar
        let bar = stack([tabsScroll,add],spacing:4)
        bar.edgeInsets = .init(top:0,left:8,bottom:0,right:8)
        bar.heightAnchor.constraint(equalToConstant:TabStripItem.stripHeight).isActive = true
        notice.font = .systemFont(ofSize:12); notice.textColor = .labelColor
        notice.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        retry = NSButton(title:"다시 시도",target:self,action:#selector(refresh))
        alternate = NSButton(title:"",target:self,action:#selector(searchElsewhere))
        noticeBar = stack([notice,NSView(),retry,alternate],spacing:6)
        noticeBar.edgeInsets = .init(top:4,left:12,bottom:4,right:12)
        noticeBar.isHidden = true
        row.isVertical = true
        row.dividerStyle = .thin
        let content = splitItem(page, minimum: 330)
        content.holdingPriority = NSLayoutConstraint.Priority(240)
        columns.addSplitViewItem(content)
        let contents = stack([nav,line(),noticeBar,columns.view,line(),bar],vertical:true,spacing:0)
        fill(contents,in:root)
        for v in contents.arrangedSubviews { v.widthAnchor.constraint(equalTo:contents.widthAnchor).isActive = true }
    }
    private func vpnIssue(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Proton VPN"
        alert.informativeText = message
        alert.addButton(withTitle:"확인")
        alert.addButton(withTitle:"Proton VPN 열기")
        alert.beginSheetModal(for:window) { result in
            guard result == .alertSecondButtonReturn else { return }
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:ProtonVPN.appID) {
                NSWorkspace.shared.openApplication(at:app,configuration:.init(),completionHandler:nil)
            } else {
                NSWorkspace.shared.open(URL(string:"https://protonvpn.com/download-macos")!)
            }
        }
    }
    private func restore() {
        let stored = defaults.object(forKey: "tabs")
        let saved = stored as? [[String:String]]
        var needsMigration = stored != nil && saved == nil
        tabs = (saved ?? []).map { item in
            let url = item["url"].flatMap(URL.init(string:))
            let page = BrowsingActivity.sessionPage(url, title: item["title"] ?? url?.host ?? "웹페이지")
            if item["url"] != (page.url?.absoluteString ?? "") || item["title"] != page.title { needsMigration = true }
            return Tab(url: page.url, title: page.title)
        }
        let last = defaults.integer(forKey: "active")
        if tabs.indices.contains(last), tabs[last].url == nil {
            current = last
        } else if let home = tabs.firstIndex(where: { $0.url == nil }) {
            current = home
        } else {
            tabs.insert(Tab(), at: 0)
            current = 0
        }
        if needsMigration { persist() }
    }
    func persist() {
        saveWork?.cancel()
        let regular = tabs.filter { !$0.isPrivate }
        let saved = regular.map { tab in
            let page = BrowsingActivity.sessionPage(tab.url, title: tab.title)
            return ["url": page.url?.absoluteString ?? "", "title": page.title]
        }
        defaults.set(saved, forKey: "tabs")
        defaults.set(regular.firstIndex(where: { $0 === active }) ?? 0,forKey:"active")
    }
    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persist() }
        saveWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:work)
    }
    static func isWeb(_ url: URL) -> Bool { BrowsingActivity.isWeb(url) }
    static func destination(_ input: String, using engine: SearchEngine = .google) -> URL? {
        BrowsingActivity.destination(input, using: engine)
    }
    @objc func enterAddress(_ sender: NSTextField) {
        guard let url = Self.destination(sender.stringValue,using:searchEngine) else { return }
        navigate(url)
    }
    private func request(for url: URL) -> URLRequest {
        var request = URLRequest(url:url)
        if SearchEngine.alternative(for:url) != nil { request.timeoutInterval = 15 }
        return request
    }
    func navigate(_ url: URL) {
        guard Self.isWeb(url) else { return }
        active.url = url; active.error = nil; active.failedURL = nil
        active.title = url.host ?? url.absoluteString; active.state = nil
        if active.view == nil { displayTab() }
        else { active.view?.load(request(for:url)); syncUI(); renderTabs() }
        window.makeFirstResponder(active.view); scheduleSave()
    }
    private func makeView(_ t: Tab) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = t.store
        BrowsingActivity.configureTab(config)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if !t.isPrivate { CacheCare.use(config.websiteDataStore, profile: "browser", defaults: defaults) }
        let scripts = config.userContentController
        scripts.add(t,contentWorld:.defaultClient,name:"edited")
        scripts.addUserScript(WKUserScript(source:inputTracker,injectionTime:.atDocumentStart,forMainFrameOnly:false,in:.defaultClient))
        let v = WKWebView(frame:.zero,configuration:config)
        v.allowsBackForwardNavigationGestures = true
        v.navigationDelegate = self; v.uiDelegate = self; t.view = v
        t.observers = [v.observe(\.title,options:[.new]) { [weak self, weak t] v,_ in
            Task { @MainActor in
                guard let self, let t, t.view === v, let title = v.title, !title.isEmpty else { return }
                t.title = title; self.renderTabs(revealActive:t === self.active); self.scheduleSave()
                if t === self.active { self.syncUI() }
            }
        }, v.observe(\.url,options:[.new]) { [weak self, weak t] v,_ in
            Task { @MainActor in
                guard let self, let t, t.view === v, let url = v.url, Self.isWeb(url) else { return }
                t.url = url; self.scheduleSave()
                if t === self.active { self.syncUI() }
            }
        }]
        return v
    }
    func displayTab() {
        page.subviews.forEach { $0.removeFromSuperview() }; startPage = nil
        let t = active; t.lastUsed = Date()
        if let url = t.url {
            let existing = t.view != nil
            let v = t.view ?? makeView(t); fill(v,in:page)
            if !existing {
                if let state = t.state { v.interactionState = state; t.state = nil }
                if v.url == nil { v.load(request(for:url)) }
            }
        } else {
            let home = StartPage(target:self,action:#selector(enterAddress(_:)))
            fill(home,in:page); startPage = home; updateSearchHints()
        }
        address.stringValue = t.url?.absoluteString ?? ""
        syncUI(); renderTabs(); scheduleSave()
        trim(keep:3)
    }
    private func syncUI() {
        let t = active
        if let direct, direct.chat.privateOwner != (t.isPrivate ? t.id : nil) { dismissChat() }
        let handoffURL = t.isPrivate ? nil : BrowsingActivity.shareable(t.view?.url)
        if window.userActivity?.webpageURL != handoffURL {
            window.userActivity?.invalidate()
            window.userActivity = handoffURL.map { url in
                let activity = NSUserActivity(activityType: BrowsingActivity.type)
                BrowsingActivity.configure(activity, url: url)
                return activity
            }
        }
        panel?.source = tabSource
        if address.currentEditor() == nil { address.stringValue = t.url?.absoluteString ?? "" }
        window.title = t.url == nil ? "JMB" : t.title + " · JMB"
        back.isEnabled = t.view?.canGoBack ?? false; forward.isEnabled = t.view?.canGoForward ?? false
        reload.isEnabled = t.url != nil
        notice.stringValue = t.error ?? ""; noticeBar.isHidden = t.error == nil
        let action = SearchEngine.alternative(for:t.failedURL)
        retry.isHidden = false
        alternate.isHidden = action == nil
        if let action { alternate.title = action.engine.rawValue + "에서 검색" }
    }
    private func updateSearchHints() {
        let hint = searchEngine.rawValue + " 검색 또는 주소 입력"
        address.placeholderString = hint
        startPage?.search.placeholderString = hint
    }
    @objc func searchElsewhere() {
        guard let action = SearchEngine.alternative(for:active.failedURL ?? active.url) else { return }
        navigate(action.engine.search(action.query))
    }
    @objc func chooseEngine(_ sender: NSMenuItem) {
        guard let engine = SearchEngine(rawValue:sender.title) else { return }
        searchEngine = engine
        sender.menu?.items.forEach { $0.state = $0.title == engine.rawValue ? .on : .off }
    }
    // One delayed check per browsing pause. An active tab, live media and form edits stay resident.
    private func scheduleIdleTrim() {
        idleWork?.cancel()
        guard tabs.contains(where: { $0 !== active && $0.view != nil && !$0.dirty }) else { return }
        let work = DispatchWorkItem { [weak self] in self?.trim(keep: 1, idleOnly: true) }
        idleWork = work
        let remaining = max(0, idleDelay - Date().timeIntervalSince(lastTabSwitch))
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }
    func trim(keep: Int, idleOnly: Bool = false) {
        let loaded = tabs.filter { $0.view != nil }.count
        if loaded <= keep { return }
        let candidates = tabs.filter { $0 !== active && $0.view != nil && !$0.dirty }.sorted { $0.lastUsed < $1.lastUsed }
        for t in candidates where !checks.contains(t.id) {
            guard let view = t.view, !view.isLoading else { continue }
            checks.insert(t.id)
            view.requestMediaPlaybackState { [weak self,weak t,weak view] state in
                guard let self, let t else { return }
                self.checks.remove(t.id)
                guard (!idleOnly || Date().timeIntervalSince(self.lastTabSwitch) >= self.idleDelay),
                      self.tabs.filter({ $0.view != nil }).count > keep, self.tabs.contains(t), t !== self.active, let view,
                      t.view === view, !view.isLoading, !t.dirty, (state == .none || state == .paused), view.cameraCaptureState == .none, view.microphoneCaptureState == .none else { return }
                t.state = view.interactionState; t.releaseView()
            }
        }
    }
    private func renderTabs(revealActive: Bool = true) {
        var items = tabBar.arrangedSubviews.compactMap { $0 as? TabStripItem }
        if items.map(\.tabID) != tabs.map(\.id) {
            let existing = Dictionary(uniqueKeysWithValues:items.map { ($0.tabID,$0) })
            for item in items {
                tabBar.removeArrangedSubview(item)
                item.removeFromSuperview()
            }
            items = tabs.map { existing[$0.id] ?? TabStripItem(tab:$0,target:self) }
            items.forEach { tabBar.addArrangedSubview($0) }
        }
        for (index,item) in items.enumerated() {
            item.update(title: (tabs[index].isPrivate ? "비공개 · " : "") + tabs[index].title, selected:index == current)
        }
        tabBar.setFrameSize(NSSize(width:ceil(tabBar.fittingSize.width),height:TabStripItem.stripHeight))
        tabBar.layoutSubtreeIfNeeded()
        if revealActive { items[current].scrollToVisible(items[current].bounds) }
    }
    private func tabIndex(for sender: NSButton) -> Int? {
        guard let id = sender.identifier?.rawValue else { return nil }
        return tabs.firstIndex { $0.id.uuidString == id }
    }
    @objc func selectButton(_ sender: NSButton) {
        if let index = tabIndex(for:sender) { select(index) }
    }
    @objc func closeButton(_ sender: NSButton) {
        if let index = tabIndex(for:sender) { closeTab(at:index) }
    }
    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        lastTabSwitch = Date()
        current = index; displayTab(); scheduleIdleTrim()
        window.makeFirstResponder(active.view ?? startPage?.search)
    }
    @objc func addPrivateTab() { tabs.append(Tab(isPrivate: true)); select(tabs.count-1); focusAddress() }
    @objc func addTab() { tabs.append(Tab()); select(tabs.count-1); focusAddress() }
    @objc func closeTab() { closeTab(at:current) }
    private func closeTab(at index: Int) {
        if tabs.count == 1 && active.url == nil { window.performClose(nil); return }
        let wasActive = index == current
        tabs.remove(at:index).releaseView()
        if wasActive {
            if tabs.isEmpty { tabs.append(Tab()) }
            select(min(index,tabs.count-1))
        } else {
            if index < current { current -= 1 }
            renderTabs(revealActive:false)
            scheduleSave()
        }
    }
    @objc func nextTab() { select((current+1) % tabs.count) }
    @objc func previousTab() { select((current+tabs.count-1) % tabs.count) }
    @objc func focusAddress() { window.makeKeyAndOrderFront(nil); window.makeFirstResponder(address); address.selectText(nil) }
    private func showPasskeyMessage(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "패스키"
        alert.informativeText = message
        alert.addButton(withTitle: "확인")
        alert.beginSheetModal(for: window, completionHandler: nil)
    }
    @objc func configurePasskeys() {
        Task { showPasskeyMessage(await Passkeys.configureProvider()) }
    }
    @objc func enablePasskeys() {
        Task { showPasskeyMessage(await Passkeys.requestBrowserAccess()) }
    }
    @objc func openPasskeySiteInSafari() {
        guard active.provisionalNavigation == nil,
              let site = Passkeys.safariSite(active.view?.url, isPrivate: active.isPrivate) else {
            showPasskeyMessage("일반 탭에서 HTTPS 사이트를 연 뒤 선택하세요.")
            return
        }
        guard let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            showPasskeyMessage("이 맥에서 Safari를 찾을 수 없습니다.")
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.open([site], withApplicationAt: safari, configuration: .init())
            } catch { showPasskeyMessage("Safari에서 사이트를 열 수 없습니다. " + error.localizedDescription) }
        }
    }
    @objc func goBack() { active.view?.goBack() }
    @objc func goForward() { active.view?.goForward() }
    @objc func refresh() {
        if let url = active.failedURL ?? active.url, active.error != nil || active.view?.url == nil { navigate(url) } else { active.view?.reload() }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let t = tabs.first(where:{ $0.view === webView }) {
            t.documentRevision += 1
            t.provisionalNavigation = navigation
            syncUI()
        }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let t = tabs.first(where:{ $0.view === webView }) { t.provisionalNavigation = nil; t.documentRevision += 1; t.dirty = false; t.error = nil; t.failedURL = nil }
        syncUI()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncUI()
        trim(keep:3)
        scheduleIdleTrim()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let t = tabs.first(where:{ $0.view === webView }), t.provisionalNavigation === navigation { t.provisionalNavigation = nil }
        failed(webView,error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView,error) }
    private func failed(_ v: WKWebView,_ error: Error) {
        let e = error as NSError
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
        guard let t = tabs.first(where:{ $0.view === v }) else { return }
        let failedURL = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        t.failedURL = failedURL.flatMap { Self.isWeb($0) ? $0 : nil } ?? t.url
        if e.domain == NSURLErrorDomain, e.code == NSURLErrorTimedOut {
            let host = t.failedURL?.host ?? "웹사이트"
            t.error = host + " 서버가 시간 안에 응답하지 않았습니다."
        } else {
            t.error = "페이지를 열 수 없습니다. " + e.localizedDescription
        }
        syncUI()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        tabs.first(where:{ $0.view === webView })?.error = "  페이지 프로세스가 종료되었습니다. ⌘R로 다시 열 수 있습니다."
        syncUI()
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, Self.isWeb(url) {
            if tabs.first(where: { $0.view === webView })?.isPrivate == true { addPrivateTab() } else { addTab() }
            navigate(url)
        }
        return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        if action.targetFrame?.isMainFrame == true, let url = action.request.url, !Self.isWeb(url), url.absoluteString != "about:blank" { decisionHandler(.cancel); return }
        TrackerRules.allowLoad(webView, decision: decisionHandler)
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy)->Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Disposition")?.lowercased() ?? ""
        decisionHandler(response.canShowMIMEType && !disposition.hasPrefix("attachment") ? .allow : .download)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { accept(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { accept(download) }
    private func accept(_ download: WKDownload) { downloads[ObjectIdentifier(download)] = download; download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let sheet = NSSavePanel(); sheet.nameFieldStringValue = (suggestedFilename as NSString).lastPathComponent
        sheet.beginSheetModal(for:window) { [weak self] answer in
            if answer != .OK { self?.downloads.removeValue(forKey:ObjectIdentifier(download)) }
            completionHandler(answer == .OK ? sheet.url : nil)
        }
    }
    func downloadDidFinish(_ download: WKDownload) { downloads.removeValue(forKey:ObjectIdentifier(download)) }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey:ObjectIdentifier(download))
        if (error as NSError).code != NSURLErrorCancelled { notice.stringValue = "다운로드 실패 · " + error.localizedDescription; retry.isHidden = true; alternate.isHidden = true; noticeBar.isHidden = false }
    }
    func excerpt(_ kind: Int) async throws -> String? {
        guard kind != 0 else { return nil }
        let t = active
        guard let v = t.view, let url = v.url, Self.isWeb(url) else { throw BrowserError("먼저 웹페이지를 열어 주세요.") }
        let js = kind == 1 ? "String(window.getSelection() || '').trim().slice(0,12000)" : "(document.querySelector('article') || document.querySelector('main') || document.body)?.innerText.trim().slice(0,12000) || ''"
        let s: String? = try await withCheckedThrowingContinuation { continuation in
            v.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? String })
            }
        }
        guard t === active, v.url == url else { throw BrowserError("탭이 바뀌었습니다. 현재 페이지에서 다시 시도해 주세요.") }
        guard let s, !s.isEmpty else { throw BrowserError(kind == 1 ? "페이지에서 설명할 문장을 먼저 선택해 주세요." : "이 페이지에서 읽을 수 있는 본문을 찾지 못했습니다.") }
        return s
    }
    @objc func toggleDirect() { toggleChat(.instagram) }
    @objc func toggleDiscord() { toggleChat(.discord) }

    private func splitItem(_ view: NSView, minimum: CGFloat) -> NSSplitViewItem {
        let controller = NSViewController()
        controller.view = view
        let item = NSSplitViewItem(viewController: controller)
        item.minimumThickness = minimum
        item.canCollapse = false
        return item
    }

    private func removeColumn(_ view: NSView) {
        if let item = columns.splitViewItems.first(where: { $0.viewController.view === view }) {
            columns.removeSplitViewItem(item)
        }
    }

    private func openColumn(_ view: NSView, onLeft: Bool, width: CGFloat, minimum: CGFloat) {
        let item = splitItem(view, minimum: minimum)
        item.holdingPriority = NSLayoutConstraint.Priority(260)
        columns.insertSplitViewItem(item, at: onLeft ? 0 : columns.splitViewItems.count)
        updateMinimum()
        window.contentView?.layoutSubtreeIfNeeded()
        let divider = onLeft ? 0 : columns.splitViewItems.count - 2
        let position = onLeft ? width : row.bounds.width - width - row.dividerThickness
        row.setPosition(position, ofDividerAt: divider)
    }

    func dismissChat() {
        if let d = direct {
            chatWidths[d.chat.service] = d.frame.width
            d.chat.stop()
            removeColumn(d)
            direct = nil
            updateMinimum()
        }
    }
    private func toggleChat(_ service: ChatService) {
        let wasOpen = direct?.chat.service == service
        dismissChat()
        guard !wasOpen else { return }
        let owner = active.isPrivate ? active.id : nil
        let d = DirectPanel(service: service, privateOwner: owner); direct = d
        d.dismiss = { [weak self] in self?.dismissChat() }
        d.chat.openLink = { [weak self] url in
            guard let self else { return }
            if owner != nil { self.addPrivateTab() } else { self.addTab() }
            self.navigate(url)
        }
        openColumn(d, onLeft: true, width: chatWidths[service] ?? 350, minimum: 240)
    }
    private func updateMinimum() {
        let width = columns.splitViewItems.reduce(CGFloat.zero) { $0 + $1.minimumThickness }
            + CGFloat(columns.splitViewItems.count - 1) * row.dividerThickness
        window.minSize.width = max(740,width)
        if window.frame.width < window.minSize.width {
            var f = window.frame; f.size.width = window.minSize.width; window.setFrame(f,display:true)
        }
    }
    @objc func togglePanel() {
        if panel != nil { dismissPanel(); return }
        let p = SidePanel(frame:.zero); panel = p
        p.source = tabSource
        p.context = { [weak self] scope, source in
            guard let self else { throw CancellationError() }
            return try await self.attachment(for:scope,source:source)
        }
        p.detach = { [weak self] in self?.toggleDetach() }
        p.dismiss = { [weak self] in self?.dismissPanel() }
        dock(p); window.makeFirstResponder(p.question)
    }
    private func dock(_ p: SidePanel) {
        openColumn(p, onLeft: false, width: gptWidth, minimum: 300)
    }
    private func undock(_ p: SidePanel) {
        gptWidth = p.frame.width
        removeColumn(p)
    }
    @objc func toggleDetach() {
        if panel == nil { togglePanel() }
        guard let p = panel else { return }
        if let w = panelWindow {
            w.delegate = nil; p.removeFromSuperview(); w.close(); panelWindow = nil; dock(p); window.makeKeyAndOrderFront(nil)
        } else {
            undock(p)
            let w = NSWindow(contentRect:.init(x:0,y:0,width:370,height:490),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            w.minSize = .init(width:300,height:260); w.title = "GPT 사이드카 · JMB"; w.isReleasedWhenClosed = false; w.delegate = self
            let host = NSView(); w.contentView = host; fill(p,in:host)
            w.center(); panelWindow = w; w.makeKeyAndOrderFront(nil); w.makeFirstResponder(p.question)
        }
        updateMinimum()
    }

    func dismissPanel() {
        guard let p = panel else { return }
        p.clearConversation()
        if let w = panelWindow { w.delegate = nil; w.close(); panelWindow = nil } else { undock(p) }
        panel = nil; updateMinimum()
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === panelWindow { panel?.clearConversation(); panelWindow = nil; panel = nil; updateMinimum() }
        else if notification.object as? NSWindow === window { dismissChat(); dismissPanel(); persist() }
    }
}
