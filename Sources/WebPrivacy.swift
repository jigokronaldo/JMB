import AuthenticationServices
import Foundation
import WebKit
#if os(macOS)
import Security
#endif

@MainActor
enum Passkeys {
    static func requestBrowserAccess() async -> String {
        let missingCapability = "이 JMB 설치본에는 웹사이트 패스키를 사용할 Apple 브라우저 권한이 없습니다. 지금은 사이트를 Safari에서 열어 패스키를 사용할 수 있습니다."
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil) as? Bool == true
        else { return missingCapability }
        #elseif targetEnvironment(simulator)
        return "브라우저 패스키 권한은 승인된 서명이 적용된 실제 기기에서 확인해 주세요."
        #elseif !JMB_BROWSER_PASSKEYS
        return missingCapability
        #endif

        #if os(macOS) || (JMB_BROWSER_PASSKEYS && !targetEnvironment(simulator))
        guard #available(macOS 13.3, iOS 17.4, *) else {
            return "이 버전에서는 사이트의 패스키 메뉴를 사용하세요. JMB의 접근 권한 확인은 macOS 13.3 또는 iOS·iPadOS 17.4부터 지원합니다."
        }
        let manager = ASAuthorizationWebBrowserPublicKeyCredentialManager()
        var state = manager.authorizationStateForPlatformCredentials
        if state == .notDetermined { state = await manager.requestAuthorizationForPublicKeyCredentials() }
        switch state {
        case .authorized: return "JMB의 패스키 접근이 허용됐습니다. 사이트의 로그인 또는 계정 보안 화면에서 패스키를 선택하세요."
        case .denied: return "JMB의 패스키 접근이 꺼져 있습니다. 시스템 설정에서 JMB의 패스키 접근 권한을 확인하세요."
        case .notDetermined: return "패스키 접근이 아직 결정되지 않았습니다. 준비되면 다시 선택하세요."
        @unknown default: return "시스템에서 패스키 접근 상태를 확인할 수 없습니다."
        }
        #endif
    }

    // Open the site's origin only. Login callbacks and one-time links can contain secrets.
    static func safariSite(_ url: URL?, isPrivate: Bool) -> URL? {
        guard !isPrivate, let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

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
