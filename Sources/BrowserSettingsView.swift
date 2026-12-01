import AppKit
import WebKit

private final class FlippedSettingsView: NSView {
    override var isFlipped: Bool { true }
}

private final class SettingsButton: NSButton {
    enum Style { case category(SettingsCategory), appearance(AppearanceMode), action(String) }
    let style: Style
    var marked = false { didSet { if oldValue != marked { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    init(_ title: String, style: Style, target: AnyObject, action: Selector) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        setAccessibilityLabel(title)
        if case .appearance = style { setAccessibilityRole(.radioButton) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds.insetBy(dx: 1, dy: 1)
        func symbol(_ name: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor) {
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [color])) else { return }
            image.draw(in: NSRect(x:x, y:y, width:size, height:size), from:.zero, operation:.sourceOver,
                       fraction:1, respectFlipped:true, hints:nil)
        }
        var x: CGFloat = 14
        var y = b.midY - 8
        var available = b.width - 44
        var font = NSFont.systemFont(ofSize: 14, weight: .medium)
        switch style {
        case .category(let category):
            if marked || isHighlighted {
                Theme.accent.withAlphaComponent(marked ? 0.16 : 0.09).setFill()
                NSBezierPath(roundedRect:b, xRadius:10, yRadius:10).fill()
            }
            symbol(category.symbol, x:14, y:b.midY-9, size:18, color:marked ? Theme.accent : .secondaryLabelColor)
            x = 43
        case .appearance(let mode):
            let shape = NSBezierPath(roundedRect:b, xRadius:12, yRadius:12)
            Theme.input.setFill(); shape.fill()
            (marked ? Theme.accent : Theme.edge.withAlphaComponent(0.65)).setStroke()
            shape.lineWidth = marked ? 2 : 1; shape.stroke()
            let preview = b.insetBy(dx: 8, dy: 8)
            if let context = NSGraphicsContext.current?.cgContext {
                context.saveGState()
                context.translateBy(x: preview.minX, y: preview.minY)
                mode.drawPreview(in:context, size:CGSize(width:preview.width,height:48))
                context.restoreGState()
            }
            x = 11; y = b.maxY - 23
            available = b.width - 35
            font = .systemFont(ofSize:13, weight:marked ? .semibold : .regular)
            symbol(marked ? "checkmark.circle.fill" : "circle", x:b.maxX-24, y:y+1, size:15,
                   color:marked ? Theme.accent : .tertiaryLabelColor)
        case .action(let icon):
            symbol(icon, x:4, y:b.midY-9, size:18, color:Theme.accent)
            x = 34
            symbol("chevron.forward", x:b.maxX-15, y:b.midY-6, size:12, color:.secondaryLabelColor)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: NSRect(x:x,y:y,width:max(1,available),height:20),
                                 withAttributes:[.font:font,.foregroundColor:Theme.ink,.paragraphStyle:paragraph])
    }
}

@MainActor
final class BrowserSettingsView: ChromeSurface {
    let engine = NSPopUpButton()
    private let defaults: UserDefaults
    private weak var browser: Browser?
    private let scroll = NSScrollView()
    private let document = FlippedSettingsView()
    private let content = NSStackView()
    private let rail = NSStackView()
    private let compact = NSStackView()
    private let categoryPicker = NSPopUpButton()
    private let divider = NSBox()
    private var categoryButtons = [SettingsButton]()
    private var appearanceButtons = [SettingsButton]()
    private let footballSwitch = NSSwitch()
    private let teamName = label("", size: 14, weight: .medium)
    private let changeTeam = NSButton()
    private let clearTeam = NSButton()
    private let teamColumn = NSStackView()
    private var teamPicker: WKWebView?
    private var contentWidth: NSLayoutConstraint!
    private var category: SettingsCategory

    override var isFlipped: Bool { true }

    init(browser: Browser, defaults: UserDefaults) {
        self.browser = browser
        self.defaults = defaults
        category = browser.active.settingsCategory
        super.init(frame:.zero)
        rail.orientation = .vertical; rail.alignment = .leading; rail.spacing = 5
        let mark = Ripple()
        mark.widthAnchor.constraint(equalToConstant:24).isActive = true
        mark.heightAnchor.constraint(equalToConstant:24).isActive = true
        let brand = stack([mark, label("설정", size:19, weight:.semibold)], spacing:8)
        rail.addArrangedSubview(brand); rail.setCustomSpacing(24, after:brand)
        for item in SettingsCategory.allCases {
            let link = SettingsButton(item.rawValue, style:.category(item), target:self, action:#selector(pickCategory(_:)))
            rail.addArrangedSubview(link)
            link.heightAnchor.constraint(equalToConstant:40).isActive = true
            link.widthAnchor.constraint(equalTo:rail.widthAnchor).isActive = true
            categoryButtons.append(link)
        }
        categoryPicker.addItems(withTitles:SettingsCategory.allCases.map(\.rawValue))
        categoryPicker.setAccessibilityLabel("설정 카테고리")
        categoryPicker.target = self; categoryPicker.action = #selector(pickMenu)
        let smallMark = Ripple()
        smallMark.widthAnchor.constraint(equalToConstant:21).isActive = true
        smallMark.heightAnchor.constraint(equalToConstant:21).isActive = true
        compact.addArrangedSubview(stack([smallMark,label("설정",size:16,weight:.semibold)],spacing:6))
        compact.addArrangedSubview(categoryPicker); compact.spacing = 12
        divider.boxType = .separator
        [rail,compact,divider,scroll].forEach(addSubview)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.documentView = document
        content.orientation = .vertical; content.alignment = .leading; content.spacing = 12
        document.addSubview(content)
        contentWidth = content.widthAnchor.constraint(equalToConstant:500); contentWidth.isActive = true

        engine.addItems(withTitles:SearchEngine.allCases.map(\.rawValue))
        engine.selectItem(withTitle:browser.searchEngine.rawValue)
        engine.setAccessibilityLabel("기본 검색 엔진")
        engine.target = browser; engine.action = #selector(Browser.pickSettingsEngine(_:))
        footballSwitch.setAccessibilityLabel("홈에 축구 점수 표시")
        footballSwitch.target = browser; footballSwitch.action = #selector(Browser.toggleFootballScores(_:))
        changeTeam.target = self; changeTeam.action = #selector(toggleTeamPicker)
        clearTeam.title = "응원 해제"; clearTeam.target = self; clearTeam.action = #selector(removeTeam)
        for button in [changeTeam,clearTeam] { button.bezelStyle = .rounded }
        teamColumn.orientation = .vertical; teamColumn.alignment = .leading; teamColumn.spacing = 8
        teamColumn.addArrangedSubview(teamName)
        teamColumn.addArrangedSubview(stack([changeTeam,clearTeam]))
        show(category)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let wide = bounds.width >= 660
        rail.isHidden = !wide; compact.isHidden = wide
        let side: CGFloat = wide ? 174 : 0
        let top: CGFloat = wide ? 0 : 54
        if wide {
            rail.frame = NSRect(x:16,y:27,width:side-28,height:rail.fittingSize.height)
            divider.frame = NSRect(x:side,y:0,width:1,height:bounds.height)
        } else {
            compact.frame = NSRect(origin:CGPoint(x:16,y:13),size:compact.fittingSize)
            divider.frame = NSRect(x:0,y:top-1,width:bounds.width,height:1)
        }
        scroll.frame = NSRect(x:side,y:top,width:max(1,bounds.width-side),height:max(1,bounds.height-top))
        let inset: CGFloat = wide ? 34 : 16
        let width = max(1, min(690, scroll.contentSize.width-2*inset))
        if contentWidth.constant != width { contentWidth.constant = width }
        let height = ceil(content.fittingSize.height)
        let y: CGFloat = wide ? 30 : 18
        document.setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height, height+y+24)))
        content.frame = NSRect(x:(scroll.contentSize.width-width)/2,y:y,width:width,height:height)
    }

    @objc private func pickCategory(_ sender: SettingsButton) {
        if case .category(let item) = sender.style { show(item) }
    }
    @objc private func pickMenu() {
        if let title = categoryPicker.titleOfSelectedItem, let item = SettingsCategory(rawValue:title) { show(item) }
    }

    private func add(_ view:NSView, fullWidth:Bool = false, after spacing:CGFloat = 12) {
        content.addArrangedSubview(view)
        if fullWidth { view.widthAnchor.constraint(equalTo:content.widthAnchor).isActive = true }
        content.setCustomSpacing(spacing, after:view)
    }

    private func card(_ views:[NSView]) -> NSView {
        let box = NSBox()
        box.boxType = .custom; box.borderWidth = 1; box.cornerRadius = 13
        box.fillColor = Theme.input; box.borderColor = Theme.edge.withAlphaComponent(0.65)
        box.contentViewMargins = .zero
        let group = stack(views, vertical:true, spacing:10)
        fill(group,in:box.contentView!,margin:14)
        for view in views { view.widthAnchor.constraint(equalTo:group.widthAnchor).isActive = true }
        return box
    }

    private func row(_ title:String, _ control:NSView) -> NSView {
        let leading = label(title,size:14,weight:.medium)
        let spacer = NSView()
        let r = stack([leading,spacer,control],spacing:4)
        r.heightAnchor.constraint(greaterThanOrEqualToConstant:29).isActive = true
        leading.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return r
    }

    private func show(_ item:SettingsCategory) {
        dismissPicker()
        for view in content.arrangedSubviews { content.removeArrangedSubview(view); view.removeFromSuperview() }
        appearanceButtons.removeAll()
        category = item; browser?.active.settingsCategory = item
        for link in categoryButtons {
            link.marked = link.title == item.rawValue
            link.setAccessibilityValue(link.marked ? 1 : 0)
        }
        categoryPicker.selectItem(withTitle:item.rawValue)
        add(label(item.rawValue,size:30,weight:.bold),after:24)
        switch item {
        case .general:
            add(label("화면 모드",size:16,weight:.semibold),after:9)
            let choices = NSStackView()
            choices.distribution = .fillEqually; choices.spacing = 8
            for mode in AppearanceMode.allCases {
                let tile = SettingsButton(mode.shortTitle,style:.appearance(mode),target:self,action:#selector(pickAppearance(_:)))
                tile.setAccessibilityLabel(mode.title)
                choices.addArrangedSubview(tile); appearanceButtons.append(tile)
            }
            choices.heightAnchor.constraint(equalToConstant:85).isActive = true
            for tile in appearanceButtons { tile.heightAnchor.constraint(equalTo:choices.heightAnchor).isActive = true }
            add(choices,fullWidth:true,after:22)
            updateAppearance(browser?.appearanceMode ?? .system)
            add(label("주소창 검색",size:16,weight:.semibold),after:9)
            add(card([row("기본 검색 엔진",engine)]),fullWidth:true)
        case .home:
            add(label("축구 점수",size:16,weight:.semibold),after:9)
            var rows = [row("홈에 축구 점수 표시",footballSwitch)]
            if browser?.active.isPrivate == false { rows += [line(), teamColumn] }
            add(card(rows),fullWidth:true)
            updateFootball()
        case .security:
            add(label("패스키",size:16,weight:.semibold),after:9)
            if let browser {
                let enable = SettingsButton("JMB 패스키 사용 설정",style:.action("person.badge.key"),
                                            target:browser,action:#selector(Browser.enablePasskeys))
                let provider = SettingsButton("패스키 제공자 설정",style:.action("key.horizontal"),
                                              target:browser,action:#selector(Browser.configurePasskeys))
                for button in [enable,provider] { button.heightAnchor.constraint(equalToConstant:39).isActive = true }
                add(card([enable,line(),provider]),fullWidth:true)
            }
        }
        scroll.contentView.scroll(to:.zero)
        needsLayout = true
    }

    @objc private func pickAppearance(_ sender: SettingsButton) {
        if case .appearance(let mode) = sender.style { browser?.setAppearance(mode) }
    }
    func updateAppearance(_ mode:AppearanceMode) {
        for button in appearanceButtons {
            if case .appearance(let choice) = button.style { button.marked = choice == mode }
            button.setAccessibilityValue(button.marked ? 1 : 0)
        }
    }
    func updateFootball() {
        dismissPicker()
        let slug = defaults.string(forKey:FootballScores.preference) ?? ""
        let name = defaults.string(forKey:FootballScores.namePreference) ?? ""
        teamName.stringValue = slug.isEmpty ? "응원 팀" : FootballScores.displayName(slug:slug,savedName:name)
        footballSwitch.state = browser?.showsFootballScores == true ? .on : .off
        changeTeam.title = slug.isEmpty ? "응원 팀 선택" : "팀 변경"
        changeTeam.isEnabled = FootballScores.isEnabled(in:defaults)
        clearTeam.isHidden = slug.isEmpty
        needsLayout = true
    }
    @objc private func toggleTeamPicker() {
        if teamPicker != nil { updateFootball(); return }
        changeTeam.title = "취소"
        let picker = FootballScores.makeView(defaults:defaults,isPicker:true,selected:{ [weak self] in self?.updateFootball() },
                                             navigate:{ [weak browser] in browser?.navigate($0) })
        teamPicker = picker
        teamColumn.addArrangedSubview(picker)
        picker.widthAnchor.constraint(equalTo:teamColumn.widthAnchor).isActive = true
        picker.heightAnchor.constraint(equalToConstant:76).isActive = true
        needsLayout = true
    }
    @objc private func removeTeam() { FootballScores.clear(in:defaults); updateFootball() }
    private func dismissPicker() {
        guard let teamPicker else { return }
        teamColumn.removeArrangedSubview(teamPicker); teamPicker.removeFromSuperview()
        self.teamPicker = nil
    }
}
