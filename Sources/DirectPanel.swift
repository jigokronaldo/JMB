import AppKit
import Combine
import WebKit

@MainActor
final class DirectPanel: ChromeSurface {
    let chat: ChatSidecar
    let web: WKWebView
    let status = NSTextField(wrappingLabelWithString: "")
    var dismiss: (() -> Void)?
    private var errorUpdates: AnyCancellable?

    init(service: ChatService, privateOwner: UUID?) {
        chat = ChatSidecar(service, privateOwner: privateOwner)
        web = chat.makeView()
        super.init(frame: .zero)
        let title = label(service.title, size:16, weight:.semibold)
        title.textColor = Theme.ink
        let header = stack([title, NSView(), button("tray", "받은 메시지함", self, #selector(inbox)),
                            button("arrow.clockwise", service.title + " 새로고침", self, #selector(reload)),
                            button("xmark", service.title + " 닫기", self, #selector(closePanel))], spacing:3)
        header.edgeInsets = .init(top:4,left:12,bottom:4,right:8)
        header.heightAnchor.constraint(equalToConstant:42).isActive = true
        status.textColor = .secondaryLabelColor; status.font = .systemFont(ofSize:12)
        let layout = stack([header,line(),status,web],vertical:true,spacing:0)
        fill(layout,in:self)
        for v in layout.arrangedSubviews { v.widthAnchor.constraint(equalTo:layout.widthAnchor).isActive = true }
        errorUpdates = chat.$error.sink { [weak self] message in
            self?.status.stringValue = message ?? ""
            self?.status.isHidden = message == nil
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    @objc func inbox() { chat.inbox() }
    @objc func reload() { chat.reload() }
    @objc func closePanel() { dismiss?() }
}
