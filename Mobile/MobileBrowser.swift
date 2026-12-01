import SwiftUI
import WebKit

struct SavedTab: Codable, Equatable {
    var id = UUID()
    var url: URL?
    var title = "새 탭"

    var sanitized: SavedTab {
        let page = BrowsingActivity.sessionPage(url, title: title)
        return SavedTab(id: id, url: page.url, title: page.title)
    }
}

private struct Session: Codable {
    var tabs: [SavedTab]
    var selected: UUID
}

@MainActor
final class MobileTab: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let id: UUID
    let isPrivate: Bool
    @Published var isSettings = false
    @Published var settingsCategory: SettingsCategory?
    weak var settingsOrigin: MobileTab?
    private lazy var store: WKWebsiteDataStore = isPrivate ? .nonPersistent() : .default()
    @Published var url: URL?
    @Published var title: String
    @Published var error: String?
    @Published var back = false
    @Published var forward = false
    @Published private(set) var web: WKWebView?
    private var observation: [NSKeyValueObservation] = []
    private var interaction: Any?
    private var edited = false
    private(set) var revision = 0
    private var loading = false
    private var navigation: WKNavigation?
    var changed: (() -> Void)?
    var finishedLoading: (() -> Void)?
    var openTab: ((URL) -> Void)?

    init(_ saved: SavedTab = SavedTab(), isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        id = saved.id
        let restoredURL = saved.url.flatMap { BrowsingActivity.isWeb($0) ? $0 : nil }
        url = restoredURL
        title = restoredURL == nil ? "새 탭" : saved.title
    }

    var saved: SavedTab { SavedTab(id: id, url: url, title: title).sanitized }

    func activate() {
        guard let url, web == nil else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        BrowsingActivity.configureTab(config)
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if !isPrivate { CacheCare.use(config.websiteDataStore, profile: "browser") }
        BrowsingActivity.trackEdits(in: config, handler: self)
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = self
        view.uiDelegate = self
        web = view
        observation = [
            view.observe(\.url) { [weak self] view, _ in Task { @MainActor in self?.update(from: view) } },
            view.observe(\.title) { [weak self] view, _ in Task { @MainActor in self?.update(from: view) } },
            view.observe(\.canGoBack) { [weak self] view, _ in Task { @MainActor in self?.update(from: view) } },
            view.observe(\.canGoForward) { [weak self] view, _ in Task { @MainActor in self?.update(from: view) } }
        ]
        if let interaction {
            view.interactionState = interaction
            self.interaction = nil
            if let restored = view.url, BrowsingActivity.isWeb(restored) { return }
        }
        view.load(URLRequest(url: url))
    }

    private func update(from view: WKWebView) {
        guard view === web else { return }
        var save = false
        if let value = view.url, BrowsingActivity.isWeb(value), url != value { url = value; save = true }
        if let value = view.title, !value.isEmpty, title != value { title = value; save = true }
        if back != view.canGoBack { back = view.canGoBack }
        if forward != view.canGoForward { forward = view.canGoForward }
        if save { changed?() }
    }

    func visit(_ value: URL) {
        guard BrowsingActivity.isWeb(value) else { return }
        if isSettings { isSettings = false; settingsOrigin = nil; settingsCategory = nil }
        revision += 1
        if error != nil { error = nil }
        if url != value { url = value }
        let initialTitle = value.host ?? "웹페이지"
        if title != initialTitle { title = initialTitle }
        interaction = nil
        if let web { _ = web.load(URLRequest(url: value)) } else { activate() }
        changed?()
    }

    func reload() {
        if let url, web?.url == nil || error != nil { visit(url) }
        else { web?.reload() }
    }

    func releaseView() {
        observation.removeAll()
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "edited", contentWorld: .defaultClient)
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.stopLoading()
        web = nil
        navigation = nil
        loading = false
    }

    func sleepIfIdle(isBackground: @escaping () -> Bool) async {
        guard let view = web, !edited, !loading else { return }
        let state = await view.requestMediaPlaybackState()
        guard state == .none || state == .paused, view.cameraCaptureState == .none, view.microphoneCaptureState == .none, web === view, !edited, !loading, isBackground() else { return }
        interaction = view.interactionState
        releaseView()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.webView === web { edited = true }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation action: WKNavigation!) {
        navigation = action
        loading = true
        revision += 1
        error = nil
    }

    func webView(_ webView: WKWebView, didCommit action: WKNavigation!) {
        edited = false
        revision += 1
        update(from: webView)
    }

    func webView(_ webView: WKWebView, didFinish action: WKNavigation!) {
        if action === navigation { loading = false; navigation = nil }
        update(from: webView)
        finishedLoading?()
    }

    private func failed(_ action: WKNavigation?, _ failure: Error) {
        guard action === navigation else { return }
        loading = false
        navigation = nil
        let issue = failure as NSError
        if issue.domain == NSURLErrorDomain && issue.code == NSURLErrorCancelled { return }
        error = issue.localizedDescription
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation action: WKNavigation!, withError failure: Error) { failed(action, failure) }
    func webView(_ webView: WKWebView, didFail action: WKNavigation!, withError failure: Error) { failed(action, failure) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        revision += 1
        error = "페이지가 종료됐어요. 다시 시도해 주세요."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == true, let url = action.request.url,
           !BrowsingActivity.isWeb(url), url.absoluteString != "about:blank" { decisionHandler(.cancel); return }
        TrackerRules.allowLoad(webView, decision: decisionHandler)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, BrowsingActivity.isWeb(url) { openTab?(url) }
        return nil
    }

    func screen() async throws -> String {
        guard let view = web, !view.bounds.isEmpty, view.window != nil,
              !loading, error == nil, view.url == url else {
            throw BrowserError("웹페이지를 연 뒤 화면을 첨부해 주세요.")
        }
        let source = url, version = revision, bounds = view.bounds
        let scale = view.traitCollection.displayScale
        let config = WKSnapshotConfiguration()
        config.rect = bounds
        config.snapshotWidth = NSNumber(value: Double(bounds.width * min(1, 1440 / (max(bounds.width, bounds.height) * max(1, scale)))))
        let image = try await view.takeSnapshot(configuration: config)
        guard view === web, source == url, view.url == source, version == revision, !loading else {
            throw BrowserError("페이지가 바뀌었어요. 다시 보내 주세요.")
        }
        for quality: CGFloat in [0.8, 0.6, 0.4] {
            if let data = image.jpegData(compressionQuality: quality), data.count <= 1_000_000 { return data.base64EncodedString() }
        }
        throw BrowserError("현재 화면을 첨부할 수 없어요. 화면 첨부를 끄고 다시 보내 주세요.")
    }
}

@MainActor
final class MobileBrowser: ObservableObject {
    @Published private(set) var tabs: [MobileTab] = []
    @Published private(set) var selected: UUID
    private let defaults: UserDefaults
    private var saveTask: Task<Void, Never>?
    private var recent: [UUID] = []
    private var pendingSleep: Set<UUID> = []
    private var questionState: Question?
    private var privateQuestionOwner: UUID?
    private var includeScreen = true
    var active: MobileTab { tabs.first { $0.id == selected }! }

    var question: Question {
        if let questionState { return questionState }
        let state = Question()
        state.includeScreen = includeScreen
        questionState = state
        return state
    }

    func closeQuestion() {
        if privateQuestionOwner != nil { questionState?.clear() }
        else { questionState?.stop() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: "mobileSession").flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        var needsMigration = saved == nil && defaults.object(forKey: "mobileSession") != nil
        var restored = (saved?.tabs ?? []).map { record in
            let sanitized = record.sanitized
            if record != sanitized { needsMigration = true }
            return MobileTab(sanitized)
        }
        if let home = restored.first(where: { $0.id == saved?.selected && $0.url == nil }) ??
            restored.first(where: { $0.url == nil }) {
            selected = home.id
        } else {
            let home = MobileTab()
            restored.insert(home, at: 0)
            selected = home.id
        }
        tabs = restored
        for tab in tabs { wire(tab) }
        if needsMigration { save() }
        select(active)
    }

    private func wire(_ tab: MobileTab) {
        tab.changed = { [weak self] in self?.scheduleSave() }
        tab.finishedLoading = { [weak self] in self?.trimForActiveTab() }
        let privateMode = tab.isPrivate
        tab.openTab = { [weak self] url in self?.add(url, isPrivate: privateMode) }
    }

    func select(_ tab: MobileTab) {
        let owner = tab.isPrivate ? tab.id : nil
        if owner != privateQuestionOwner {
            if let questionState {
                includeScreen = questionState.includeScreen
                questionState.clear()
            }
            questionState = nil
            privateQuestionOwner = owner
        }
        selected = tab.id
        recent.removeAll { $0 == tab.id }
        recent.append(tab.id)
        tab.activate()
        trimForActiveTab()
        scheduleSave()
    }

    func add(_ url: URL? = nil, isPrivate: Bool = false) {
        let tab = MobileTab(SavedTab(url: url, title: url?.host ?? "새 탭"), isPrivate: isPrivate)
        wire(tab)
        tabs.append(tab)
        select(tab)
    }

    func close(_ tab: MobileTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.releaseView()
        tabs.remove(at: index)
        recent.removeAll { $0 == tab.id }
        if tabs.isEmpty { add() }
        else if selected == tab.id { select(tabs.first(where: { $0 === tab.settingsOrigin }) ?? tabs[min(index, tabs.count - 1)]) }
        else { scheduleSave() }
    }

    func resume(_ url: URL) {
        if let existing = tabs.first(where: { !$0.isPrivate && $0.url == url }) { select(existing) }
        else if !active.isPrivate && !active.isSettings && active.url == nil { active.visit(url) } else { add(url) }
    }

    func openSettings() {
        guard !active.isSettings else { return }
        let privateMode = active.isPrivate
        if let tab = tabs.first(where: { $0.isSettings && $0.isPrivate == privateMode }) {
            tab.settingsOrigin = active
            select(tab)
            return
        }
        let tab = MobileTab(isPrivate: privateMode)
        tab.isSettings = true
        tab.settingsOrigin = active
        tab.title = "브라우저 설정"
        wire(tab)
        tabs.append(tab)
        select(tab)
    }

    private func trimForActiveTab() {
        trim(keeping: active.url == nil ? 1 : 2)
    }

    func trim(keeping count: Int) {
        let loaded = tabs.filter { $0.web != nil }
        guard loaded.count > count else { return }
        let loadedIDs = Set(loaded.map(\.id))
        let warm = Set(recent.reversed().lazy.filter { loadedIDs.contains($0) }.prefix(count))
        for tab in loaded where !warm.contains(tab.id) && pendingSleep.insert(tab.id).inserted {
            let id = tab.id
            Task { [weak self, weak tab] in
                guard let self else { return }
                defer { self.pendingSleep.remove(id) }
                guard let tab else { return }
                await tab.sleepIfIdle {
                    let current = Set(self.tabs.lazy.filter { $0.web != nil }.map(\.id))
                    return current.contains(tab.id) && self.selected != tab.id &&
                        !self.recent.reversed().lazy.filter { current.contains($0) }.prefix(count).contains(tab.id)
                }
            }
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        let regular = tabs.filter { !$0.isPrivate && !$0.isSettings }
        let session = Session(tabs: regular.map(\.saved), selected: regular.first(where: { $0.id == selected })?.id ?? regular.first?.id ?? UUID())
        if let bytes = try? JSONEncoder().encode(session) { defaults.set(bytes, forKey: "mobileSession") }
    }
}
