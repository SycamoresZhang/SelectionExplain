import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let panelController = PanelController()
    private var settingsController: SettingsWindowController?

    private var mouseUpMonitor: Any?
    private var mouseDownMonitor: Any?
    private var scrollMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []

    private let readQueue = DispatchQueue(label: "com.sycamore.selectionexplain.read", qos: .userInteractive)
    private var pendingCheck: DispatchWorkItem?
    private var generation: Int = 0
    private var lastMouseDownPoint: CGPoint?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupMonitors()

        // 启动后把设置窗口弹出来：菜单栏应用平时没有窗口，这样用户双击打开时能立刻看到反馈
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController.hide()
    }

    /// 在访达/启动台里再次打开应用（或应用已在后台时双击）时，弹出设置窗口作为反馈
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "划词速释")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "划词速释：用鼠标选中文字后，旁边会出现小工具栏"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let trusted = AXSelectionReader.isTrusted()
        let permItem = NSMenuItem(title: trusted ? "辅助功能权限：已授权" : "辅助功能权限：未授权（点此授权）",
                                  action: #selector(onPermissionMenu),
                                  keyEquivalent: "")
        permItem.target = self
        menu.addItem(permItem)
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let helpItem = NSMenuItem(title: "使用方法…", action: #selector(showHelp), keyEquivalent: "")
        helpItem.target = self
        menu.addItem(helpItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Global monitors

    private func setupMonitors() {
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            let clickCount = event.clickCount
            DispatchQueue.main.async { self?.handleMouseUp(clickCount: clickCount) }
        }
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let isLeft = (event.type == .leftMouseDown)
            DispatchQueue.main.async {
                guard let self else { return }
                if isLeft { self.lastMouseDownPoint = NSEvent.mouseLocation }
                self.dismiss()
            }
        }
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] _ in
            DispatchQueue.main.async { self?.dismiss() }
        }

        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                 object: nil, queue: .main) { [weak self] note in
            // 切到本应用（比如点了设置窗口）时收起小工具栏；其他应用之间切换交给 mouseDown 处理
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.bundleIdentifier == Bundle.main.bundleIdentifier {
                self?.dismiss()
            }
        })
    }

    private func handleMouseUp(clickCount: Int) {
        generation += 1
        let gen = generation
        let mousePoint = NSEvent.mouseLocation
        // 这次松手是否伴随"选字动作"：双击选词，或按下到松开有明显位移（拖选）
        var looksLikeSelection = clickCount >= 2
        if let down = lastMouseDownPoint {
            let dx = mousePoint.x - down.x
            let dy = mousePoint.y - down.y
            if dx * dx + dy * dy >= 36 { looksLikeSelection = true } // ≥ 6px
        }
        lastMouseDownPoint = nil
        pendingCheck?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.checkSelection(generation: gen, mousePoint: mousePoint, blindFallback: looksLikeSelection)
        }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// 点击别处 / 滚动 / 切换应用时收起
    private func dismiss() {
        generation += 1
        pendingCheck?.cancel()
        pendingCheck = nil
        panelController.hide()
    }

    private func checkSelection(generation gen: Int, mousePoint: CGPoint, blindFallback: Bool) {
        let allowFallback = AppSettings.shared.clipboardFallback
        readQueue.async { [weak self] in
            let result = AXSelectionReader.readCurrentSelection(allowClipboardFallback: allowFallback,
                                                                allowBlindFallback: blindFallback,
                                                                mousePoint: mousePoint)
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                if let result, !result.text.isEmpty {
                    self.panelController.show(text: result.text, anchor: result.anchor)
                }
            }
        }
    }

    // MARK: - Menu actions

    @objc private func onPermissionMenu() {
        if !AXSelectionReader.isTrusted() {
            AXSelectionReader.requestTrust()
            AXSelectionReader.openAccessibilitySettings()
        }
        openSettings()
    }

    @objc private func openSettings() {
        if settingsController == nil {
            let c = SettingsWindowController()
            c.onSaved = { [weak self] in
                self?.dismiss()
            }
            settingsController = c
        }
        settingsController?.showWindow()
    }

    @objc private func showHelp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "划词速释 · 使用方法"
        alert.informativeText = """
        1. 在「设置」里点「去授权」，到 系统设置 → 隐私与安全性 → 辅助功能 里勾选「SelectionExplain / 划词速释」。仅第一次需要。
        2. 在「设置」里填好 API Key、模型（兼容 OpenAI 格式的接口都行），点「测试连接」确认可用后保存。
        3. 回到任意应用，用鼠标选中一个词或一句话，松手后选区旁会出现小工具栏。
        4. 点「解释」查看一句话介绍；「复制」「朗读」走系统能力。点空白处或按 Esc 收起。
        5. 支持用鼠标划选（拖选、双击选词），用键盘 Shift+方向键选的不会触发。
        """
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
