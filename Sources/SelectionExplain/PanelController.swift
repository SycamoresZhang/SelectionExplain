import AppKit
import AVFoundation

/// 无边框、不激活 App 的浮动面板：读选区时不会让源应用失去焦点。
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 带悬停高亮的无边框按钮
final class HoverButton: NSButton {
    private var hoverArea: NSTrackingArea?
    private var hovering = false { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = hoverArea { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero,
                               options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        hoverArea = a
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if hovering && isEnabled {
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

/// 选中文字旁的小工具栏 + 解释卡片。
final class PanelController: NSObject {
    private let panel: FloatingPanel
    private let rootView = NSView()
    private let effect: NSVisualEffectView
    private let copyButton = HoverButton()
    private let speakButton = HoverButton()
    private let explainButton = HoverButton()
    private let separator = NSView()
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let synth = AVSpeechSynthesizer()
    private var keyMonitor: Any?
    private var currentTask: Task<Void, Never>?

    private var selectedText = ""
    private var anchor: SelectionAnchor = .point(.zero)
    private var topY: CGFloat = 0
    private var barWidth: CGFloat = 150
    private let barHeight: CGFloat = 30
    private let expandedWidth: CGFloat = 340
    private let minAnswerHeight: CGFloat = 44
    private let maxAnswerHeight: CGFloat = 220
    private var expanded = false
    private var answerHeight: CGFloat = 0
    private var isStreaming = false
    private var hasContent = false

    override init() {
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 30),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        super.init()
        configurePanel()
        configureViews()
        installKeyMonitor()
    }

    // MARK: - Setup

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true
        panel.contentView = rootView
        panel.isExcludedFromWindowsMenu = true

        // 圆角裁切交给外层容器；毛玻璃视图额外用圆角蒙版裁切，避免出现直角矩形描边
        rootView.wantsLayer = true
        rootView.layer?.cornerRadius = 10
        rootView.layer?.cornerCurve = .continuous
        rootView.layer?.masksToBounds = true
        rootView.layer?.borderWidth = 0.5
        rootView.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
    }

    private func configureViews() {
        rootView.addSubview(effect)
        effect.frame = rootView.bounds
        effect.autoresizingMask = [.width, .height]
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.maskImage = Self.makeRoundedMask(radius: 10)

        setupButton(copyButton, title: "复制", symbol: "doc.on.doc", action: #selector(doCopy))
        setupButton(speakButton, title: "朗读", symbol: "speaker.wave.2", action: #selector(doSpeak))
        setupButton(explainButton, title: "解释", symbol: "sparkles", action: #selector(doExplain))

        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        separator.isHidden = true
        rootView.addSubview(separator)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.isHidden = true
        rootView.addSubview(scrollView)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        scrollView.documentView = textView
    }

    private func setupButton(_ b: HoverButton, title: String, symbol: String, action: Selector) {
        b.title = title
        b.target = self
        b.action = action
        b.isBordered = false
        b.setButtonType(.momentaryChange)
        b.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        b.contentTintColor = .labelColor
        b.imagePosition = .imageLeading
        b.imageHugsTitle = true
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            b.image = img.withSymbolConfiguration(cfg)
        }
        b.toolTip = title
        rootView.addSubview(b)
    }

    /// 可拉伸的圆角蒙版（NSVisualEffectView 用它裁出圆角，避免毛玻璃直角外露）
    private static func makeRoundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 2
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, self.panel.isVisible { // Esc
                self.hide()
                return nil
            }
            return event
        }
    }

    // MARK: - Show / Hide

    func show(text: String, anchor: SelectionAnchor) {
        currentTask?.cancel()
        currentTask = nil
        isStreaming = false
        explainButton.isEnabled = true
        synth.stopSpeaking(at: .immediate)

        selectedText = text
        self.anchor = anchor
        expanded = false
        answerHeight = 0
        hasContent = false
        textView.textStorage?.setAttributedString(NSAttributedString())
        scrollView.isHidden = true
        separator.isHidden = true

        computeTopY()
        relayout()
        panel.orderFrontRegardless()
    }

    func hide() {
        if !panel.isVisible && currentTask == nil && !synth.isSpeaking { return }
        currentTask?.cancel()
        currentTask = nil
        isStreaming = false
        explainButton.isEnabled = true
        synth.stopSpeaking(at: .immediate)
        if panel.isVisible { panel.orderOut(nil) }
        expanded = false
        answerHeight = 0
    }

    // MARK: - Actions

    @objc private func doCopy() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(selectedText, forType: .string)
        hide()
    }

    @objc private func doSpeak() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
            return
        }
        let text = selectedText
        guard !text.isEmpty else { return }
        synth.stopSpeaking(at: .immediate)
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: Self.containsCJK(text) ? "zh-CN" : "en-US")
        utt.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(utt)
    }

    @objc private func doExplain() {
        guard !isStreaming else { return }
        expanded = true
        isStreaming = true
        hasContent = false
        explainButton.isEnabled = false
        scrollView.isHidden = false
        answerHeight = minAnswerHeight
        relayout()
        setMessage("正在查询…", secondary: true)
        scrollToBottom()

        let text = selectedText
        let config = AppSettings.shared.config()

        currentTask = Task { @MainActor [weak self] in
            do {
                try await LLMClient.stream(text: Self.trimmedForPrompt(text), config: config) { delta in
                    guard let self else { return }
                    if !self.hasContent {
                        self.hasContent = true
                        self.textView.textStorage?.setAttributedString(NSAttributedString())
                    }
                    self.appendText(delta)
                }
                if let self, !self.hasContent {
                    self.setMessage("（模型没有返回内容，请检查模型设置）", secondary: true)
                }
            } catch {
                if Task.isCancelled { return }
                guard let self else { return }
                let msg = (error as? LLMError)?.message ?? error.localizedDescription
                if !self.hasContent {
                    self.hasContent = true
                    self.textView.textStorage?.setAttributedString(NSAttributedString())
                    self.appendText("查询失败：\(msg)", color: .systemRed)
                } else {
                    self.appendText("\n\n（中断：\(msg)）", color: .secondaryLabelColor)
                }
            }
            guard let self else { return }
            self.isStreaming = false
            self.explainButton.isEnabled = true
            self.currentTask = nil
            if self.panel.isVisible {
                self.updateAnswerHeight()
                self.relayout()
                self.scrollToBottom()
            }
        }
    }

    /// 解释用的文字：压成一行、限制长度。
    private static func trimmedForPrompt(_ s: String) -> String {
        let flat = s.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.count <= 160 { return flat }
        return String(flat.prefix(160)) + "…"
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }

    // MARK: - Text

    private func setMessage(_ s: String, secondary: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: secondary ? NSColor.secondaryLabelColor : NSColor.labelColor
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: s, attributes: attrs))
        updateAnswerHeight()
        scrollToBottom()
    }

    private func appendText(_ s: String, color: NSColor? = nil) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: color ?? NSColor.labelColor
        ]
        textView.textStorage?.append(NSAttributedString(string: s, attributes: attrs))
        updateAnswerHeight()
        scrollToBottom()
    }

    private func measuredTextHeight() -> CGFloat {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return minAnswerHeight }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        return ceil(used + textView.textContainerInset.height * 2)
    }

    private func updateAnswerHeight() {
        guard expanded else { return }
        let h = min(max(measuredTextHeight(), minAnswerHeight), maxAnswerHeight)
        if abs(h - answerHeight) >= 1 {
            answerHeight = h
            relayout()
        }
        updateTextViewFrame()
    }

    private func updateTextViewFrame() {
        let contentW = max(120, scrollView.contentSize.width)
        let docH = max(measuredTextHeight(), scrollView.contentSize.height)
        if abs(textView.frame.width - contentW) > 0.5 || abs(textView.frame.height - docH) > 0.5 {
            textView.frame = NSRect(x: 0, y: 0, width: contentW, height: docH)
        }
    }

    private func scrollToBottom() {
        guard expanded else { return }
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let docH = max(textView.frame.height, measuredTextHeight())
        let clipH = scrollView.contentView.bounds.height
        let y = max(0, docH - clipH)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Layout

    private var anchorPoint: CGPoint {
        switch anchor {
        case .rect(let r): return CGPoint(x: r.midX, y: r.midY)
        case .point(let p): return p
        }
    }

    private func screenContaining(_ p: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func computeTopY() {
        guard let screen = screenContaining(anchorPoint) else { topY = 300; return }
        let vf = screen.visibleFrame
        switch anchor {
        case .rect(let r):
            var top = r.maxY + 8
            if top > vf.maxY - 4 { top = r.minY - 6 }
            topY = min(top, vf.maxY - 4)
        case .point(let p):
            topY = min(p.y + 14 + barHeight, vf.maxY - 4)
        }
    }

    private func originFor(width: CGFloat, height: CGFloat) -> CGPoint {
        guard let screen = screenContaining(anchorPoint) else { return CGPoint(x: 100, y: 100) }
        let vf = screen.visibleFrame
        let centerX: CGFloat
        switch anchor {
        case .rect(let r): centerX = r.midX
        case .point(let p): centerX = p.x
        }
        var x = centerX - width / 2
        x = max(vf.minX + 6, min(x, vf.maxX - 6 - width))
        var y = topY - height
        if y < vf.minY + 6 { y = vf.minY + 6 }
        if y + height > vf.maxY - 4 { y = vf.maxY - 4 - height }
        return CGPoint(x: x, y: y)
    }

    private func itemWidth(_ b: NSButton) -> CGFloat {
        max(34, ceil(b.fittingSize.width) + 14)
    }

    private func intrinsicBarWidth() -> CGFloat {
        let buttons = [copyButton, speakButton, explainButton]
        var w: CGFloat = 6 + 6
        for (i, b) in buttons.enumerated() {
            w += itemWidth(b)
            if i < buttons.count - 1 { w += 1 }
        }
        return w
    }

    private func relayout() {
        barWidth = intrinsicBarWidth()
        let width = expanded ? max(expandedWidth, barWidth) : barWidth
        let ansH: CGFloat = expanded ? answerHeight : 0
        let totalH = barHeight + ansH
        let origin = originFor(width: width, height: totalH)

        panel.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: totalH), display: true)

        let buttons = [copyButton, speakButton, explainButton]
        var x: CGFloat = 6
        for (i, b) in buttons.enumerated() {
            let w = itemWidth(b)
            b.frame = NSRect(x: x, y: totalH - barHeight + 3, width: w, height: barHeight - 6)
            x += w + (i < buttons.count - 1 ? 1 : 0)
        }

        separator.isHidden = !expanded
        scrollView.isHidden = !expanded
        if expanded {
            separator.frame = NSRect(x: 0, y: totalH - barHeight - 1, width: width, height: 1)
            scrollView.frame = NSRect(x: 0, y: 0, width: width, height: max(1, totalH - barHeight - 1))
            updateTextViewFrame()
        }
    }
}
