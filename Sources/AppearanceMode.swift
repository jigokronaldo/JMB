import Foundation

enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    static let defaultsKey = "appearanceMode"

    var title: String {
        switch self {
        case .system: return "시스템 설정 따르기"
        case .light: return "라이트 모드"
        case .dark: return "다크 모드"
        }
    }
}
