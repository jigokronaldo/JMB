import AppKit
import SystemConfiguration

@MainActor
final class ProtonVPN: NSObject {
    static let appID = "ch.protonvpn.mac"
    let button = NSButton()
    var onIssue: ((String) -> Void)?
    private(set) var status: SCNetworkConnectionStatus = .invalid
    private(set) var country: String?
    private(set) var serviceID: String?
    private var connection: SCNetworkConnection?
    private var requested: SCNetworkConnectionStatus?
    private var transition: Timer?
    private var lookup: Task<Void, Never>?
    private var attemptedCountryLookup = false
    private var checkingCountry = false
    private var sawConnecting = false
    private let store = SCDynamicStoreCreate(nil, "JMB VPN" as CFString, nil, nil)

    override init() {
        super.init()
        button.bezelStyle = .rounded
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(toggle)
        refresh()
    }

    // Match the system's registered provider identifier, even when a service is renamed.
    private func protonService() -> String? {
        guard let store, let prefs = SCPreferencesCreate(nil, "JMB" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs),
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return nil }
        var candidate: String?
        for service in services where SCNetworkServiceGetEnabled(service) {
            guard let id = SCNetworkServiceGetServiceID(service) as String?,
                  let meta = SCDynamicStoreCopyValue(store, "Setup:/Network/Service/\(id)/Interface" as CFString) as? [String:Any],
                  meta["Type"] as? String == "VPN", meta["SubType"] as? String == Self.appID else { continue }
            if let c = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil),
               [.connecting, .connected, .disconnecting].contains(SCNetworkConnectionGetStatus(c)) { return id }
            if candidate == nil || id == serviceID { candidate = id }
        }
        return candidate
    }

    func refresh() {
        let id = protonService()
        if id != serviceID || connection == nil {
            if let old = connection { SCNetworkConnectionSetDispatchQueue(old, nil) }
            resetRequest()
            lookup?.cancel(); lookup = nil; attemptedCountryLookup = false; checkingCountry = false; country = nil
            serviceID = id; connection = nil
            if let id {
                var context = SCNetworkConnectionContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
                connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, { connection, _, info in
                    guard let info else { return }
                    let owner = Unmanaged<ProtonVPN>.fromOpaque(info).takeUnretainedValue()
                    MainActor.assumeIsolated {
                        if let active = owner.connection, CFEqual(connection, active) { owner.sync() }
                    }
                }, &context)
                if let connection { SCNetworkConnectionSetDispatchQueue(connection, DispatchQueue.main) }
            }
        }
        sync()
    }

    private func sync() {
        status = connection.map(SCNetworkConnectionGetStatus) ?? .invalid
        if requested == status { resetRequest() }
        if requested == .connected && status == .connecting { sawConnecting = true }
        if requested == .connected && sawConnecting && status == .disconnected {
            resetRequest()
            onIssue?("연결이 완료되기 전에 종료됐습니다. Proton VPN에서 계정과 서버 상태를 확인해 주세요.")
        }
        if status == .connected {
            if !attemptedCountryLookup { checkCountry() }
        } else {
            lookup?.cancel(); lookup = nil; country = nil; attemptedCountryLookup = false; checkingCountry = false
        }
        render()
    }

    @objc func toggle() {
        refresh()
        guard requested == nil else { return }
        guard let connection else { onIssue?("Proton VPN에서 먼저 로그인하고 Mac용 VPN 구성을 추가해 주세요."); return }
        let accepted: Bool
        switch status {
        case .connected:
            requested = .disconnected
            accepted = SCNetworkConnectionStop(connection, true)
        case .disconnected:
            requested = .connected
            accepted = SCNetworkConnectionStart(connection, nil, true)
        case .invalid:
            onIssue?("macOS가 Proton VPN 프로필을 사용할 수 없습니다.")
            return
        default: return
        }
        guard accepted else {
            resetRequest(); sync()
            onIssue?("macOS가 Proton VPN 요청을 처리하지 못했습니다. Proton VPN 앱에서 연결 설정을 확인해 주세요.")
            return
        }
        let deadline = Date().addingTimeInterval(25)
        transition = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sync()
                if let target = self.requested, Date() >= deadline {
                    let current = self.status
                    self.resetRequest()
                    if target == .connected, current == .connecting, let connection = self.connection {
                        SCNetworkConnectionStop(connection, true)
                    }
                    self.sync()
                    self.onIssue?(target == .connected ? "25초 안에 Proton VPN 연결을 확인하지 못했습니다. Wi-Fi 또는 Proton 서버 상태를 확인해 주세요." : "연결 해제를 확인하지 못했습니다. Proton VPN 상태를 확인해 주세요.")
                }
            }
        }
        sync()
    }

    private func resetRequest() {
        requested = nil; sawConnecting = false
        transition?.invalidate(); transition = nil
    }

    // A successful macOS tunnel and a verified exit country are separate observations.
    private func checkCountry() {
        attemptedCountryLookup = true; checkingCountry = true
        lookup = Task { [weak self] in
            let config = URLSessionConfiguration.ephemeral
            config.waitsForConnectivity = true
            config.timeoutIntervalForRequest = 7
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config)
            defer {
                session.finishTasksAndInvalidate()
                if !Task.isCancelled {
                    self?.checkingCountry = false
                    self?.render()
                }
            }
            do {
                try await Task.sleep(nanoseconds: 900_000_000)
                let (data, response) = try await session.data(from: URL(string:"https://api.protonvpn.ch/vpn/v1/location")!)
                guard !Task.isCancelled, let self, self.status == .connected,
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let obj = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                      let code = (obj["Country"] as? String)?.uppercased(),
                      code.utf8.count == 2, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return }
                self.country = code
                self.render()
            } catch { /* macOS still supplies the tunnel state when country lookup is unavailable. */ }
        }
    }

    private func render() {
        let text: String
        let hint: String
        let waiting = requested != nil || status == .connecting || status == .disconnecting
        if waiting {
            let stopping = requested == .disconnected || status == .disconnecting
            text = stopping ? "해제 중…" : "연결 중…"
            hint = "Mac 전체 · Proton VPN " + text
        } else if status == .connected {
            let region = country.map { Locale(identifier:"ko_KR").localizedString(forRegionCode:$0) ?? $0 }
            text = region.map { "VPN · " + $0 } ?? (checkingCountry ? "VPN · 확인 중" : "VPN · 국가 미확인")
            hint = "Mac 전체 · 터널 연결됨 · 클릭하면 해제"
        } else {
            text = "VPN"
            hint = connection == nil ? "Mac 전체 · Proton VPN 설정" : "Mac 전체 · Proton VPN 연결"
        }
        button.title = text
        button.image = NSImage(systemSymbolName: status == .connected ? "lock.shield.fill" : "lock.shield", accessibilityDescription:nil)
        button.contentTintColor = status == .connected ? Theme.accent : nil
        button.isEnabled = !waiting
        button.toolTip = hint
        button.setAccessibilityLabel(text + " · " + hint)
    }

    deinit {
        if let connection { SCNetworkConnectionSetDispatchQueue(connection, nil) }
        transition?.invalidate(); lookup?.cancel()
    }
}
