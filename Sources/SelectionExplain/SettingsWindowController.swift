import AppKit

/// 设置窗口：API 地址 / 模型 / API Key / 权限状态 / 测试连接。
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow!
    private let urlField = NSTextField()
    private let modelField = NSTextField()
    private let keyField = NSSecureTextField()
    private let fallbackCheck = NSButton(checkboxWithTitle: "AX 读不到文字时，用 ⌘C 兜底（终端类应用除外）", target: nil, action: nil)
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let permLabel = NSTextField(labelWithString: "")
    private let permButton = NSButton(title: "去授权", target: nil, action: nil)
    private let testButton = NSButton(title: "测试连接", target: nil, action: nil)
    private let saveButton = NSButton(title: "保存", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private var permTimer: Timer?

    var onSaved: (() -> Void)?

    private let contentW: CGFloat = 460
    private let contentH: CGFloat = 340

    override init() {
        super.init()
        buildWindow()
    }

    // MARK: - Build

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: contentW, height: contentH),
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        window.title = "划词速释 · 设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self
        let cv = window.contentView!

        func r(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
            NSRect(x: x, y: contentH - top - h, width: w, height: h)
        }

        func label(_ s: String, x: CGFloat, top: CGFloat, w: CGFloat, h: CGFloat) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.frame = r(x, top, w, h)
            l.font = NSFont.systemFont(ofSize: 13)
            l.alignment = .right
            return l
        }

        func field(_ f: NSTextField, x: CGFloat, top: CGFloat, w: CGFloat, placeholder: String) {
            f.frame = r(x, top, w, 24)
            f.font = NSFont.systemFont(ofSize: 13)
            f.placeholderString = placeholder
            f.usesSingleLineMode = true
            f.isEditable = true
            f.isSelectable = true
            f.bezelStyle = .roundedBezel
        }

        cv.addSubview(label("API 地址", x: 16, top: 22, w: 76, h: 24))
        field(urlField, x: 100, top: 22, w: 344, placeholder: "https://api.deepseek.com")
        cv.addSubview(urlField)

        cv.addSubview(label("模型名称", x: 16, top: 56, w: 76, h: 24))
        field(modelField, x: 100, top: 56, w: 344, placeholder: "deepseek-chat")
        cv.addSubview(modelField)

        cv.addSubview(label("API Key", x: 16, top: 90, w: 76, h: 24))
        field(keyField, x: 100, top: 90, w: 344, placeholder: "sk-...")
        cv.addSubview(keyField)

        fallbackCheck.frame = r(20, 126, 420, 18)
        fallbackCheck.font = NSFont.systemFont(ofSize: 12)
        fallbackCheck.target = self
        fallbackCheck.action = #selector(onFallbackToggle)
        cv.addSubview(fallbackCheck)

        hintLabel.frame = r(20, 150, 420, 34)
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.stringValue = "兼容 OpenAI 格式接口：DeepSeek（默认）、豆包方舟、智谱、OpenAI 等。API Key 只保存在本机。"
        cv.addSubview(hintLabel)

        permLabel.frame = r(20, 198, 348, 18)
        permLabel.font = NSFont.systemFont(ofSize: 12)
        cv.addSubview(permLabel)

        permButton.frame = r(contentW - 20 - 64, 193, 64, 26)
        permButton.bezelStyle = .rounded
        permButton.controlSize = .small
        permButton.font = NSFont.systemFont(ofSize: 12)
        permButton.target = self
        permButton.action = #selector(onPermButton)
        cv.addSubview(permButton)

        testButton.frame = r(20, 234, 88, 28)
        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(onTest)
        cv.addSubview(testButton)

        statusLabel.frame = r(120, 239, 324, 18)
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.lineBreakMode = .byTruncatingTail
        cv.addSubview(statusLabel)

        saveButton.frame = r(contentW - 20 - 96, 284, 96, 30)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(onSave)
        cv.addSubview(saveButton)
    }

    // MARK: - Show

    func showWindow() {
        loadValues()
        refreshPermission()
        statusLabel.stringValue = ""
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        startPermTimer()
    }

    private func loadValues() {
        urlField.stringValue = AppSettings.shared.baseURL
        modelField.stringValue = AppSettings.shared.model
        keyField.stringValue = AppSettings.shared.apiKey
        fallbackCheck.state = AppSettings.shared.clipboardFallback ? .on : .off
    }

    private func startPermTimer() {
        permTimer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshPermission()
        }
        RunLoop.main.add(t, forMode: .common)
        permTimer = t
    }

    private func stopPermTimer() {
        permTimer?.invalidate()
        permTimer = nil
    }

    private func refreshPermission() {
        if AXSelectionReader.isTrusted() {
            permLabel.stringValue = "辅助功能权限：已授权 ✓"
            permLabel.textColor = .systemGreen
            permButton.isHidden = true
        } else {
            permLabel.stringValue = "辅助功能权限：未授权（必须授权才能读取选中文字）"
            permLabel.textColor = .systemOrange
            permButton.isHidden = false
        }
    }

    // MARK: - Actions

    @objc private func onPermButton() {
        AXSelectionReader.requestTrust()
        AXSelectionReader.openAccessibilitySettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshPermission()
        }
    }

    @objc private func onFallbackToggle() {
        AppSettings.shared.clipboardFallback = (fallbackCheck.state == .on)
    }

    @objc private func onSave() {
        AppSettings.shared.baseURL = urlField.stringValue
        AppSettings.shared.model = modelField.stringValue
        AppSettings.shared.apiKey = keyField.stringValue
        AppSettings.shared.clipboardFallback = (fallbackCheck.state == .on)
        statusLabel.textColor = .systemGreen
        statusLabel.stringValue = "已保存 ✓"
        onSaved?()
    }

    @objc private func onTest() {
        guard !statusLabel.stringValue.hasPrefix("正在测试") else { return }
        testButton.isEnabled = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "正在测试…"
        let cfg = LLMConfig(endpoint: AppSettings.endpoint(from: urlField.stringValue),
                            apiKey: keyField.stringValue,
                            model: modelField.stringValue)
        Task { @MainActor [weak self] in
            let result = await LLMClient.testConnection(config: cfg)
            guard let self else { return }
            self.testButton.isEnabled = true
            switch result {
            case .success(let msg):
                self.statusLabel.textColor = .systemGreen
                self.statusLabel.stringValue = "✓ \(msg)"
            case .failure(let err):
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = "✗ \(err.message)"
            }
            self.statusLabel.toolTip = self.statusLabel.stringValue
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        refreshPermission()
    }

    func windowWillClose(_ notification: Notification) {
        stopPermTimer()
    }
}
