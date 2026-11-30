import SwiftUI
import Security
import WebKit

enum RelaySettings {
    private static let key = "mobileRelayEndpoint"
    static var address: String { UserDefaults.standard.string(forKey: key) ?? "" }
    private static func query(_ endpoint: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.jmb.mobile.relay", kSecAttrAccount as String: endpoint]
    }
    static func token(for endpoint: String) -> String {
        var request = query(endpoint)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func save(_ endpoint: URL, token: String) throws {
        let name = endpoint.absoluteString
        let match = query(name)
        let fields: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(match as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(match.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BrowserError("인증 토큰을 키체인에 저장할 수 없어요.") }
        let old = address
        UserDefaults.standard.set(name, forKey: key)
        if !old.isEmpty && old != name { SecItemDelete(query(old) as CFDictionary) }
    }
}

struct RelayForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = RelaySettings.address
    @State private var token = ""
    @State private var notice = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("개인 GPT 중계 서버") {
                    TextField("https://example.com/ask", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("중계 인증 토큰", text: $token)
                }
                if !notice.isEmpty { Text(notice) }
                Button("저장") {
                    guard let endpoint = RelayClient.endpoint(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        notice = "HTTPS 주소를 입력해 주세요."; return
                    }
                    let value = token.isEmpty ? RelaySettings.token(for: endpoint.absoluteString) : token
                    guard !value.isEmpty else { notice = "이 서버의 인증 토큰을 입력해 주세요."; return }
                    do { try RelaySettings.save(endpoint, token: value); dismiss() }
                    catch { notice = error.localizedDescription }
                }
            }
            .navigationTitle("GPT 연결")
            .toolbar { Button("닫기") { dismiss() } }
        }
    }
}

@MainActor
final class Question: ObservableObject {
    @Published var draft = ""
    @Published var output = ""
    @Published var running = false
    @Published var includeScreen = true
    private let client = RelayClient()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    func stop() {
        generation = UUID()
        task?.cancel(); task = nil; client.cancel(); running = false
    }

    func clear() {
        stop()
        draft = ""
        output = ""
    }

    func ask(in browser: MobileBrowser) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !running else { return }
        guard let endpoint = RelayClient.endpoint(RelaySettings.address) else {
            output = "연결 설정에서 개인 중계 서버를 지정해 주세요."; return
        }
        let token = RelaySettings.token(for: endpoint.absoluteString)
        guard !token.isEmpty else { output = "연결 설정에서 인증 토큰을 입력해 주세요."; return }
        let tab = browser.active, capture = includeScreen, id = UUID()
        generation = id; output = ""; running = true
        task = Task {
            do {
                var body = ["question": String(prompt.unicodeScalars.prefix(4000))]
                if capture {
                    body["screen_jpeg"] = try await tab.screen()
                    guard browser.active === tab else { throw BrowserError("탭이 바뀌었어요. 다시 보내 주세요.") }
                    body["page_title"] = String(tab.title.unicodeScalars.prefix(240))
                    body["page_site"] = tab.url?.host
                }
                try Task.checkCancellation()
                try await client.send(url: endpoint, token: token, input: JSONEncoder().encode(body), hasImage: capture) { text in
                    if self.generation == id { self.output += text }
                }
            } catch { if generation == id { output = error.localizedDescription } }
            if generation == id { running = false; task = nil }
        }
    }
}

struct AssistantPane: View {
    @ObservedObject var question: Question
    @ObservedObject var browser: MobileBrowser
    @ObservedObject var tab: MobileTab
    @State private var settings = false
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GPT").font(.headline)
                Spacer()
                Button { settings = true } label: { Image(systemName: "gearshape").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("GPT 연결 설정")
                Button(action: close) { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("GPT 닫기")
            }
            Toggle("현재 탭 화면 첨부", isOn: $question.includeScreen).disabled(question.running)
            if question.includeScreen { Text(tab.url?.host ?? "웹페이지를 열어 주세요").font(.caption).foregroundStyle(.secondary) }
            ScrollView { Text(question.output).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                TextField("질문", text: $question.draft, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
                Button(question.running ? "중지" : "보내기") {
                    if question.running { question.stop() } else { question.ask(in: browser) }
                }.disabled(!question.running && question.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding().sheet(isPresented: $settings) { RelayForm() }
    }
}

struct DirectWeb: UIViewRepresentable {
    var open: (URL) -> Void
    func makeCoordinator() -> Delegate { Delegate(open: open) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        WebPrivacy.configure(config)
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "7F797157-CC8C-49FB-B92B-B83F3AE394BE")!)
        CacheCare.use(config.websiteDataStore, profile: "instagram")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator; view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: URL(string: "https://www.instagram.com/direct/inbox/")!))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: Delegate) {
        view.navigationDelegate = nil; view.uiDelegate = nil; view.stopLoading()
    }
    @MainActor final class Delegate: NSObject, WKNavigationDelegate, WKUIDelegate {
        let open: (URL) -> Void
        init(open: @escaping (URL) -> Void) { self.open = open }
        func allowed(_ url: URL) -> Bool {
            guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
            return ["instagram.com","facebook.com","meta.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame != false, let url = action.request.url, !allowed(url) else { TrackerRules.allowLoad(webView, decision: decisionHandler); return }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated && BrowsingActivity.isWeb(url) { open(url) }
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, allowed(url) { webView.load(action.request) }
            return nil
        }
    }
}
