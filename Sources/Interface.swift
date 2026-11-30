import AppKit

enum Theme {
    static let accent = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0.43, green: 0.82, blue: 0.75, alpha: 1) : NSColor(srgbRed: 0.06, green: 0.37, blue: 0.32, alpha: 1) }
    static let paper = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.115, alpha: 1) : NSColor(srgbRed: 0.974, green: 0.972, blue: 0.950, alpha: 1) }
    static let input = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.16, green: 0.18, blue: 0.18, alpha: 1)
            : NSColor(srgbRed: 0.99, green: 0.99, blue: 0.98, alpha: 1)
    }
}

extension AppearanceMode {
    var appKitAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

final class Surface: NSView {
    var color: NSColor = Theme.paper
    override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
}
func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
    let v = NSTextField(labelWithString: text)
    v.font = .systemFont(ofSize: size, weight: weight)
    return v
}
func button(_ symbol: String, _ help: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let v = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help)!, target: target, action: action)
    v.isBordered = false
    v.toolTip = help
    v.setAccessibilityLabel(help)
    v.widthAnchor.constraint(equalToConstant: 29).isActive = true
    v.heightAnchor.constraint(equalToConstant: 28).isActive = true
    return v
}
func stack(_ views: [NSView], vertical: Bool = false, spacing: CGFloat = 8) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = vertical ? .vertical : .horizontal
    s.alignment = vertical ? .leading : .centerY
    s.spacing = spacing
    return s
}
func fill(_ child: NSView, in parent: NSView, margin: CGFloat = 0) {
    parent.addSubview(child)
    child.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: margin), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -margin), child.topAnchor.constraint(equalTo: parent.topAnchor, constant: margin), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -margin)])
}
func line(vertical: Bool = false) -> NSBox {
    let b = NSBox()
    b.boxType = .separator
    (vertical ? b.widthAnchor : b.heightAnchor).constraint(equalToConstant: 1).isActive = true
    return b
}
private final class AddressSearchCell: NSSearchFieldCell {
    // Keep AppKit's bezel layout for the field editor while the view paints the capsule.
    override func draw(withFrame frame: NSRect, in view: NSView) {
        drawInterior(withFrame: frame, in: view)
    }

    override func searchTextRect(forBounds bounds: NSRect) -> NSRect {
        super.searchTextRect(forBounds: bounds.insetBy(dx: 4, dy: 0))
    }

    override func searchButtonRect(forBounds bounds: NSRect) -> NSRect {
        super.searchButtonRect(forBounds: bounds.insetBy(dx: 4, dy: 0))
    }

    override func cancelButtonRect(forBounds bounds: NSRect) -> NSRect {
        super.cancelButtonRect(forBounds: bounds.insetBy(dx: 4, dy: 0))
    }
}

private final class AddressSearchField: NSSearchField {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let radius = rect.height / 2
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let focused = currentEditor() != nil
        Theme.input.setFill()
        path.fill()
        (focused ? Theme.accent : NSColor.labelColor.withAlphaComponent(0.27)).setStroke()
        path.lineWidth = focused ? 1.5 : 1
        path.stroke()
        super.draw(dirtyRect)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        needsDisplay = true
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

func searchField(_ help: String) -> NSSearchField {
    let f = AddressSearchField()
    f.cell = AddressSearchCell(textCell: "")
    f.isEditable = true
    f.isSelectable = true
    f.placeholderString = help
    f.setAccessibilityLabel(help)
    f.controlSize = .large
    f.font = .systemFont(ofSize: 14)
    f.sendsSearchStringImmediately = false
    f.sendsWholeSearchString = true
    f.maximumRecents = 0
    f.isBezeled = true
    f.drawsBackground = false
    f.focusRingType = .none
    return f
}
final class Ripple: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let size = min(bounds.width, bounds.height)
        let transform = NSAffineTransform()
        transform.translateX(by: (bounds.width-size)/2, yBy: (bounds.height-size)/2)
        transform.scale(by: size / 64)
        transform.concat()
        Theme.accent.setStroke()
        for row in 0..<3 {
            let p = NSBezierPath()
            let y = CGFloat(15 + row * 12)
            p.move(to: .init(x: 6, y: y))
            p.curve(to: .init(x: 58, y: y+7), controlPoint1: .init(x: 24, y: y-15), controlPoint2: .init(x: 37, y: y+22))
            p.lineWidth = 4.3; p.lineCapStyle = .round; p.stroke()
        }
    }
}
final class StartPage: NSView {
    let search = searchField("검색어 또는 웹 주소")
    init(target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        let background = Surface()
        fill(background, in: self)
        let mark = Ripple()
        mark.widthAnchor.constraint(equalToConstant: 61).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 61).isActive = true
        let title = label("JMB", size: 44, weight: .semibold)
        title.textColor = Theme.accent
        search.font = .systemFont(ofSize: 20)
        search.target = target; search.action = action
        let group = stack([mark,title,search], vertical: true, spacing: 12)
        group.alignment = .centerX
        group.setCustomSpacing(25, after: title)
        background.addSubview(group)
        group.translatesAutoresizingMaskIntoConstraints = false
        let preferredWidth = group.widthAnchor.constraint(equalTo: background.widthAnchor, constant: -40)
        preferredWidth.priority = .defaultLow
        NSLayoutConstraint.activate([
            group.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            group.centerYAnchor.constraint(equalTo: background.centerYAnchor, constant: -25),
            group.widthAnchor.constraint(lessThanOrEqualTo: background.widthAnchor, constant: -40),
            group.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            preferredWidth, search.widthAnchor.constraint(equalTo: group.widthAnchor),
            search.heightAnchor.constraint(equalToConstant: 58)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
