import AppKit
import WebKit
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
