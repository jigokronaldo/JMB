import CoreGraphics
import Foundation

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "일반"
    case home = "홈 화면"
    case security = "보안 및 패스키"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .home: return "house"
        case .security: return "key"
        }
    }

    func summary(isPrivate: Bool) -> String {
        switch self {
        case .general: return "화면 모드 · 검색 엔진"
        case .home: return isPrivate ? "축구 점수 표시" : "축구 점수 · 응원 팀"
        case .security: return "브라우저 권한 · 패스키 제공자"
        }
    }
}

extension AppearanceMode {
    var shortTitle: String {
        switch self {
        case .system: return "시스템"
        case .light: return "라이트"
        case .dark: return "다크"
        }
    }

    /// Draw the actual JMB Home at thumbnail size, with day and night sharing the system preview.
    func drawPreview(in context: CGContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        guard size.width > 0, size.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 7, cornerHeight: 7, transform: nil))
        context.clip()
        func drawWindow(dark: Bool) {
            CoastArtwork.draw(in: context, size: size, dark: dark)
            context.setFillColor(BrowserTint.chrome.color(isDark: dark))
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 9))
            context.setFillColor(BrowserTint.edge.color(isDark: dark))
            for x in [4, 8, 12] { context.fillEllipse(in: CGRect(x: x, y: 3, width: 2, height: 2)) }
            context.setFillColor(BrowserTint.input.color(isDark: dark))
            let search = CGRect(x: size.width * 0.23, y: size.height * 0.46, width: size.width * 0.54, height: 6)
            context.addPath(CGPath(roundedRect: search, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
        }
        drawWindow(dark: self == .dark)
        if self == .system {
            context.clip(to: CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
            drawWindow(dark: true)
        }
    }
}
