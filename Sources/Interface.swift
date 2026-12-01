import AppKit

enum Theme {
    static let accent = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0.43, green: 0.82, blue: 0.75, alpha: 1) : NSColor(srgbRed: 0.06, green: 0.37, blue: 0.32, alpha: 1) }
    static let chrome = adaptive(.chrome)
    static let input = adaptive(.input)
    static let ink = adaptive(.ink)
    static let edge = adaptive(.edge)
    static let selectedTab = adaptive(.selectedTab)

    private static func adaptive(_ tint: BrowserTint) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(cgColor: tint.color(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))!
        }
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

class ChromeSurface: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { Theme.chrome.setFill(); dirtyRect.fill() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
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
        let radius = min(18, rect.height * 0.39)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let focused = currentEditor() != nil
        Theme.input.setFill()
        path.fill()
        (focused ? Theme.accent : Theme.edge).setStroke()
        path.lineWidth = focused ? 2 : 1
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
private final class HomeSettingsButton: NSButton {
    override var intrinsicContentSize: NSSize {
        let content = super.intrinsicContentSize
        return NSSize(width: ceil(content.width) + 24, height: max(32, ceil(content.height) + 8))
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let shape = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        Theme.input.setFill()
        shape.fill()
        Theme.edge.setStroke()
        shape.stroke()
        super.draw(dirtyRect)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class HomeScorePanel: NSView {
    private let defaults: UserDefaults
    private let navigate: (URL) -> Void
    private var expanded = false
    private let choose = NSButton()

    init(defaults: UserDefaults, navigate: @escaping (URL) -> Void) {
        self.defaults = defaults
        self.navigate = navigate
        super.init(frame: .zero)
        choose.title = "응원 팀 선택"
        choose.image = NSImage(systemSymbolName: "sportscourt", accessibilityDescription: nil)
        choose.imagePosition = .imageLeading
        choose.bezelStyle = .rounded
        choose.target = self
        choose.action = #selector(showScores)
        choose.translatesAutoresizingMaskIntoConstraints = false
        addSubview(choose)
        NSLayoutConstraint.activate([choose.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     choose.centerYAnchor.constraint(equalTo: centerYAnchor)])
        if defaults.string(forKey: FootballScores.preference) != nil { showScores() }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: expanded ? 112 : 28) }

    @objc private func showScores() {
        guard !expanded else { return }
        expanded = true
        choose.isHidden = true
        invalidateIntrinsicContentSize()
        let web = FootballScores.makeView(defaults: defaults, close: { [weak self] in self?.collapse() }, navigate: navigate)
        web.wantsLayer = true
        web.layer?.cornerRadius = 12
        web.layer?.masksToBounds = true
        fill(web, in: self)
    }

    private func collapse() {
        subviews.filter { $0 !== choose }.forEach { $0.removeFromSuperview() }
        expanded = false
        choose.isHidden = false
        invalidateIntrinsicContentSize()
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class StartPage: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        CoastArtwork.draw(in: context, size: bounds.size, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    let search = searchField("검색어 또는 웹 주소")
    let isPrivate: Bool
    init(target: Browser, action: Selector, isPrivate: Bool, defaults: UserDefaults) {
        self.isPrivate = isPrivate
        super.init(frame: .zero)
        let settings = HomeSettingsButton(title: "브라우저 설정", image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!, target: target, action: #selector(Browser.openSettings))
        settings.isBordered = false
        settings.contentTintColor = Theme.ink
        settings.imagePosition = .imageLeading
        settings.imageHugsTitle = true
        settings.alignment = .center
        settings.font = .systemFont(ofSize: 14, weight: .medium)
        settings.setContentCompressionResistancePriority(.required, for: .horizontal)
        settings.setAccessibilityIdentifier("homeSettings")
        settings.setAccessibilityLabel("브라우저 설정")
        settings.translatesAutoresizingMaskIntoConstraints = false
        addSubview(settings)
        NSLayoutConstraint.activate([
            settings.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -16),
            settings.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -12)
        ])
        let mark = Ripple()
        mark.widthAnchor.constraint(equalToConstant: 61).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 61).isActive = true
        let title = label("JMB", size: 62, weight: .bold)
        if let descriptor = title.font?.fontDescriptor.withDesign(.serif) {
            title.font = NSFont(descriptor: descriptor, size: 62)
        }
        title.textColor = Theme.ink
        let brand = stack([mark, title], spacing: 12)
        search.font = .systemFont(ofSize: 20)
        search.target = target; search.action = action
        let group = stack([brand,search], vertical: true, spacing: 20)
        if !isPrivate && target.showsFootballScores {
            let scores = HomeScorePanel(defaults: defaults) { [weak target] in target?.navigate($0) }
            group.addArrangedSubview(scores)
            group.setCustomSpacing(10, after: search)
            scores.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        }
        group.alignment = .centerX
        addSubview(group)
        group.translatesAutoresizingMaskIntoConstraints = false
        let preferredWidth = group.widthAnchor.constraint(equalTo: self.widthAnchor, constant: -40)
        preferredWidth.priority = .defaultLow
        NSLayoutConstraint.activate([
            group.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            group.centerYAnchor.constraint(equalTo: self.centerYAnchor, constant: -25),
            group.widthAnchor.constraint(lessThanOrEqualTo: self.widthAnchor, constant: -40),
            group.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            preferredWidth, search.widthAnchor.constraint(equalTo: group.widthAnchor),
            search.heightAnchor.constraint(equalToConstant: 58)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
final class BrowserSettingsView: ChromeSurface {
    let appearancePicker = NSPopUpButton()
    let engine = NSPopUpButton()

    init(browser: Browser) {
        super.init(frame: .zero)
        let title = label("브라우저 설정", size: 28, weight: .bold)
        title.textColor = Theme.ink
        appearancePicker.addItems(withTitles: AppearanceMode.allCases.map(\.title))
        appearancePicker.selectItem(withTitle: browser.appearanceMode.title)
        appearancePicker.setAccessibilityLabel("화면 모드")
        appearancePicker.target = browser
        appearancePicker.action = #selector(Browser.pickSettingsAppearance(_:))
        engine.addItems(withTitles: SearchEngine.allCases.map(\.rawValue))
        engine.selectItem(withTitle: browser.searchEngine.rawValue)
        engine.setAccessibilityLabel("검색 엔진")
        engine.target = browser
        engine.action = #selector(Browser.pickSettingsEngine(_:))
        let footballSwitch = NSSwitch()
        footballSwitch.state = browser.showsFootballScores ? .on : .off
        footballSwitch.setAccessibilityLabel("홈에 축구 점수 표시")
        footballSwitch.target = browser
        footballSwitch.action = #selector(Browser.toggleFootballScores(_:))
        let passkeys = NSButton(title: "JMB 패스키 사용 설정", target: browser, action: #selector(Browser.enablePasskeys))
        let provider = NSButton(title: "패스키 제공자 설정", target: browser, action: #selector(Browser.configurePasskeys))
        let grid = NSGridView(views: [
            [label("화면 모드", size: 14), appearancePicker],
            [label("검색 엔진", size: 14), engine],
            [label("홈에 축구 점수 표시", size: 14), footballSwitch],
            [label("패스키", size: 14), passkeys],
            [NSGridCell.emptyContentView, provider]
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 18
        grid.xPlacement = .leading
        let form = stack([title, grid], vertical: true, spacing: 22)
        addSubview(form)
        form.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            form.centerXAnchor.constraint(equalTo: centerXAnchor),
            form.topAnchor.constraint(equalTo: topAnchor, constant: 32)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
