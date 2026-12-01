import AppKit

@MainActor
final class TabStripItem: NSView {
    static let stripHeight: CGFloat = 38
    private static let titleInset: CGFloat = 8
    private static let closeWidth: CGFloat = 24
    private static let trailingInset: CGFloat = 1
    let tabID: UUID
    let titleButton: NSButton
    let closeButton: NSButton
    private(set) var preferredWidth: CGFloat = 80
    private var selected = false
    private var displayedTitle: String?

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
            addSubview(button)
        }
        titleButton.setButtonType(.toggle)
        titleButton.alignment = .left
        titleButton.cell?.lineBreakMode = .byTruncatingTail
        closeButton.controlSize = .small
        closeButton.image = closeButton.image?.withSymbolConfiguration(.init(pointSize:11,weight:.semibold))
        closeButton.contentTintColor = .labelColor
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let closeX = bounds.maxX - Self.trailingInset - Self.closeWidth
        closeButton.frame = NSRect(x: closeX, y: bounds.minY, width: Self.closeWidth, height: bounds.height)
        titleButton.frame = NSRect(x: Self.titleInset, y: bounds.minY, width: max(0, closeX - Self.titleInset), height: bounds.height)
    }

    func update(title: String, selected: Bool) {
        // AppKit toggles the title button before dispatching its selection action.
        let state: NSControl.StateValue = selected ? .on : .off
        if titleButton.state != state { titleButton.state = state }
        guard displayedTitle != title || self.selected != selected else { return }
        displayedTitle = title
        self.selected = selected
        titleButton.title = title
        titleButton.toolTip = title
        titleButton.font = .systemFont(ofSize:13,weight:selected ? .semibold : .regular)
        titleButton.setAccessibilityLabel(title)
        closeButton.toolTip = title + " 탭 닫기"
        closeButton.setAccessibilityLabel(title + " 탭 닫기")
        let width = Self.titleInset + ceil(titleButton.intrinsicContentSize.width) + Self.closeWidth + Self.trailingInset
        preferredWidth = min(192, max(80, width))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        if selected {
            let shape = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
            Theme.selectedTab.setFill()
            shape.fill()
            Theme.edge.setStroke()
            shape.lineWidth = 1
            shape.stroke()
            let indicator = NSRect(x: rect.minX + 9, y: rect.maxY - 3.5, width: min(33, rect.width / 3), height: 2.5)
            Theme.accent.setFill()
            NSBezierPath(roundedRect: indicator, xRadius: 1.25, yRadius: 1.25).fill()
        } else {
            Theme.edge.withAlphaComponent(0.7).setFill()
            NSRect(x: rect.maxX-0.5, y: rect.midY-7, width: 1, height: 14).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
