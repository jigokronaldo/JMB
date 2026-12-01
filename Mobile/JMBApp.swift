import SwiftUI
import WebKit

private extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@main
struct JMBApp: App {
    var body: some Scene { WindowGroup { BrowserWindow() } }
}

private enum Pane: String, Identifiable {
    case direct, discord, gpt
    var id: Self { self }
    var chatService: ChatService? {
        switch self { case .direct: return .instagram; case .discord: return .discord; case .gpt: return nil }
    }
    var defaultWidth: CGFloat {
        switch self { case .direct: return 265; case .discord: return 330; case .gpt: return 290 }
    }
    var minimumWidth: CGFloat { self == .gpt ? 260 : 230 }
}

private struct SidecarDivider: View {
    static let thickness: CGFloat = 16
    let pane: Pane
    let width: CGFloat
    let maximum: CGFloat
    let resize: (CGFloat) -> Void
    @State private var startWidth: CGFloat?

    private func setWidth(_ value: CGFloat) {
        resize(min(max(value, pane.minimumWidth), maximum))
    }

    var body: some View {
        ZStack {
            Divider()
            Capsule().fill(.secondary).frame(width: 3, height: 30)
        }
        .frame(width: Self.thickness).frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { drag in
                let start = startWidth ?? width
                startWidth = start
                setWidth(start + drag.translation.width * (pane == .gpt ? -1 : 1))
            }
            .onEnded { _ in startWidth = nil })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((pane.chatService?.title ?? "GPT") + " 너비")
        .accessibilityValue("\(Int(width.rounded()))포인트")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setWidth(width + 32)
            case .decrement: setWidth(width - 32)
            @unknown default: break
            }
        }
    }
}

private struct Surface: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct HomeCoast: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            context.withCGContext { CoastArtwork.draw(in: $0, size: size, dark: scheme == .dark) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct SearchSurface: ViewModifier {
    let focused: Bool
    var prominent = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: prominent ? 18 : 11, style: .continuous)
        content
            .padding(.horizontal, 12)
            .background(BrowserTint.input.swiftUIColor, in: shape)
            .overlay { shape.strokeBorder(focused ? BrowserTint.accent.swiftUIColor : BrowserTint.edge.swiftUIColor,
                                          lineWidth: focused ? 2 : 1).allowsHitTesting(false) }
    }
}

private struct TabButton: View {
    @ObservedObject var tab: MobileTab
    let selected: Bool
    let select: () -> Void
    let close: () -> Void
    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 0) {
            Button(action: select) {
                Text((tab.isPrivate ? "비공개 · " : "") + tab.title)
                    .font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                    .frame(minWidth: 48, maxWidth: 125, minHeight: 52).padding(.leading, 8).contentShape(Rectangle())
            }
                .accessibilityAddTraits(selected ? .isSelected : [])
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 52).contentShape(Rectangle()) }
                .accessibilityLabel(tab.title + " 탭 닫기")
        }.foregroundStyle(.primary)
            .background(selected ? BrowserTint.selectedTab.swiftUIColor : .clear, in: outline)
            .overlay {
                if selected { outline.strokeBorder(BrowserTint.edge.swiftUIColor, lineWidth: 1).allowsHitTesting(false) }
            }
            .overlay(alignment: .topLeading) {
                if selected {
                    Capsule().fill(BrowserTint.accent.swiftUIColor).frame(width: 29, height: 3)
                        .padding(.leading, 10).padding(.top, 2).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                if !selected { Rectangle().fill(BrowserTint.edge.swiftUIColor).frame(width: 1, height: 18).allowsHitTesting(false) }
            }
    }
}

private struct BrowserSettings: View {
    let isPrivate: Bool
    let navigate: (URL) -> Void
    @AppStorage(FootballScores.preference) private var favorite = ""
    @AppStorage(FootballScores.namePreference) private var favoriteName = ""
    @State private var choosing = false
    @AppStorage(FootballScores.enabledPreference) private var showsFootballScores = true
    @AppStorage("searchEngine") private var engine = SearchEngine.google.rawValue
    @AppStorage(AppearanceMode.defaultsKey) private var appearance: AppearanceMode = .system
    @State private var message = ""

    var body: some View {
        Form {
            Section {
                Picker("화면 모드", selection: $appearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("검색 엔진", selection: $engine) {
                    ForEach(SearchEngine.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                }
                HStack {
                    Text("홈에 축구 점수 표시")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { showsFootballScores.toggle() }
                        .accessibilityHidden(true)
                    Toggle("홈에 축구 점수 표시", isOn: $showsFootballScores)
                        .labelsHidden().fixedSize()
                }
            } header: { Text("브라우저 설정").font(.title.bold()).foregroundStyle(BrowserTint.ink.swiftUIColor) }
            if !isPrivate {
                Section("응원 팀") {
                    if !favorite.isEmpty {
                        Text(FootballScores.displayName(slug: favorite, savedName: favoriteName))
                    }
                    Button(choosing ? "취소" : (favorite.isEmpty ? "응원 팀 선택" : "팀 변경")) { choosing.toggle() }
                        .disabled(!showsFootballScores)
                    if choosing && showsFootballScores {
                        ScoresWebView(isPicker: true, selected: { choosing = false }, navigate: navigate)
                            .frame(height: 76).listRowInsets(EdgeInsets())
                    }
                    if !favorite.isEmpty {
                        Button("응원 해제") {
                            choosing = false
                            FootballScores.clear()
                        }
                    }
                }
            }
            Section("패스키") {
                Button("JMB 패스키 사용 설정") { Task { message = await Passkeys.requestBrowserAccess() } }
                Button("패스키 제공자 설정") { Task { message = await Passkeys.configureProvider() } }
            }
        }
        .onChange(of: showsFootballScores) { if !showsFootballScores { choosing = false } }
        .pickerStyle(.menu)
        .scrollContentBackground(.hidden).background(BrowserTint.chrome.swiftUIColor)
        .alert("패스키", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("확인") { message = "" }
        } message: { Text(message) }
    }
}

private struct ScoresWebView: UIViewRepresentable {
    var isPicker = false
    var selected: () -> Void = {}
    let navigate: (URL) -> Void
    func makeUIView(context: Context) -> WKWebView {
        FootballScores.makeView(isPicker: isPicker, selected: selected, navigate: navigate)
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct Page: View {
    @AppStorage(FootballScores.preference) private var favorite = ""
    @AppStorage(FootballScores.enabledPreference) private var showsFootballScores = true
    @ObservedObject var tab: MobileTab
    let focus: () -> Void
    let openSettings: () -> Void
    var body: some View {
        ZStack {
            if tab.isSettings { BrowserSettings(isPrivate: tab.isPrivate) { [weak tab] in tab?.visit($0) } }
            else if let web = tab.web { Surface(web: web).id(ObjectIdentifier(web)) }
            else {
                HomeCoast().overlay(alignment: .bottomTrailing) {
                    Button(action: openSettings) {
                        Label("브라우저 설정", systemImage: "gearshape")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(BrowserTint.input.swiftUIColor, in: Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(BrowserTint.ink.swiftUIColor)
                    .accessibilityIdentifier("homeSettings")
                    .padding(12)
                }
                VStack(spacing: 20) {
                    HStack(spacing: 10) {
                        Image("Wave").resizable().frame(width: 54, height: 54).accessibilityHidden(true)
                        Text("JMB").font(.system(size: 52, weight: .bold, design: .serif))
                            .foregroundStyle(BrowserTint.ink.swiftUIColor)
                    }
                    Button(action: focus) {
                        Label("주소 또는 검색어 입력", systemImage: "magnifyingglass")
                            .font(.title3).foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                            .modifier(SearchSurface(focused: false, prominent: true))
                            .contentShape(RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain)
                        .frame(maxWidth: 640)
                        .padding(.horizontal, 20)
                    if !tab.isPrivate && showsFootballScores && !favorite.isEmpty {
                        ScoresWebView { [weak tab] url in tab?.visit(url) }
                            .frame(height: 80).clipShape(RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: 640).padding(.horizontal, 20)
                            .id(tab.id.uuidString + favorite)
                    }
                }
            }
            if let error = tab.error {
                VStack(spacing: 12) {
                    Text("페이지를 열 수 없어요").font(.headline)
                    Text(error).font(.callout)
                    Button("다시 시도") { tab.reload() }.buttonStyle(.bordered)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AddressBar: View {
    @ObservedObject var tab: MobileTab
    @AppStorage("searchEngine") private var engine = SearchEngine.google.rawValue
    @Binding var edit: Bool
    @Binding var appearance: AppearanceMode
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var providerMessage = ""
    let newPrivate: () -> Void
    let toggle: (Pane) -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button { tab.web?.goBack() } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                .disabled(!tab.back).accessibilityLabel("뒤로")
            TextField("주소 또는 검색어", text: $text)
                .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).focused($focused).textFieldStyle(.plain)
                .padding(.leading, 22).frame(minHeight: 34)
                .overlay(alignment: .leading) {
                    Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
                .modifier(SearchSurface(focused: focused))
                .onSubmit {
                    if let url = BrowsingActivity.destination(text, using: SearchEngine(rawValue: engine) ?? .google) { tab.visit(url) }
                    focused = false
                }
            Menu {
                Button("새 개인정보 보호 탭", systemImage: "eye.slash") { newPrivate() }
                Button("앞으로", systemImage: "chevron.forward") { tab.web?.goForward() }.disabled(!tab.forward)
                Button("새로고침", systemImage: "arrow.clockwise") { tab.reload() }.disabled(tab.url == nil)
                if let url = BrowsingActivity.shareable(tab.url) { ShareLink(item: url) { Label("공유", systemImage: "square.and.arrow.up") } }
                Button("Instagram DM", systemImage: "bubble.left") { toggle(.direct) }
                Button("Discord", systemImage: "bubble.left.and.bubble.right") { toggle(.discord) }
                Button("JMB 패스키 사용 설정", systemImage: "person.badge.key") {
                    Task { providerMessage = await Passkeys.requestBrowserAccess() }
                }
                Button("패스키 제공자 설정", systemImage: "key") {
                    Task { providerMessage = await Passkeys.configureProvider() }
                }
                Picker("검색 엔진", selection: $engine) { ForEach(SearchEngine.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                Menu("화면 모드") {
                    Picker("화면 모드", selection: $appearance) {
                        ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.inline)
                }
            } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }.accessibilityLabel("브라우저 메뉴")
            Button { toggle(.gpt) } label: { Text("GPT").font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("GPT 사이드카")
        }.padding(.horizontal, 4).background(BrowserTint.chrome.swiftUIColor)
            .alert("패스키", isPresented: Binding(get: { !providerMessage.isEmpty }, set: { if !$0 { providerMessage = "" } })) {
                Button("확인") { providerMessage = "" }
            } message: { Text(providerMessage) }
            .onAppear { text = tab.url?.absoluteString ?? ""; focused = edit }
            .onChange(of: tab.url) { _, url in if !focused { text = url?.absoluteString ?? "" } }
            .onChange(of: edit) { _, value in focused = value }
            .onChange(of: focused) { _, value in edit = value; if !value { text = tab.url?.absoluteString ?? "" } }
    }
}

struct BrowserWindow: View {
    @StateObject private var browser = MobileBrowser()
    @AppStorage(AppearanceMode.defaultsKey) private var appearance: AppearanceMode = .system
    @Environment(\.scenePhase) private var phase
    @State private var panes: [Pane] = []
    @State private var editAddress = false
    @State private var compactPane: Pane?
    @State private var paneWidths: [Pane: CGFloat] = [:]
    @State private var sheetHeight: PresentationDetent = .medium
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        GeometryReader { geometry in
            let inline = sizeClass == .regular && geometry.size.width >= 720
            let both = geometry.size.width >= 980
            let visible = both ? panes : Array(panes.suffix(1))
            let chat = inline ? visible.first(where: { $0.chatService != nil }) : nil
            let hasGPT = inline && visible.contains(.gpt)
            let dividers = CGFloat((chat == nil ? 0 : 1) + (hasGPT ? 1 : 0))
            let budget = geometry.size.width - 300 - dividers * SidecarDivider.thickness
            let chatWidth = chat.map { min(paneWidths[$0] ?? $0.defaultWidth, budget - (hasGPT ? Pane.gpt.minimumWidth : 0)) } ?? 0
            let gptWidth = hasGPT ? min(paneWidths[.gpt] ?? Pane.gpt.defaultWidth, budget - chatWidth) : 0
            VStack(spacing: 0) {
                AddressBar(tab: browser.active, edit: $editAddress, appearance: $appearance, newPrivate: { browser.add(isPrivate: true); editAddress = true }) { pane in toggle(pane, inline: inline, both: both) }.id(browser.selected)
                Divider()
                HStack(spacing: 0) {
                    if let chat {
                        panel(chat).frame(width: chatWidth)
                        SidecarDivider(pane: chat, width: chatWidth, maximum: budget - gptWidth) { paneWidths[chat] = $0 }
                            .id(chat)
                    }
                    Page(tab: browser.active, focus: { editAddress = true }, openSettings: {
                        editAddress = false
                        browser.openSettings()
                    })
                    if hasGPT {
                        SidecarDivider(pane: .gpt, width: gptWidth, maximum: budget - chatWidth) { paneWidths[.gpt] = $0 }
                        panel(.gpt).frame(width: gptWidth)
                    }
                }
                Divider()
                HStack(spacing: 0) {
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 3) {
                                ForEach(browser.tabs) { tab in
                                    TabButton(tab: tab, selected: browser.selected == tab.id, select: {
                                        editAddress = false; browser.select(tab)
                                    }, close: { browser.close(tab) }).id(tab.id)
                                }
                            }
                        }.scrollIndicators(.hidden)
                            .onChange(of: browser.selected, initial: true) { _, id in reader.scrollTo(id, anchor: .center) }
                    }
                    Button { browser.add(); editAddress = true } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                        .keyboardShortcut("t").accessibilityLabel("새 탭 추가").accessibilityIdentifier("addTab")
                }.frame(height: 52).padding(.horizontal, 4).background(BrowserTint.chrome.swiftUIColor)
            }
            .sheet(item: $compactPane, onDismiss: { if compactPane != .gpt && !panes.contains(.gpt) { browser.closeQuestion() } }) { pane in
                panel(pane)
                    .presentationDetents([.fraction(0.32), .medium, .fraction(0.75), .large], selection: $sheetHeight)
                    .presentationDragIndicator(.visible)
                    .presentationContentInteraction(.resizes)
            }
            .onChange(of: inline) { _, wide in
                if wide, let pane = compactPane { panes = [pane]; compactPane = nil }
                else if !wide { compactPane = panes.last; panes = [] }
            }
            .onChange(of: browser.active.isPrivate ? browser.selected : nil) { _, _ in
                panes.removeAll { $0.chatService != nil }
                if compactPane?.chatService != nil { compactPane = nil }
            }
            .background {
                HStack {
                    Button("주소", action: { editAddress = true }).keyboardShortcut("l")
                    Button("탭 닫기", action: { browser.close(browser.active) }).keyboardShortcut("w")
                    Button("새로고침", action: { browser.active.reload() }).keyboardShortcut("r")
                }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .tint(BrowserTint.accent.swiftUIColor)
        .preferredColorScheme(appearance.colorScheme)
        .onOpenURL { if BrowsingActivity.isWeb($0) { browser.resume($0) } }
        .onContinueUserActivity(BrowsingActivity.type) { if let url = BrowsingActivity.receivedURL($0) { browser.resume(url) } }
        .background { ActivityPublisher(tab: browser.active) }
        .onChange(of: phase) { _, value in if value == .background { browser.save() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in browser.trim(keeping: 1) }
    }
    private func toggle(_ pane: Pane, inline: Bool, both: Bool) {
        editAddress = false
        if !inline { compactPane = pane; return }
        if !both, panes.last != pane {
            if panes.last == .gpt { browser.closeQuestion() }
            panes = [pane]; return
        }
        if panes.contains(pane) { panes.removeAll { $0 == pane }; if pane == .gpt { browser.closeQuestion() } }
        else {
            if pane.chatService != nil { panes.removeAll { $0.chatService != nil } }
            panes.append(pane)
        }
    }
    @ViewBuilder private func panel(_ pane: Pane) -> some View {
        let close = {
            if pane == .gpt { browser.closeQuestion() }
            panes.removeAll { $0 == pane }; compactPane = nil
        }
        if pane == .gpt {
            AssistantPane(question: browser.question, browser: browser, tab: browser.active, close: close)
                .id(browser.active.isPrivate ? browser.selected : nil)
        }
        else if let service = pane.chatService {
            let owner = browser.active.isPrivate ? browser.selected : nil
            ChatPane(service: service, privateOwner: owner, open: { url in
                close()
                browser.add(url, isPrivate: owner != nil)
            }, close: close)
            .id(pane)
            .id(owner)
        }
    }
}

private struct ActivityPublisher: View {
    @ObservedObject var tab: MobileTab
    var body: some View {
        Color.clear.userActivity(BrowsingActivity.type, element: tab.isPrivate ? nil : BrowsingActivity.shareable(tab.url)) { url, activity in
            BrowsingActivity.configure(activity, url: url)
        }
    }
}
