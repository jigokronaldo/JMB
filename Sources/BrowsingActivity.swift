import Foundation
import WebKit

enum BrowsingActivity {
    static let type = "local.jmb.browser.view-page"

    // Add the browser product tokens that WebKit omits for embedded views.
    // WebKit still chooses the platform and form factor in the UA prefix.
    static let tabUserAgentSuffix: String = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var version = "\(os.majorVersion).\(os.minorVersion)"
        #if os(macOS)
        if let safari = Bundle(url: URL(fileURLWithPath: "/Applications/Safari.app")),
           let installed = safari.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           installed.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil {
            version = installed.split(separator: ".").prefix(2).joined(separator: ".")
        }
        #endif
        return "Version/" + version + " Safari/605.1.15 JMB"
    }()

    // A document only needs to tell the browser about its first edit. Reassert it on back/forward restoration.
    @MainActor private static let editTracker = WKUserScript(source: """
        (() => {
            const notify = () => webkit.messageHandlers.edited.postMessage(true);
            function firstEdit(event) {
                if (!event.isTrusted) return;
                removeEventListener("input", firstEdit, true);
                notify();
                addEventListener("pageshow", event => { if (event.persisted) notify(); });
            }
            addEventListener("input", firstEdit, { capture: true, passive: true });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    @MainActor static func trackEdits(in config: WKWebViewConfiguration, handler: WKScriptMessageHandler) {
        config.userContentController.add(handler, contentWorld: .defaultClient, name: "edited")
        config.userContentController.addUserScript(editTracker)
    }

    @MainActor static func configureTab(_ config: WKWebViewConfiguration) {
        let platformToken = config.applicationNameForUserAgent ?? ""
        let suffix = tabUserAgentSuffix
        if platformToken.isEmpty { config.applicationNameForUserAgent = suffix }
        else { config.applicationNameForUserAgent = platformToken + " " + suffix }
        WebPrivacy.configure(config)
    }

    static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme else { return false }
        switch scheme {
        case "http", "https": break
        default:
            let folded = scheme.lowercased()
            guard folded == "http" || folded == "https" else { return false }
        }
        return url.host(percentEncoded:true)?.isEmpty == false
    }

    static func shareable(_ url: URL?) -> URL? {
        guard let url, isWeb(url), url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func sessionPage(_ url: URL?, title: String) -> (url: URL?, title: String) {
        guard let url, isWeb(url), let host = url.host, !host.isEmpty else { return (nil, "새 탭") }
        if url.user != nil || url.password != nil {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return (nil, "새 탭") }
            parts.user = nil
            parts.password = nil
            guard let clean = shareable(parts.url) else { return (nil, "새 탭") }
            return (clean, host)
        }
        // WebKit can use the original URL as the page title.
        if title.contains("@"), let address = URL(string: title), isWeb(address),
           address.user != nil || address.password != nil { return (url, host) }
        return (url, title)
    }

    private static let addressSuffixCharacters = CharacterSet.urlPathAllowed.union(.urlQueryAllowed)
        .union(.urlFragmentAllowed).union(CharacterSet(charactersIn: "%#"))

    private static func addressURL(_ input: String) -> URL? {
        if #available(macOS 14.0, iOS 17.0, *), let exact = URL(string:input, encodingInvalidCharacters:false) { return exact }
        guard let url = URL(string:input) else { return nil }
        // Foundation may escape an existing %2B again when a pasted path or query also contains raw Unicode.
        guard input.utf8.contains(UInt8(ascii: "%")), url.absoluteString.contains("%25"),
              let scheme = input.range(of:"://"),
              let start = input[scheme.upperBound...].firstIndex(where: { "/?#".contains($0) }) else { return url }
        let suffix = String(input[start...])
        guard suffix.rangeOfCharacter(from:addressSuffixCharacters.inverted) != nil,
              let encoded = suffix.addingPercentEncoding(withAllowedCharacters:addressSuffixCharacters) else { return url }
        let repaired = encoded.replacingOccurrences(of:"%(?![0-9A-Fa-f]{2})",with:"%25",options:.regularExpression)
        return URL(string:String(input[..<start]) + repaired) ?? url
    }

    static func destination(_ text: String, using engine: SearchEngine = .google) -> URL? {
        guard let start = text.utf8.first, let end = text.utf8.last else { return nil }
        // Visible ASCII at both edges also covers the common case of a complete pasted URL.
        let cleanEdges = (33...126).contains(start) && (33...126).contains(end)
        let value = cleanEdges ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstByte = value.utf8.first else { return nil }
        // Only HTTP(S) schemes can open directly. Avoid a URL parse for every ordinary query.
        if firstByte == UInt8(ascii: "h") || firstByte == UInt8(ascii: "H"),
           let url = addressURL(value), isWeb(url) { return url }
        let bytes = value.utf8
        let startsWithL = firstByte == UInt8(ascii: "l") || firstByte == UInt8(ascii: "L")
        if bytes.contains(UInt8(ascii: ".")) || bytes.contains(UInt8(ascii: ":")) ||
            (startsWithL && value.prefix(9).lowercased() == "localhost") {
            if !value.unicodeScalars.contains(where: { $0.properties.isWhitespace }),
               let url = addressURL("https://" + value), let host = url.host,
               host.contains(".") || host.contains(":") || host.lowercased() == "localhost" { return url }
        }
        return engine.search(value)
    }

    static func configure(_ activity: NSUserActivity, url: URL) {
        activity.title = url.host ?? "JMB"
        activity.webpageURL = url
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
    }

    static func receivedURL(_ activity: NSUserActivity) -> URL? {
        activity.activityType == type ? shareable(activity.webpageURL) : nil
    }
}

@MainActor
enum CacheCare {
    private static let cleanupInterval: TimeInterval = 7 * 24 * 60 * 60
    private static var pending: Set<String> = []
    static let types = Set([WKWebsiteDataTypeDiskCache])
    private static var scheduled: Set<String> = []

    // Schedule the next cleanup from this store's previous cleanup date.
    static func use(_ store: WKWebsiteDataStore, profile: String, defaults: UserDefaults = .standard) {
        guard scheduled.insert(profile).inserted else { return }
        maintain(store, profile: profile, defaults: defaults) {
            let stamp = defaults.object(forKey: "cache-cleaned." + profile) as? Date ?? Date()
            let delay = max(1, min(cleanupInterval, stamp.addingTimeInterval(cleanupInterval).timeIntervalSinceNow))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                scheduled.remove(profile)
                use(store, profile: profile, defaults: defaults)
            }
        }
    }

    static func maintain(_ store: WKWebsiteDataStore, profile: String, defaults: UserDefaults = .standard,
                         now: Date = Date(), completion: (() -> Void)? = nil) {
        let key = "cache-cleaned." + profile
        let last = defaults.object(forKey: key) as? Date
        guard last.map({ now.timeIntervalSince($0) >= cleanupInterval || $0 > now }) ?? true,
              pending.insert(key).inserted else { completion?(); return }
        guard last != nil else {
            defaults.set(now, forKey: key); pending.remove(key); completion?(); return
        }
        store.removeData(ofTypes: types, modifiedSince: .distantPast) {
            defaults.set(now, forKey: key)
            pending.remove(key)
            completion?()
        }
    }
}
