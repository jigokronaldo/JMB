import AppKit
import WebKit
MainActor.assumeIsolated {
    _ = NSApplication.shared
    let domain = "local.jmb.launch-test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let urls = ["https://example.invalid/", "https://www.google.com/search?q=fixture"]
    prefs.set(urls.map { ["url": $0, "title": "fixture"] }, forKey: "tabs")
    prefs.set(1, forKey: "active")
    let browser = Browser(defaults: prefs)
    precondition(browser.startPage != nil && browser.active.url == nil)
    precondition(browser.tabs.compactMap { $0.url?.absoluteString } == urls)
    precondition(browser.tabs.allSatisfy { $0.view == nil })
    browser.persist()
    prefs.set(2, forKey: "active")
    let reopened = Browser(defaults: prefs)
    precondition(reopened.startPage != nil && reopened.tabs.count == 3 && reopened.active.url == nil)
    print("PASS cold launch shows native JMB Home, keeps saved tabs unloaded and reuses Home")

    browser.window.contentView?.layoutSubtreeIfNeeded()
    for field in [browser.address, browser.startPage!.search] {
        precondition(browser.window.makeFirstResponder(field))
        let editor = field.currentEditor() as! NSTextView
        let cell = field.cell as! NSSearchFieldCell
        let editorRect = field.convert(editor.bounds, from: editor)
        let textRect = cell.searchTextRect(forBounds: field.bounds)
        precondition(abs(editorRect.minX - textRect.minX) <= 1)
        precondition(editorRect.minX > cell.searchButtonRect(forBounds: field.bounds).midX)
        precondition(abs(editorRect.midY - field.bounds.midY) <= 2)
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(editor.hasMarkedText())
        editor.unmarkText()
        precondition(field.stringValue == "한")
    }
    print("PASS toolbar and Home keep the focused editor beside the search icon during Korean input")

    let home = browser.active
    browser.openSettings()
    let settings = browser.active
    browser.openSettings()
    precondition(settings.isSettings && settings.view == nil && browser.active === settings)
    browser.persist()
    precondition((prefs.array(forKey: "tabs") ?? []).count == 3)
    browser.closeTab()
    precondition(browser.active === home)
    browser.addPrivateTab()
    browser.openSettings()
    precondition(browser.active.isPrivate && browser.active.isSettings)
    print("PASS native settings reuse, session exclusion, return to Home and private scope")

}

MainActor.assumeIsolated {
    @MainActor func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
    let domain = "local.jmb.football-test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    @MainActor func openHomeSettings(_ browser: Browser) {
        browser.openSettings()
        let home = descendants(browser.page).compactMap { $0 as? NSButton }.first { $0.title == "홈 화면" }!
        precondition(home.sendAction(home.action, to: home.target))
    }
    let browser = Browser(defaults: prefs)
    precondition(!descendants(browser.page).contains { $0 is WKWebView })
    openHomeSettings(browser)
    precondition(descendants(browser.page).compactMap { $0 as? NSButton }.contains { $0.title == "응원 팀 선택" })
    browser.closeTab()
    prefs.set("fc-seoul", forKey: FootballScores.preference)
    @MainActor func toggle(_ browser: Browser, to state: NSControl.StateValue) {
        openHomeSettings(browser)
        let control = descendants(browser.page).compactMap { $0 as? NSSwitch }.first!
        precondition(control.state != state)
        control.state = state
        precondition(control.sendAction(control.action, to: control.target))
        browser.closeTab()
    }
    toggle(browser, to: .off)
    let reopened = Browser(defaults: prefs)
    for home in [browser.page, reopened.page] {
        precondition(!descendants(home).contains { $0 is WKWebView })
        precondition(!descendants(home).compactMap { $0 as? NSButton }.contains { $0.title == "응원 팀 선택" })
    }
    toggle(reopened, to: .on)
    precondition(prefs.string(forKey: FootballScores.preference) == "fc-seoul")
    precondition(descendants(reopened.page).contains { $0 is WKWebView })
    precondition(!descendants(reopened.page).compactMap { $0 as? NSButton }.contains { $0.title == "응원 해제" })
    reopened.addPrivateTab()
    precondition(!descendants(reopened.page).contains { $0 is WKWebView })
    reopened.closeTab()
    openHomeSettings(reopened)
    let actions = descendants(reopened.page).compactMap { $0 as? NSButton }
    precondition(actions.contains { $0.title == "팀 변경" })
    let remove = actions.first { $0.title == "응원 해제" }!
    precondition(remove.sendAction(remove.action, to: remove.target))
    reopened.closeTab()
    precondition(prefs.string(forKey: FootballScores.preference) == nil)
    precondition(!descendants(reopened.page).contains { $0 is WKWebView })
    print("PASS favorite management in settings, persistence and private Home exclusion")
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let domain = "local.jmb.fixture." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let raw = "https://fixtureUser:fixture%40Password@example.invalid:8081/a%2Fb?q=a%26b#section"
    let expected = "https://example.invalid:8081/a%2Fb?q=a%26b#section"
    prefs.set([["url": "", "title": "새 탭"], ["url": raw, "title": raw]], forKey: "tabs")
    let browser = Browser(defaults: prefs)
    precondition(browser.tabs.count == 2 && browser.current == 0 && browser.tabs[1].url?.absoluteString == expected)
    func stored() -> [[String: String]] { prefs.array(forKey: "tabs") as! [[String: String]] }
    precondition(stored()[1] == ["url": expected, "title": "example.invalid"])
    let tab = browser.tabs[1]
    tab.url = URL(string: raw); tab.title = "fixturePassword"
    browser.persist()
    precondition(stored()[1] == ["url": expected, "title": "example.invalid"])
    tab.url = URL(string: expected); tab.title = raw
    browser.persist()
    precondition(stored()[1]["title"] == "example.invalid")
    tab.title = "Ordinary page"; browser.persist()
    precondition(stored()[1]["title"] == "Ordinary page")
    print("PASS macOS session migration, live save, title cleanup and ordinary URL fidelity")

    browser.addTab()
    browser.togglePanel()
    let panel = browser.panel!
    panel.question.stringValue = "regular draft"
    browser.addTab()
    precondition(panel.question.stringValue == "regular draft")
    browser.addPrivateTab()
    precondition(panel.question.stringValue.isEmpty)
    browser.toggleDetach()
    let detached = browser.panelWindow!
    detached.makeFirstResponder(panel.question)
    let editor = panel.question.currentEditor() as! NSTextView
    editor.insertText("private draft", replacementRange: NSRange(location: 0, length: 0))
    panel.result.string = "private answer"
    browser.addPrivateTab()
    precondition(panel.question.stringValue.isEmpty && panel.result.string.isEmpty)
    precondition(editor.string.isEmpty && editor.undoManager?.canUndo == false)
    panel.question.stringValue = "second private draft"
    panel.result.string = "second private answer"
    browser.closeTab()
    precondition(panel.question.stringValue.isEmpty && panel.result.string.isEmpty)
    panel.result.string = "close to regular"
    browser.closeTab()
    precondition(!browser.active.isPrivate && panel.result.string.isEmpty && browser.panelWindow === detached)
    print("PASS docked and detached GPT privacy, editor undo clearance, private switch and close")

    browser.addPrivateTab()
    let regularIndex = browser.current - 1
    var resumeContext: CheckedContinuation<Void, Never>?
    var finished = false
    panel.context = { _, _ in
        await withCheckedContinuation { resumeContext = $0 }
        finished = true
        precondition(Task.isCancelled)
        throw BrowserError("old private request")
    }
    panel.question.stringValue = "private question in progress"
    panel.submit()
    let deadline = Date().addingTimeInterval(3)
    while resumeContext == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(resumeContext != nil)
    browser.select(regularIndex)
    resumeContext?.resume()
    while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(finished && !browser.active.isPrivate && panel.result.string.isEmpty && panel.question.stringValue.isEmpty)
    browser.dismissPanel()
    print("PASS pending private request cancelled and late completion ignored")
}

MainActor.assumeIsolated {
    let discord = ChatService.discord
    precondition(discord.route(discord.inbox, mainTarget: true, clickedInMainFrame: false) == .inside)
    let outside = URL(string: "https://example.org/article")!
    precondition(discord.route(outside, mainTarget: true, clickedInMainFrame: true) == .newTab)
    precondition(discord.route(outside, mainTarget: true, clickedInMainFrame: false) == .cancel)
    precondition(discord.route(URL(string: "about:blank")!, mainTarget: false, clickedInMainFrame: false) == .inside)
    for value in ["http://discord.com", "https://discord.com.example.org", "https://name@discord.com", "https://discord.com:444", "file:///example"] {
        let url = URL(string: value)!
        precondition(!discord.contains(url))
        precondition(discord.route(url, mainTarget: true, clickedInMainFrame: false) == .cancel)
    }
    let name = "local.jmb.chat-test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    let browser = Browser(defaults: prefs)
    precondition(browser.direct == nil)
    weak var released: WKWebView?
    autoreleasepool {
        browser.toggleDiscord()
        let panel = browser.direct!
        released = panel.web
        let config = panel.web.configuration
        precondition(config.websiteDataStore !== WKWebsiteDataStore.default())
        precondition(config.defaultWebpagePreferences.isLockdownModeEnabled && config.userContentController.userScripts.isEmpty)
        if #available(macOS 14, *) { precondition(config.websiteDataStore.identifier == discord.storeID) }
        browser.togglePanel()
        browser.window.setContentSize(NSSize(width: 1250, height: 680))
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let right = browser.panel!
        let rightWidth = right.frame.width
        browser.row.setPosition(410, ofDividerAt: 0)
        browser.window.contentView?.layoutSubtreeIfNeeded()
        precondition(abs(panel.frame.width - 410) <= 1 && abs(right.frame.width - rightWidth) <= 1)
        browser.row.setPosition(browser.row.bounds.width - 380 - browser.row.dividerThickness, ofDividerAt: 1)
        browser.window.contentView?.layoutSubtreeIfNeeded()
        precondition(abs(right.frame.width - 380) <= 1 && abs(panel.frame.width - 410) <= 1)
        precondition(panel.web === released)
        browser.toggleDirect()
        precondition(browser.direct?.chat.service == .instagram && browser.panel != nil)
        precondition(panel.web.navigationDelegate == nil && panel.web.uiDelegate == nil)
        precondition(discord.storeID != ChatService.instagram.storeID)
        browser.toggleDiscord()
        precondition(browser.direct?.chat.service == .discord)
        browser.addPrivateTab()
        precondition(browser.direct == nil)
        browser.toggleDiscord()
        precondition(browser.direct?.chat.privateOwner == browser.active.id)
        precondition(browser.direct?.web.configuration.websiteDataStore.isPersistent == false)
        browser.direct?.chat.openLink?(outside)
        precondition(browser.active.isPrivate && browser.direct == nil && browser.active.url == outside)
        browser.persist()
        precondition(!String(describing: prefs.array(forKey: "tabs")).contains("article"))
        browser.dismissPanel()
    }
    let deadline = Date().addingTimeInterval(5)
    while released != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    precondition(released == nil)
    print("PASS Discord navigation policy, profile isolation, private link handling, GPT coexistence and web view release")
}
MainActor.assumeIsolated {
    let suite = "local.jmb.navigation-order." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let browser = Browser(defaults:defaults)
    let view = WKWebView()
    browser.active.view = view
    let old = view.loadHTMLString("<title>first</title>",baseURL:nil)!
    let new = view.loadHTMLString("<title>second</title>",baseURL:nil)!
    browser.webView(view,didStartProvisionalNavigation:old)
    browser.webView(view,didStartProvisionalNavigation:new)
    browser.webView(view,didFailProvisionalNavigation:old,withError:URLError(.timedOut))
    precondition(browser.active.provisionalNavigation === new && browser.active.error == nil)
    browser.webView(view,didCommit:new)
    browser.webView(view,didFail:old,withError:URLError(.timedOut))
    precondition(browser.active.provisionalNavigation == nil && browser.active.error == nil)
    browser.webView(view,didFail:new,withError:URLError(.timedOut))
    precondition(browser.active.error != nil)
    print("PASS superseded navigation cannot replace the current search with a stale error")
}

do {
    for engine in SearchEngine.allCases {
        for query in ["오늘 서울 날씨", "C++ & Swift", "100% café?", "日本語 ⚽ #1", "a=b;c/d", "%2B", "a\u{00A0}b"] {
            let url = engine.search(query)
            let fallback = SearchEngine.alternative(for: url)!
            precondition(fallback.query == query && fallback.engine != engine)
            let components = URLComponents(url:url,resolvingAgainstBaseURL:false)!
            if engine == .google {
                precondition(components.queryItems?.contains(.init(name:"hl",value:"ko")) == true)
                precondition(components.queryItems?.contains(.init(name:"gl",value:"hk")) == true)
            }
        }
    }
    for (text, host) in [(" Example.org/news?q=a%2Bb ", "example.org"), ("localhost:8080/a", "localhost"),
                         ("LOCALHOST/a", "localhost"), ("[::1]:8080", "::1"), ("HTTP://EXAMPLE.COM/a", "example.com")] {
        precondition(BrowsingActivity.destination(text)?.host?.lowercased() == host)
    }
    for text in ["도움말", "www.example.com 알아보기", "C++ 자료", "hello", "a.b\u{2003}c"] {
        precondition(BrowsingActivity.destination(text) == SearchEngine.google.search(text))
    }
    precondition(BrowsingActivity.destination(" \n\t") == nil)
    for address in ["https://www.google.com.evil.invalid/search?q=x", "http://www.google.com/search?q=x",
                    "https://someone@www.google.com/search?q=x", "https://www.google.com:444/search?q=x",
                    "https://www.google.com/search?q=%20", "https://duckduckgo.com/path?q=x"] {
        precondition(SearchEngine.alternative(for: URL(string:address)) == nil)
    }
    precondition(SearchEngine.alternative(for:BrowsingActivity.destination("https://www.google.com/search?%71=C%2B%2B+자료"))?.query == "C++ 자료")
    print("PASS search routes, locales, reserved characters, direct addresses and fallback boundaries")
}
