import AppKit
import WebKit

enum QuestionScope: Int, CaseIterable {
    case screen, selection, summary, questionOnly

    var label: String {
        switch self {
        case .screen: return "현재 화면"
        case .selection: return "선택 영역"
        case .summary: return "페이지 요약"
        case .questionOnly: return "질문만"
        }
    }
}

// This identity stays in the app. The provider receives only the bounded title and site label.
struct TabSource: Equatable {
    let id: UUID
    let revision: Int
    let url: URL?
    var isPrivate = false
    var privateOwner: UUID? { isPrivate ? id : nil }
    var label: String { url?.host ?? "JMB 새 탭" }
}

struct PageAttachment {
    let site: String
    let title: String
    let excerpt: String?
    let jpeg: Data?
}

@MainActor
extension Browser {
    var tabSource: TabSource {
        TabSource(id:active.id, revision:active.documentRevision, url:active.url, isPrivate:active.isPrivate)
    }

    func attachment(for scope: QuestionScope, source: TabSource?) async throws -> PageAttachment? {
        if scope == .questionOnly { return nil }
        let changed = BrowserError("질문을 보내는 동안 탭이나 페이지가 바뀌었습니다. 현재 화면에서 다시 보내 주세요.")
        guard let source, source == tabSource else { throw changed }
        let tab = active
        guard tab.provisionalNavigation == nil, tab.error == nil, tab.view?.url == source.url else {
            throw BrowserError("페이지가 열린 뒤 다시 보내 주세요. 화면 없이 물어보려면 ‘질문만’을 선택하세요.")
        }
        let title = String(tab.title.unicodeScalars.prefix(240))
        let jpeg: Data?
        let text: String?
        if scope == .screen {
            jpeg = try await captureViewport()
            text = nil
        } else {
            jpeg = nil
            text = try await excerpt(scope.rawValue)
        }
        try Task.checkCancellation()
        guard source == tabSource, tab.provisionalNavigation == nil, tab.error == nil,
              tab.view?.url == source.url else { throw changed }
        return PageAttachment(site:source.label, title:title, excerpt:text, jpeg:jpeg)
    }

    private func captureViewport() async throws -> Data {
        window.contentView?.layoutSubtreeIfNeeded()
        let unavailable = BrowserError("현재 탭 화면을 가져오지 못했습니다. 페이지가 보이는 상태에서 다시 보내 주세요.")
        let bitmap: NSBitmapImageRep
        if let web = active.view {
            let rect = web.bounds.intersection(web.visibleRect)
            guard rect.width >= 1, rect.height >= 1 else { throw unavailable }
            let configuration = WKSnapshotConfiguration()
            configuration.rect = rect
            let pixels = max(rect.width,rect.height) * (web.window?.backingScaleFactor ?? 1)
            configuration.snapshotWidth = NSNumber(value:Double(rect.width * min(1,1440 / pixels)))
            let image = try await web.takeSnapshot(configuration:configuration)
            guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw unavailable }
            bitmap = NSBitmapImageRep(cgImage:cg)
        } else if let home = startPage, home.bounds.width > 0, home.bounds.height > 0 {
            let bounds = home.bounds
            let scale = min(home.window?.backingScaleFactor ?? 1,1440 / max(bounds.width,bounds.height))
            guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:max(1,Int(bounds.width*scale)),
                    pixelsHigh:max(1,Int(bounds.height*scale)),bitsPerSample:8,samplesPerPixel:4,
                    hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { throw unavailable }
            rep.size = bounds.size
            home.cacheDisplay(in:bounds,to:rep)
            bitmap = rep
        } else { throw unavailable }
        for quality in [0.82,0.62,0.40] {
            if let data = bitmap.representation(using:.jpeg,properties:[.compressionFactor:quality]), data.count <= 1_000_000 { return data }
        }
        throw BrowserError("화면 이미지를 준비하지 못했습니다. 선택 영역으로 다시 보내 주세요.")
    }
}
