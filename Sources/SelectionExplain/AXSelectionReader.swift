import AppKit
import ApplicationServices
import Carbon

enum SelectionAnchor {
    /// 选区的屏幕矩形（AppKit 全局坐标，原点在屏幕左下角）
    case rect(CGRect)
    /// 鼠标位置（AppKit 全局坐标），读不到选区矩形时的兜底锚点
    case point(CGPoint)
}

struct SelectionResult {
    let text: String
    let anchor: SelectionAnchor
}

/// 通过 macOS 辅助功能接口读取当前选中的文字（纯文本，不截图、不 OCR）。
enum AXSelectionReader {
    /// 这些终端类应用里 ⌘C 可能是"发送中断信号"，禁止走剪贴板兜底
    static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty", "org.alacritty", "net.kovidgoyal.kitty",
        "co.zeit.hyper", "com.raphaelamorim.rio"
    ]

    static func isTrusted() -> Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 读取当前选区。建议在后台线程调用；mousePoint 为鼠标松开时的 AppKit 坐标。
    /// allowBlindFallback：这次操作是拖选或双击（说明用户很可能在选字），
    /// 即使 AX 一点信息都拿不到（如未开启无障碍支持的编辑器），也尝试用 ⌘C 读剪贴板。
    static func readCurrentSelection(allowClipboardFallback: Bool,
                                     allowBlindFallback: Bool,
                                     mousePoint: CGPoint) -> SelectionResult? {
        guard isTrusted() else { return nil }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }

        switch readViaAX() {
        case .selected(let text, let rect):
            let anchor: SelectionAnchor = rect.map { .rect(toAppKit($0)) } ?? .point(mousePoint)
            return SelectionResult(text: text, anchor: anchor)
        case .needsFallback:
            guard allowClipboardFallback else { return nil }
            if let text = readViaClipboard(bundleID: front.bundleIdentifier) {
                return SelectionResult(text: text, anchor: .point(mousePoint))
            }
            return nil
        case .none:
            guard allowClipboardFallback, allowBlindFallback else { return nil }
            if let text = readViaClipboard(bundleID: front.bundleIdentifier) {
                return SelectionResult(text: text, anchor: .point(mousePoint))
            }
            return nil
        }
    }

    // MARK: - AX

    private enum AXOutcome {
        case selected(String, CGRect?)
        case needsFallback
        case none
    }

    private static func readViaAX() -> AXOutcome {
        guard let element = focusedUIElement() else { return .none }
        AXUIElementSetMessagingTimeout(element, 0.4)

        // 1) 先看选区范围：长度为 0 说明没有选中任何东西（普通点击）
        var rangeVal: CFTypeRef?
        var axRange: AXValue?
        var hasRange = false
        var rangeLength = 0
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeVal) == .success,
           let rv = rangeVal, CFGetTypeID(rv) == AXValueGetTypeID() {
            let v = rv as! AXValue
            var r = CFRange()
            if AXValueGetValue(v, .cfRange, &r) {
                hasRange = true
                rangeLength = r.length
                axRange = v
            }
        }
        if hasRange && rangeLength == 0 { return .none }

        // 2) 读选中文字
        var textVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &textVal) == .success,
           let s = textVal as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                // 3) 读选区在屏幕上的矩形（读不到就交给调用方用鼠标坐标兜底）
                var rect: CGRect?
                if let axRange {
                    var boundsVal: CFTypeRef?
                    if AXUIElementCopyParameterizedAttributeValue(
                        element,
                        kAXBoundsForRangeParameterizedAttribute as CFString,
                        axRange,
                        &boundsVal
                    ) == .success,
                       let bv = boundsVal, CFGetTypeID(bv) == AXValueGetTypeID() {
                        var r = CGRect.zero
                        if AXValueGetValue(bv as! AXValue, .cgRect, &r),
                           r.width > 0, r.height > 0,
                           r.width.isFinite, r.height.isFinite,
                           r.origin.x.isFinite, r.origin.y.isFinite {
                            rect = r
                        }
                    }
                }
                return .selected(trimmed, rect)
            }
        }

        // 有选区范围但读不到文字 → 少数应用需要走 ⌘C 兜底
        if hasRange && rangeLength > 0 { return .needsFallback }
        return .none
    }

    private static func focusedUIElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.4)

        var appVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &appVal) == .success,
           let av = appVal, CFGetTypeID(av) == AXUIElementGetTypeID() {
            let appEl = unsafeBitCast(av, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(appEl, 0.4)
            var elVal: CFTypeRef?
            if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &elVal) == .success,
               let ev = elVal, CFGetTypeID(ev) == AXUIElementGetTypeID() {
                return unsafeBitCast(ev, to: AXUIElement.self)
            }
        }

        // 兜底：部分应用只在 system-wide 上响应 kAXFocusedUIElementAttribute
        var elVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &elVal) == .success,
           let ev = elVal, CFGetTypeID(ev) == AXUIElementGetTypeID() {
            return unsafeBitCast(ev, to: AXUIElement.self)
        }
        return nil
    }

    /// AX 坐标原点在主屏左上角；AppKit 原点在主屏左下角。
    private static func toAppKit(_ r: CGRect) -> CGRect {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: mainH - r.maxY, width: r.width, height: r.height)
    }

    // MARK: - 剪贴板兜底

    private static func readViaClipboard(bundleID: String?) -> String? {
        if let bid = bundleID, terminalBundleIDs.contains(bid) { return nil }
        if IsSecureEventInputEnabled() { return nil }

        let pb = NSPasteboard.general

        // 保存原有剪贴板内容
        var saved: [NSPasteboardItem] = []
        if let items = pb.pasteboardItems {
            for item in items {
                let copy = NSPasteboardItem()
                for type in item.types {
                    if let d = item.data(forType: type) {
                        copy.setData(d, forType: type)
                    }
                }
                saved.append(copy)
            }
        }

        pb.clearContents()
        let marker = "SelectionExplain-\(UUID().uuidString)"
        pb.setString(marker, forType: .string)
        let afterClear = pb.changeCount

        postCommandC()

        var result: String?
        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline {
            usleep(15_000)
            if pb.changeCount != afterClear {
                if let s = pb.string(forType: .string), s != marker {
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { result = t }
                }
                break
            }
        }

        // 还原剪贴板
        pb.clearContents()
        if !saved.isEmpty {
            pb.writeObjects(saved)
        }
        return result
    }

    private static func postCommandC() {
        guard let src = CGEventSource(stateID: .hidSystemState) else { return }
        let down = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        usleep(6_000)
        up?.post(tap: .cghidEventTap)
    }
}
