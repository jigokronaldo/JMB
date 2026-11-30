import AppKit

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    var browser: Browser?
    var pendingURLs = [URL]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let appearance = UserDefaults.standard.string(forKey: AppearanceMode.defaultsKey).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        NSApp.appearance = appearance.appKitAppearance
        let b = Browser(); browser = b
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title:title,action:nil,keyEquivalent:"")
            menu.addItem(item); let sub = NSMenu(title:title); item.submenu = sub; return sub
        }
        func command(_ sub: NSMenu, _ title: String, _ selector: Selector, _ key: String, _ target: AnyObject?, _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = sub.addItem(withTitle:title,action:selector,keyEquivalent:key)
            item.target = target; item.keyEquivalentModifierMask = modifiers
        }
        let app = submenu("JMB")
        command(app,"JMB 가리기",#selector(NSApplication.hide(_:)),"h",NSApp)
        command(app,"JMB 종료",#selector(NSApplication.terminate(_:)),"q",NSApp)
        let tab = submenu("탭")
        command(tab,"새 탭",#selector(Browser.addTab),"t",b)
        command(tab,"새 개인정보 보호 탭",#selector(Browser.addPrivateTab),"n",b,[.command,.shift])
        command(tab,"탭 닫기",#selector(Browser.closeTab),"w",b)
        command(tab,"다음 탭",#selector(Browser.nextTab),"\t",b,.control)
        command(tab,"이전 탭",#selector(Browser.previousTab),"\t",b,[.control,.shift])
        let edit = submenu("편집")
        for (title,action,key) in [("실행 취소","undo:","z"),("오려두기","cut:","x"),("복사","copy:","c"),("붙여넣기","paste:","v"),("모두 선택","selectAll:","a")] { command(edit,title,NSSelectorFromString(action),key,nil) }
        let display = submenu("화면")
        for mode in AppearanceMode.allCases {
            let item = display.addItem(withTitle:mode.title, action:#selector(chooseAppearance(_:)), keyEquivalent:"")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == appearance ? .on : .off
        }
        let nav = submenu("이동")
        command(nav,"주소 입력",#selector(Browser.focusAddress),"l",b)
        command(nav,"뒤로",#selector(Browser.goBack),"[",b)
        command(nav,"앞으로",#selector(Browser.goForward),"]",b)
        command(nav,"새로고침",#selector(Browser.refresh),"r",b)
        command(nav,"JMB 패스키 사용 설정",#selector(Browser.enablePasskeys),"",b)
        command(nav,"Safari에서 패스키 로그인",#selector(Browser.openPasskeySiteInSafari),"",b)
        command(nav,"패스키 제공자 설정",#selector(Browser.configurePasskeys),"",b)
        let engines = submenu("검색")
        for engine in SearchEngine.allCases {
            let item = engines.addItem(withTitle:engine.rawValue,action:#selector(Browser.chooseEngine(_:)),keyEquivalent:"")
            item.target = b
            item.state = engine == b.searchEngine ? .on : .off
        }
        let side = submenu("사이드카")
        command(side,"Instagram DM 열기 또는 닫기",#selector(Browser.toggleDirect),"i",b,[.command,.option])
        command(side,"Discord 열기 또는 닫기",#selector(Browser.toggleDiscord),"d",b,[.command,.option])
        command(side,"GPT 사이드카 열기 또는 닫기",#selector(Browser.togglePanel),"s",b,[.option,.command])
        command(side,"창 분리 또는 다시 붙이기",#selector(Browser.toggleDetach),"s",b,[.shift,.command])
        let windows = submenu("윈도우")
        command(windows,"최소화",#selector(NSWindow.performMiniaturize(_:)),"m",nil)
        command(windows,"전체 화면",#selector(NSWindow.toggleFullScreen(_:)),"f",nil,[.control,.command])
        NSApp.windowsMenu = windows; NSApp.mainMenu = menu
        b.show()
        if CommandLine.arguments.contains("--show-instagram") { b.toggleDirect() }
        if CommandLine.arguments.contains("--show-gpt") { b.togglePanel() }
        if !pendingURLs.isEmpty { openURLs(pendingURLs); pendingURLs.removeAll() }
    }
    @objc func chooseAppearance(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let mode = AppearanceMode(rawValue: raw) else { return }
        UserDefaults.standard.set(raw, forKey: AppearanceMode.defaultsKey)
        NSApp.appearance = mode.appKitAppearance
        item.menu?.items.forEach { $0.state = $0 === item ? .on : .off }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if browser == nil { pendingURLs.append(contentsOf:urls) } else { openURLs(urls) }
    }
    func application(_ application: NSApplication, continue activity: NSUserActivity,
                     restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        guard let url = BrowsingActivity.receivedURL(activity) else { return false }
        self.application(application, open: [url])
        return true
    }
    func openURLs(_ urls: [URL]) {
        guard let browser else { return }
        for url in urls where Browser.isWeb(url) { if browser.active.url != nil { browser.addTab() }; browser.navigate(url) }
        browser.show()
    }
    func applicationDidBecomeActive(_ notification: Notification) { browser?.vpn.refresh() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { browser?.dismissPanel(); browser?.persist() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Application()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
