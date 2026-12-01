import SwiftUI

struct BrowserSettings: View {
    let isPrivate: Bool
    @Binding var category: SettingsCategory?
    let navigate: (URL) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(FootballScores.preference) private var favorite = ""
    @AppStorage(FootballScores.namePreference) private var favoriteName = ""
    @AppStorage(FootballScores.enabledPreference) private var showsFootballScores = true
    @AppStorage("searchEngine") private var engine = SearchEngine.google.rawValue
    @AppStorage(AppearanceMode.defaultsKey) private var appearance: AppearanceMode = .system
    @State private var choosing = false
    @State private var message = ""

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 700 && !typeSize.isAccessibilitySize {
                HStack(spacing:0) {
                    VStack(alignment:.leading, spacing:6) {
                        brand.padding(.bottom,16)
                        ForEach(SettingsCategory.allCases) { item in
                            Button { category = item } label: {
                                Label(item.rawValue,systemImage:item.symbol)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(12)
                                    .background((category ?? .general) == item ? Color.accentColor.opacity(0.15) : .clear,
                                                in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits((category ?? .general) == item ? .isSelected : [])
                        }
                        Spacer()
                    }.padding(16).frame(width:184)
                    Divider()
                    detail(category ?? .general)
                }
            } else {
                NavigationStack(path:Binding(get: { category.map { [$0] } ?? [] }, set: { category = $0.last })) {
                    ScrollView {
                        VStack(spacing:0) {
                            ForEach(SettingsCategory.allCases) { item in
                                NavigationLink(value:item) {
                                    HStack(spacing:13) {
                                        Image(systemName:item.symbol).frame(width:28).foregroundStyle(.tint)
                                        VStack(alignment:.leading, spacing:4) {
                                            Text(item.rawValue).font(.headline)
                                            Text(item.summary(isPrivate:isPrivate)).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                                    }.padding(15).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if item != SettingsCategory.allCases.last { Divider().padding(.leading,54) }
                            }
                        }.settingsPanel().padding(16)
                    }.background(BrowserTint.chrome.swiftUIColor)
                        .navigationTitle("설정").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement:.principal) { brand } }
                        .navigationDestination(for:SettingsCategory.self) { item in
                            detail(item).navigationBarTitleDisplayMode(.inline)
                                .toolbar { ToolbarItem(placement:.principal) { brand } }
                        }
                }
            }
        }
        .foregroundStyle(BrowserTint.ink.swiftUIColor)
        .background(BrowserTint.chrome.swiftUIColor)
        .onChange(of:category) { choosing = false }
        .onChange(of:showsFootballScores) { if !showsFootballScores { choosing = false } }
        .alert("패스키",isPresented:Binding(get:{!message.isEmpty},set:{if !$0 {message=""}})) {
            Button("확인") { message = "" }
        } message: { Text(message) }
    }

    private var brand: some View {
        HStack(spacing:7) {
            Image("Wave").resizable().frame(width:25,height:25).accessibilityHidden(true)
            Text("설정").font(.title3.bold())
        }
    }

    private func detail(_ item: SettingsCategory) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Text(item.rawValue).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                switch item {
                case .general:
                    group("화면 모드") {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing:8))
                        layout { ForEach(AppearanceMode.allCases,id:\.self) { mode in modeButton(mode) } }
                    }
                    group("주소창 검색") {
                        HStack {
                            Text("기본 검색 엔진")
                            Spacer()
                            Picker("기본 검색 엔진",selection:$engine) {
                                ForEach(SearchEngine.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
                            }.labelsHidden().pickerStyle(.menu)
                        }.padding(12).settingsPanel()
                    }
                case .home:
                    group("축구 점수") {
                        VStack(alignment:.leading,spacing:0) {
                            HStack {
                                Text("홈에 축구 점수 표시")
                                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                    .onTapGesture { showsFootballScores.toggle() }.accessibilityHidden(true)
                                Toggle("홈에 축구 점수 표시",isOn:$showsFootballScores).labelsHidden().fixedSize()
                            }.padding(15)
                            if !isPrivate {
                                Divider()
                                VStack(alignment:.leading,spacing:10) {
                                    Text(favorite.isEmpty ? "응원 팀" : FootballScores.displayName(slug:favorite,savedName:favoriteName)).font(.headline)
                                    HStack {
                                        Button(choosing ? "취소" : favorite.isEmpty ? "응원 팀 선택" : "팀 변경") { choosing.toggle() }
                                            .disabled(!showsFootballScores)
                                        if !favorite.isEmpty {
                                            Button("응원 해제") { choosing = false; FootballScores.clear() }
                                        }
                                    }.buttonStyle(.bordered)
                                    if choosing && showsFootballScores {
                                        ScoresWebView(isPicker:true,selected:{choosing=false},navigate:navigate)
                                            .frame(height:76)
                                    }
                                }.padding(15)
                            }
                        }.settingsPanel()
                    }
                case .security:
                    group("패스키") {
                        VStack(spacing:0) {
                            actionRow("JMB 패스키 사용 설정",icon:"person.badge.key") { Task { message = await Passkeys.requestBrowserAccess() } }
                            Divider()
                            actionRow("패스키 제공자 설정",icon:"key.horizontal") { Task { message = await Passkeys.configureProvider() } }
                        }.settingsPanel()
                    }
                }
            }.frame(maxWidth:690,alignment:.leading).padding(18).frame(maxWidth:.infinity)
        }.background(BrowserTint.chrome.swiftUIColor)
    }

    private func group<Content: View>(_ title:String, @ViewBuilder _ content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func modeButton(_ mode:AppearanceMode) -> some View {
        Button { appearance = mode } label: {
            VStack(alignment:.leading,spacing:7) {
                Canvas { context,size in context.withCGContext { mode.drawPreview(in:$0,size:size) } }
                    .frame(height:48).accessibilityHidden(true)
                HStack {
                    Text(mode.shortTitle).font(.subheadline.weight(.medium))
                    Spacer(minLength:2)
                    Image(systemName:appearance == mode ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(appearance == mode ? Color.accentColor : .secondary)
                }
            }.padding(8).settingsPanel()
                .overlay { if appearance == mode { RoundedRectangle(cornerRadius:12).strokeBorder(Color.accentColor,lineWidth:2) } }
        }.buttonStyle(.plain).accessibilityLabel(mode.title)
            .accessibilityAddTraits(appearance == mode ? .isSelected : [])
    }

    private func actionRow(_ title:String, icon:String, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:12) {
                Image(systemName:icon).foregroundStyle(.tint)
                Text(title)
                Spacer()
                Image(systemName:"chevron.forward").font(.caption).foregroundStyle(.secondary)
            }.padding(15).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private extension View {
    func settingsPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius:12)
        return background(BrowserTint.input.swiftUIColor,in:shape)
            .overlay { shape.strokeBorder(BrowserTint.edge.swiftUIColor.opacity(0.6),lineWidth:1) }
    }
}
