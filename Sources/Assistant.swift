import AppKit

@MainActor
final class AnswerService {
    private var process: Process?
    private let relay = RelayClient()
    private let environment = ProcessInfo.processInfo.environment
    var isRelay: Bool { environment["JMB_RELAY_URL"] != nil }

    func cancel() {
        relay.cancel()
        if let p = process, p.isRunning {
            p.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
    }

    func answer(question: String, attachment: PageAttachment?, onText: (String) -> Void) async throws {
        var payload = ["question": question]
        if let attachment {
            payload["page_site"] = attachment.site
            payload["page_title"] = attachment.title
            payload["page_excerpt"] = attachment.excerpt
        }
        if let endpoint = environment["JMB_RELAY_URL"] {
            guard let url = RelayClient.endpoint(endpoint),
                  let token = environment["JMB_RELAY_TOKEN"], !token.isEmpty else {
                throw BrowserError("중계 서버의 HTTPS 주소와 인증 토큰을 확인해 주세요.")
            }
            payload["screen_jpeg"] = attachment?.jpeg?.base64EncodedString()
            try await relay.send(url: url, token: token, input: JSONSerialization.data(withJSONObject: payload),
                                 hasImage: attachment?.jpeg != nil, onText: onText)
        } else {
            try await local(input:JSONSerialization.data(withJSONObject:payload), jpeg:attachment?.jpeg, onText:onText)
        }
    }

    private func local(input: Data, jpeg: Data?, onText: (String) -> Void) async throws {
        let paths = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex"]
        guard let executable = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw BrowserError("Codex를 설치하고 ChatGPT로 로그인하거나 API 중계 서버를 설정해 주세요.")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("jmb-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let instructions = try String(contentsOf: Bundle.main.url(forResource: "Assistant", withExtension: "txt")!, encoding: .utf8)
        let encoded = String(decoding: try JSONEncoder().encode(instructions), as: UTF8.self)
        let p = Process()
        let output = Pipe(), incoming = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.currentDirectoryURL = temp
        var args = ["--no-daemon","exec","--ignore-user-config","--ignore-rules","--ephemeral","--skip-git-repo-check","-s","read-only","--json","-C",temp.path]
        for flag in ["shell_tool","unified_exec","plugins","apps","multi_agent","hooks","browser_use","computer_use","image_generation","view_image","skill_search","in_app_browser","code_mode_host","daemon_auto_start"] {
            args += ["--disable", flag]
        }
        if let jpeg {
            let file = temp.appendingPathComponent("viewport.jpg")
            try jpeg.write(to:file,options:.atomic)
            args += ["--image",file.path]
        }
        args += ["--enable","skip_host_skill_discovery","-c","web_search=\"disabled\"","-c","model_reasoning_effort=\"low\"","-c","project_doc_max_bytes=0","-c","include_environment_context=false","-c","developer_instructions=" + encoded,"-"]
        p.arguments = args
        let keys = ["HOME","USER","LOGNAME","TMPDIR","LANG","LC_ALL","PATH"]
        p.environment = environment.filter { keys.contains($0.key) }
        p.standardInput = incoming; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        try p.run()
        process = p
        defer { if process === p { process = nil } }
        DispatchQueue.global(qos: .userInitiated).async {
            try? incoming.fileHandleForWriting.write(contentsOf: input)
            try? incoming.fileHandleForWriting.close()
        }
        var received = false, completed = false
        var failure: String?
        for try await line in output.fileHandleForReading.bytes.lines {
            try Task.checkCancellation()
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            switch json["type"] as? String {
            case "item.completed":
                if let item = json["item"] as? [String: Any], item["type"] as? String == "agent_message", let text = item["text"] as? String {
                    onText(text); received = true
                }
            case "turn.completed": completed = true
            case "turn.failed", "error":
                failure = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String
            default: break
            }
        }
        try Task.checkCancellation()
        guard received && completed else { throw BrowserError(failure ?? "응답을 받지 못했습니다. Codex 로그인 상태와 네트워크를 확인해 주세요.") }
    }


}

private final class PromptEditor: NSTextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
}

private final class PromptCell: NSTextFieldCell {
    private var editor: PromptEditor?

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        if let editor { return editor }
        let editor = PromptEditor(frame: .zero)
        editor.isFieldEditor = true
        editor.allowsUndo = true
        self.editor = editor
        return editor
    }

    func clearEditor() {
        editor?.string = ""
        editor?.undoManager?.removeAllActions()
    }
}

@MainActor
final class SidePanel: ChromeSurface {
    let service = AnswerService()
    let mode = NSSegmentedControl(labels: QuestionScope.allCases.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
    let question = NSTextField()
    let result = NSTextView()
    let status = label("", size: 11)
    let send = NSButton(title: "보내기", target: nil, action: nil)
    let sourceLabel = label("",size:11)
    var source: TabSource? {
        didSet {
            if oldValue?.privateOwner != source?.privateOwner { clearConversation() }
            if source != oldValue { updateSourceLabel() }
        }
    }
    var context: (QuestionScope, TabSource?) async throws -> PageAttachment? = { _,_ in nil }
    private var scope: QuestionScope { QuestionScope(rawValue:mode.selectedSegment) ?? .screen }
    var detach: (() -> Void)?
    var dismiss: (() -> Void)?
    private var operation: Task<Void,Never>?
    private var watchdog: Task<Void,Never>?
    private var generation = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let title = label("GPT 사이드카", size: 19, weight: .semibold)
        title.textColor = Theme.ink
        let spacer = NSView()
        let header = stack([title,spacer,button("macwindow.on.rectangle","창 분리 또는 다시 붙이기",self,#selector(pop)),button("xmark","사이드카 닫기",self,#selector(closePanel))])
        mode.selectedSegmentBezelColor = Theme.accent
        mode.selectedSegment = 0
        mode.target = self; mode.action = #selector(modeChanged)
        let cell = PromptCell(textCell: "")
        cell.isEditable = true; cell.isSelectable = true; cell.isBezeled = true
        question.cell = cell
        question.font = .systemFont(ofSize: 14); question.controlSize = .large
        question.target = self; question.action = #selector(submit)
        send.bezelColor = Theme.accent
        send.bezelStyle = .rounded; send.target = self; send.action = #selector(submit)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        result.isEditable = false; result.isSelectable = true; result.drawsBackground = false
        result.font = .systemFont(ofSize: 14); result.textContainerInset = .init(width: 3, height: 10)
        result.autoresizingMask = [.width]; result.isVerticallyResizable = true; result.isHorizontallyResizable = false
        result.textContainer?.widthTracksTextView = true; result.setAccessibilityLabel("GPT 답변")
        scroll.documentView = result
        let row = stack([question,send], spacing: 5)
        question.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.textColor = .secondaryLabelColor
        sourceLabel.textColor = .secondaryLabelColor
        sourceLabel.lineBreakMode = .byTruncatingMiddle
        sourceLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        mode.controlSize = .small
        let wrap = stack([header,mode,sourceLabel,line(),scroll,status,row],vertical:true,spacing:10)
        fill(wrap,in:self,margin:14)
        for v in wrap.arrangedSubviews { v.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true }
        modeChanged()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func pop() { detach?() }
    @objc func closePanel() { dismiss?() }
    private func updateSourceLabel() {
        let name = source?.label ?? "새 탭"
        switch scope {
        case .screen: sourceLabel.stringValue = "보낼 화면 · " + name
        case .selection: sourceLabel.stringValue = "보낼 선택 영역 · " + name
        case .summary: sourceLabel.stringValue = "요약할 페이지 · " + name
        case .questionOnly: sourceLabel.stringValue = "페이지 첨부 없이 질문"
        }
        sourceLabel.toolTip = sourceLabel.stringValue
    }
    @objc func modeChanged() {
        updateSourceLabel()
        switch scope {
        case .screen: question.placeholderString = "지금 보이는 화면에 대해 질문"
        case .selection: question.placeholderString = "선택한 글에 대한 질문 (선택)"
        case .summary: question.placeholderString = "요약할 때 강조할 점 (선택)"
        case .questionOnly: question.placeholderString = "무엇이 궁금한가요?"
        }
        status.stringValue = scope == .screen ? "보내면 현재 탭의 보이는 영역을 첨부합니다." : (service.isRelay ? "API 중계" : "Codex 연결")
    }
    func cancel() {
        generation = UUID(); watchdog?.cancel(); watchdog = nil
        operation?.cancel(); service.cancel(); operation = nil
        send.title = "보내기"; mode.isEnabled = true; question.isEnabled = true
    }
    func clearConversation() {
        cancel()
        question.abortEditing()
        (question.cell as? PromptCell)?.clearEditor()
        question.stringValue = ""
        result.string = ""
        modeChanged()
    }
    @objc func submit() {
        if operation != nil { cancel(); status.stringValue = "중지했습니다."; return }
        let requestedScope = scope
        let requestedSource = source
        var prompt = question.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty {
            switch requestedScope {
            case .screen, .questionOnly: window?.makeFirstResponder(question); return
            case .selection: prompt = "선택한 내용을 쉽게 설명해 줘."
            case .summary: prompt = "이 페이지의 핵심을 한국어로 요약해 줘."
            }
        }
        let id = UUID(); generation = id
        send.title = "중지"; mode.isEnabled = false; question.isEnabled = false
        status.stringValue = "답변을 기다리는 중…"; result.string = ""
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard !Task.isCancelled, let self, self.generation == id else { return }
            self.cancel(); self.status.stringValue = "요청 시간이 초과되었습니다. 다시 시도해 주세요."
        }
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let attachment = try await self.context(requestedScope,requestedSource)
                try Task.checkCancellation()
                try await self.service.answer(question: String(prompt.unicodeScalars.prefix(4000)), attachment: attachment) { part in
                    guard self.generation == id else { return }
                    self.result.textStorage?.append(NSAttributedString(string: part, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor]))
                }
                if self.generation == id { self.status.stringValue = attachment.map { "답변 완료 · " + $0.site } ?? "답변 완료" }
            } catch {
                if self.generation == id { self.status.stringValue = "요청을 마치지 못했습니다."; self.result.string = error.localizedDescription }
            }
            if self.generation == id {
                self.watchdog?.cancel(); self.watchdog = nil; self.operation = nil
                self.send.title = "보내기"; self.mode.isEnabled = true; self.question.isEnabled = true
            }
        }
    }
}
