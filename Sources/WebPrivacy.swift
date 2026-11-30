import AuthenticationServices
import Foundation
import WebKit

@MainActor
enum Passkeys {
    static func configureProvider() async -> String {
        guard #available(macOS 14, iOS 17, *) else { return "시스템 설정에서 암호 및 패스키 자동 완성을 선택해 주세요." }
        do {
            try await ASSettingsHelper.openCredentialProviderAppSettings()
            return "이전에 사용한 패스키가 들어 있는 암호 관리자를 자동 완성 제공자로 선택하세요."
        } catch { return error.localizedDescription }
    }
}

@MainActor
enum WebPrivacy {
    static func configure(_ config: WKWebViewConfiguration) {
        config.defaultWebpagePreferences.isLockdownModeEnabled = true
        config.upgradeKnownHostsToHTTPS = true
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        if #available(macOS 15.2, iOS 18.2, *) {
            config.defaultWebpagePreferences.preferredHTTPSNavigationPolicy = .userMediatedFallbackToHTTP
        }
    }
}

@MainActor
enum TrackerRules {
    private static let identifier = "JMBTrackers-v1"
    private static var compilation: Task<WKContentRuleList?, Never>?
    private static let source = #"""
    [
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?doubleclick\\.net[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?google-analytics\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?googlesyndication\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?scorecardresearch\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?hotjar\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?hotjar\\.io[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?clarity\\.ms[:/]","load-type":["third-party"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?segment\\.io[:/]","load-type":["third-party"]},"action":{"type":"block"}}
    ]
    """#

    static func compiled() async -> WKContentRuleList? {
        if let compilation { return await compilation.value }
        let task = Task { @MainActor () -> WKContentRuleList? in
            guard let store = WKContentRuleListStore.default() else { return nil }
            if let cached = try? await store.contentRuleList(forIdentifier: identifier) { return cached }
            return try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source)
        }
        compilation = task
        let result = await task.value
        if result == nil { compilation = nil }
        return result
    }

    private static let installed = NSHashTable<WKUserContentController>.weakObjects()

    static func allowLoad(_ view: WKWebView, decision: @escaping (WKNavigationActionPolicy) -> Void) {
        let controller = view.configuration.userContentController
        if installed.contains(controller) { decision(.allow); return }
        Task {
            guard let list = await compiled() else { decision(.cancel); return }
            if !installed.contains(controller) { controller.add(list); installed.add(controller) }
            decision(.allow)
        }
    }
}
