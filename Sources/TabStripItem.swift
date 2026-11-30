import AppKit

@MainActor
final class TabStripItem: NSView {
    let tabID: UUID
    let titleButton: NSButton
    let closeButton: NSButton
    private var selected = false

    init(tab: Tab, target: Browser) {
        tabID = tab.id
        titleButton = NSButton(title:tab.title,target:target,action:#selector(Browser.selectButton(_:)))
        closeButton = NSButton(image:NSImage(systemSymbolName:"xmark",accessibilityDescription:nil)!,
                               target:target,action:#selector(Browser.closeButton(_:)))
        super.init(frame:.zero)
        let id = NSUserInterfaceItemIdentifier(tab.id.uuidString)
        for button in [titleButton,closeButton] {
            button.identifier = id
            button.isBordered = false
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
        }
        titleButton.setButtonType(.toggle)
        titleButton.alignment = .left
        titleButton.cell?.lineBreakMode = .byTruncatingTail
        closeButton.controlSize = .small
        closeButton.image = closeButton.image?.withSymbolConfiguration(.init(pointSize:10,weight:.semibold))
        closeButton.contentTintColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant:26),
            widthAnchor.constraint(greaterThanOrEqualToConstant:80),
            widthAnchor.constraint(lessThanOrEqualToConstant:192),
            titleButton.leadingAnchor.constraint(equalTo:leadingAnchor,constant:8),
            titleButton.centerYAnchor.constraint(equalTo:centerYAnchor),
            titleButton.heightAnchor.constraint(equalTo:heightAnchor),
            titleButton.trailingAnchor.constraint(equalTo:closeButton.leadingAnchor),
            closeButton.widthAnchor.constraint(equalToConstant:24),
            closeButton.heightAnchor.constraint(equalTo:heightAnchor),
            closeButton.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-1),
            closeButton.centerYAnchor.constraint(equalTo:centerYAnchor)
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(title: String, selected: Bool) {
        self.selected = selected
        titleButton.title = title
        titleButton.toolTip = title
        titleButton.font = .systemFont(ofSize:12,weight:selected ? .semibold : .regular)
        titleButton.state = selected ? .on : .off
        titleButton.setAccessibilityLabel(title)
        closeButton.toolTip = title + " 탭 닫기"
        closeButton.setAccessibilityLabel(title + " 탭 닫기")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:1),xRadius:6,yRadius:6)
        (selected ? NSColor.controlAccentColor.withAlphaComponent(0.19) : NSColor.labelColor.withAlphaComponent(0.055)).setFill()
        shape.fill()
    }
}
