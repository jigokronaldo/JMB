import AppKit
import WebKit

final class Tab: NSObject, WKScriptMessageHandler {
    let id = UUID()
    let isPrivate: Bool
    var isSettings = false
    var settingsCategory = SettingsCategory.general
    weak var settingsOrigin: Tab?
    lazy var store: WKWebsiteDataStore = isPrivate ? .nonPersistent() : .default()
    var url: URL?
    var title: String = "새 탭"
    var stripTitle: String { isPrivate ? "비공개 · " + title : title }
    var view: WKWebView?
    var documentRevision = 0
    var latestNavigation: WKNavigation?
    var provisionalNavigation: WKNavigation?
    var state: Any?
    var dirty = false
    var lastUsed = Date()
    var observers: [NSKeyValueObservation] = []
    var error: String?
    var failedURL: URL?
    init(url: URL? = nil, title: String = "새 탭", isPrivate: Bool = false) { self.url = url; self.title = title; self.isPrivate = isPrivate }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.webView === view { dirty = true }
    }
    func releaseView() {
        observers.removeAll()
        latestNavigation = nil
        provisionalNavigation = nil
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "edited", contentWorld: .defaultClient)
        view?.navigationDelegate = nil; view?.uiDelegate = nil
        view?.stopLoading(); view?.removeFromSuperview(); view = nil
    }
}

@MainActor
final class Browser: NSObject, NSWindowDelegate, NSMenuItemValidation, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let window: NSWindow
    let vpn = ProtonVPN()
    let address = searchField("주소 또는 검색어")
    let page = NSView()
    private let columns = NSSplitViewController()
    var row: NSSplitView { columns.splitView }
    let tabBar = NSView()
    private var tabItems = [UUID: TabStripItem]()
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
            settingsPage?.engine.selectItem(withTitle: newValue.rawValue)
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
    private var settingsPage: BrowserSettingsView?
    var showsFootballScores: Bool { FootballScores.isEnabled(in: defaults) }

    @objc func toggleFootballScores(_ sender: NSSwitch) {
        defaults.set(sender.state == .on, forKey: FootballScores.enabledPreference)
        settingsPage?.updateFootball()
    }

    var appearanceMode: AppearanceMode {
        defaults.string(forKey: AppearanceMode.defaultsKey).flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }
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
        window.backgroundColor = Theme.chrome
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
        for control in [ai, dm] { control.contentTintColor = Theme.ink }
        vpn.onIssue = { [weak self] message in self?.vpnIssue(message) }
        let nav = stack([dm,discord,back,forward,reload,address,vpn.button,ai],spacing:5)
        nav.edgeInsets = .init(top:1,left:10,bottom:1,right:10)
        nav.heightAnchor.constraint(equalToConstant: 34).isActive = true
        address.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let add = button("plus","새 탭 (⌘T)",self,#selector(addTab))
        tabsScroll.drawsBackground = false
        tabsScroll.hasHorizontalScroller = true; tabsScroll.autohidesScrollers = true
        tabsScroll.scrollerStyle = .overlay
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
        let regular = tabs.filter { !$0.isPrivate && !$0.isSettings }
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
        active.isSettings = false
        active.settingsOrigin = nil
        active.url = url; active.error = nil; active.failedURL = nil
        active.title = url.host ?? url.absoluteString; active.state = nil
        if let view = active.view {
            view.load(request(for:url))
            syncUI(); updateTabTitle(active); scheduleSave()
        } else { displayTab() }
        window.makeFirstResponder(active.view)
    }
    private func makeView(_ t: Tab) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = t.store
        BrowsingActivity.configureTab(config)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if !t.isPrivate { CacheCare.use(config.websiteDataStore, profile: "browser", defaults: defaults) }
        BrowsingActivity.trackEdits(in: config, handler: t)
        let v = WKWebView(frame:.zero,configuration:config)
        v.allowsBackForwardNavigationGestures = true
        v.navigationDelegate = self; v.uiDelegate = self; t.view = v
        t.observers = [v.observe(\.title,options:[.new]) { [weak self, weak t] v,_ in
            Task { @MainActor in
                guard let self, let t, t.view === v, let title = v.title, !title.isEmpty, title != t.title else { return }
                t.title = title; self.updateTabTitle(t); self.scheduleSave()
                if t === self.active { self.syncUI() }
            }
        }, v.observe(\.url,options:[.new]) { [weak self, weak t] v,_ in
            Task { @MainActor in
                guard let self, let t, t.view === v, let url = v.url, Self.isWeb(url), url != t.url else { return }
                t.url = url; self.scheduleSave()
                if t === self.active { self.syncUI() }
            }
        }]
        return v
    }
    func displayTab() {
        let t = active
        t.lastUsed = Date()
        let reuseHome = t.url == nil && !t.isSettings && !t.isPrivate &&
            startPage?.isPrivate == false && startPage?.search.stringValue.isEmpty == true && startPage?.search.currentEditor() == nil
        if !reuseHome {
            page.subviews.forEach { $0.removeFromSuperview() }
            startPage = nil
            settingsPage = nil
        }
        if t.isSettings {
            let settings = BrowserSettingsView(browser: self, defaults: defaults)
            fill(settings, in: page)
            settingsPage = settings
        } else if let url = t.url {
            let existing = t.view != nil
            let v = t.view ?? makeView(t); fill(v,in:page)
            if !existing {
                if let state = t.state {
                    v.interactionState = state
                    t.state = nil
                    if v.url.map(Self.isWeb) != true { v.load(request(for:url)) }
                } else { v.load(request(for:url)) }
            }
        } else if !reuseHome {
            let home = StartPage(target:self, action:#selector(enterAddress(_:)), isPrivate: t.isPrivate, defaults: defaults)
            fill(home,in:page); startPage = home; updateSearchHints()
        }
        let location = t.url?.absoluteString ?? ""
        if address.stringValue != location { address.stringValue = location }
        syncUI(); renderTabs(); scheduleSave()
        trim(keep: active.url == nil ? 1 : 2)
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
        let location = t.url?.absoluteString ?? ""
        if address.currentEditor() == nil && address.stringValue != location { address.stringValue = location }
        let title = t.url == nil && !t.isSettings ? "JMB" : t.title + " · JMB"
        if window.title != title { window.title = title }
        back.isEnabled = t.view?.canGoBack ?? false; forward.isEnabled = t.view?.canGoForward ?? false
        reload.isEnabled = t.url != nil
        noticeBar.isHidden = t.error == nil
        guard let error = t.error else { return }
        notice.stringValue = error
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
    @objc func openSettings() {
        guard !active.isSettings else { return }
        let isPrivate = active.isPrivate
        if let index = tabs.firstIndex(where: { $0.isSettings && $0.isPrivate == isPrivate }) {
            tabs[index].settingsOrigin = active
            select(index)
            return
        }
        let tab = Tab(title: "브라우저 설정", isPrivate: isPrivate)
        tab.isSettings = true
        tab.settingsOrigin = active
        tabs.append(tab)
        select(tabs.count - 1)
    }
    @objc func pickSettingsEngine(_ sender: NSPopUpButton) {
        guard let title = sender.titleOfSelectedItem, let engine = SearchEngine(rawValue: title) else { return }
        searchEngine = engine
    }
    func setAppearance(_ mode: AppearanceMode) {
        defaults.set(mode.rawValue, forKey: AppearanceMode.defaultsKey)
        NSApp.appearance = mode.appKitAppearance
        settingsPage?.updateAppearance(mode)
    }
    @objc func chooseAppearance(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let mode = AppearanceMode(rawValue: raw) else { return }
        setAppearance(mode)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(chooseAppearance(_:)) {
            item.state = (item.representedObject as? String) == appearanceMode.rawValue ? .on : .off
        } else if item.action == #selector(chooseEngine(_:)) {
            item.state = item.title == searchEngine.rawValue ? .on : .off
        }
        return true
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
        let loaded = tabs.filter { $0.view != nil }
        guard loaded.count > keep else { return }
        let background = loaded.filter { $0 !== active }.sorted { $0.lastUsed > $1.lastUsed }
        let warmCount = max(0, keep - (active.view == nil ? 0 : 1))
        for t in background.dropFirst(warmCount) where !t.dirty && !checks.contains(t.id) {
            guard let view = t.view, !view.isLoading else { continue }
            let lastUsed = t.lastUsed
            let id = t.id
            checks.insert(id)
            view.requestMediaPlaybackState { [weak self, weak t, weak view] state in
                guard let self else { return }
                self.checks.remove(id)
                guard let t else { return }
                guard (!idleOnly || Date().timeIntervalSince(self.lastTabSwitch) >= self.idleDelay),
                      t.lastUsed == lastUsed, self.tabs.lazy.filter({ $0.view != nil }).prefix(keep + 1).count > keep,
                      t !== self.active, let view, t.view === view, !view.isLoading, !t.dirty,
                      state == .none || state == .paused, view.cameraCaptureState == .none, view.microphoneCaptureState == .none else { return }
                t.state = view.interactionState; t.releaseView()
            }
        }
    }
    private func updateTabTitle(_ tab: Tab) {
        guard let item = tabItems[tab.id] else { renderTabs(); return }
        let width = item.preferredWidth
        let selected = tab === active
        item.update(title:tab.stripTitle, selected:selected)
        if width != item.preferredWidth { renderTabs(revealActive:selected) }
        else if selected { item.scrollToVisible(item.bounds) }
    }
    private func renderTabs(revealActive: Bool = true) {
        var x: CGFloat = 0
        for (index, tab) in tabs.enumerated() {
            let item: TabStripItem
            if let existing = tabItems[tab.id] {
                item = existing
            } else {
                item = TabStripItem(tab: tab, target: self)
                tabItems[tab.id] = item
                tabBar.addSubview(item)
            }
            item.update(title:tab.stripTitle, selected:index == current)
            let frame = NSRect(x: x, y: 2, width: item.preferredWidth, height: TabStripItem.stripHeight - 4)
            if item.frame != frame { item.frame = frame }
            x = frame.maxX + 4
        }
        let size = NSSize(width: max(0, x - 4), height: TabStripItem.stripHeight)
        if tabBar.frame.size != size { tabBar.setFrameSize(size) }
        if revealActive, let item = tabItems[active.id] { item.scrollToVisible(item.bounds) }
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
        if tabs.count == 1 && active.url == nil && !active.isSettings { window.performClose(nil); return }
        let wasActive = index == current
        let origin = tabs[index].settingsOrigin
        let closed = tabs.remove(at:index)
        tabItems.removeValue(forKey: closed.id)?.removeFromSuperview()
        closed.releaseView()
        if wasActive {
            if tabs.isEmpty { tabs.append(Tab()) }
            select(tabs.firstIndex(where: { $0 === origin }) ?? min(index,tabs.count-1))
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
    @objc func goBack() { active.view?.goBack() }
    @objc func goForward() { active.view?.goForward() }
    @objc func refresh() {
        if let url = active.failedURL ?? active.url, active.error != nil || active.view?.url == nil { navigate(url) } else { active.view?.reload() }
    }
    private func tab(for view: WKWebView) -> Tab? {
        active.view === view ? active : tabs.first { $0.view === view }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tab(for:webView) else { return }
        tab.documentRevision += 1
        tab.latestNavigation = navigation
        tab.provisionalNavigation = navigation
        if tab === active { syncUI() }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let tab = tab(for:webView), tab.latestNavigation == nil || tab.latestNavigation === navigation else { return }
        tab.provisionalNavigation = nil
        tab.documentRevision += 1
        tab.dirty = false; tab.error = nil; tab.failedURL = nil
        if tab === active { syncUI() }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if active.view === webView { syncUI() }
        trim(keep: active.url == nil ? 1 : 2)
        scheduleIdleTrim()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard let tab = tab(for:webView), tab.latestNavigation == nil || tab.latestNavigation === navigation else { return }
        tab.provisionalNavigation = nil
        failed(webView,error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let tab = tab(for:webView), tab.latestNavigation == nil || tab.latestNavigation === navigation else { return }
        failed(webView,error)
    }
    private func failed(_ v: WKWebView,_ error: Error) {
        let e = error as NSError
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
        guard let t = tab(for:v) else { return }
        let failedURL = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        t.failedURL = failedURL.flatMap { Self.isWeb($0) ? $0 : nil } ?? t.url
        if e.domain == NSURLErrorDomain, e.code == NSURLErrorTimedOut {
            let host = t.failedURL?.host ?? "웹사이트"
            t.error = host + " 서버가 시간 안에 응답하지 않았습니다."
        } else {
            t.error = "페이지를 열 수 없습니다. " + e.localizedDescription
        }
        if t === active { syncUI() }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab = tab(for:webView) else { return }
        tab.latestNavigation = nil
        tab.provisionalNavigation = nil
        tab.error = "페이지 프로세스가 종료되었습니다. ⌘R로 다시 열 수 있습니다."
        if tab === active { syncUI() }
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
