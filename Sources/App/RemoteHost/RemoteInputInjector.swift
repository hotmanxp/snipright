import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// 把浏览器控制端发来的鼠标 / 键盘 / 文本 / 剪贴板消息转换为 CGEvent 注入系统。
/// 需要「辅助功能（Accessibility）」权限，否则事件会被系统丢弃。
final class RemoteInputInjector {
    static let shared = RemoteInputInjector()

    private let queue = DispatchQueue(label: "com.snipright.remote.input", qos: .userInteractive)
    private var displayID: CGDirectDisplayID = CGMainDisplayID()
    private var pressedButton: String?

    private init() {}

    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccessibilityPrompt() {
        let work = {
            NSApp.activate(ignoringOtherApps: true)
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func setDisplay(_ id: CGDirectDisplayID) {
        queue.async { self.displayID = id }
    }

    // MARK: - 消息入口

    func handleMouse(_ message: [String: Any]) {
        let copy = message
        queue.async { self.processMouse(copy) }
    }

    func handleKey(_ message: [String: Any]) {
        let copy = message
        queue.async { self.processKey(copy) }
    }

    func handleText(_ text: String) {
        queue.async { self.typeUnicode(text) }
    }

    /// 重置按下状态（会话断开时调用，避免鼠标键“卡住”）。
    func resetPressed() {
        queue.async { self.pressedButton = nil }
    }

    func copyToPasteboard(_ text: String) {
        DispatchQueue.main.async {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    // MARK: - 鼠标

    private func processMouse(_ message: [String: Any]) {
        guard let action = message["action"] as? String else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        if action == "wheel" {
            let dy = (message["dy"] as? Double) ?? 0
            let dx = (message["dx"] as? Double) ?? 0
            let wheel1 = Int32(max(-4000, min(4000, -dy)))
            let wheel2 = Int32(max(-4000, min(4000, -dx)))
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: wheel1, wheel2: wheel2, wheel3: 0) else { return }
            event.post(tap: .cghidEventTap)
            return
        }
        guard let point = globalPoint(message) else { return }
        let buttonName = (message["button"] as? String) ?? "left"
        let (downType, upType, dragType, cgButton) = mouseTypes(for: buttonName)

        switch action {
        case "move":
            if let pressed = pressedButton {
                let (_, _, pressedDrag, _) = mouseTypes(for: pressed)
                post(sender: source, type: pressedDrag, point: point, button: mouseTypes(for: pressed).3)
            } else {
                post(sender: source, type: .mouseMoved, point: point, button: .left)
            }
        case "down":
            pressedButton = buttonName
            post(sender: source, type: downType, point: point, button: cgButton)
        case "up":
            if pressedButton == buttonName { pressedButton = nil }
            post(sender: source, type: upType, point: point, button: cgButton)
        case "drag":
            post(sender: source, type: dragType, point: point, button: cgButton)
        default:
            break
        }
    }

    private func globalPoint(_ message: [String: Any]) -> CGPoint? {
        guard let nx = message["x"] as? Double, let ny = message["y"] as? Double else { return nil }
        let bounds = CGDisplayBounds(displayID)
        let x = bounds.minX + CGFloat(max(0, min(1, nx))) * bounds.width
        let y = bounds.minY + CGFloat(max(0, min(1, ny))) * bounds.height
        return CGPoint(x: x, y: y)
    }

    private func mouseTypes(for button: String) -> (CGEventType, CGEventType, CGEventType, CGMouseButton) {
        switch button {
        case "right": return (.rightMouseDown, .rightMouseUp, .rightMouseDragged, .right)
        case "middle": return (.otherMouseDown, .otherMouseUp, .otherMouseDragged, .center)
        default: return (.leftMouseDown, .leftMouseUp, .leftMouseDragged, .left)
        }
    }

    private func post(sender: CGEventSource?, type: CGEventType, point: CGPoint, button: CGMouseButton) {
        guard let event = CGEvent(mouseEventSource: sender, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.post(tap: .cghidEventTap)
    }

    // MARK: - 键盘

    private func processKey(_ message: [String: Any]) {
        guard let action = message["action"] as? String,
              let code = message["code"] as? String,
              let keyCode = Self.keyCode(for: code) else { return }
        let isDown = action == "down"
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { return }
        event.flags = flags(from: message["modifiers"] as? [String: Any])
        event.post(tap: .cghidEventTap)
    }

    private func flags(from modifiers: [String: Any]?) -> CGEventFlags {
        var flags: CGEventFlags = []
        if (modifiers?["shift"] as? Bool) == true { flags.insert(.maskShift) }
        if (modifiers?["ctrl"] as? Bool) == true { flags.insert(.maskControl) }
        if (modifiers?["alt"] as? Bool) == true { flags.insert(.maskAlternate) }
        if (modifiers?["meta"] as? Bool) == true { flags.insert(.maskCommand) }
        return flags
    }

    private func typeUnicode(_ text: String) {
        guard !text.isEmpty else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            var end = min(index + 16, units.count)
            // 避免把代理对拆到两个事件里
            if end < units.count, units[end - 1] >= 0xD800, units[end - 1] <= 0xDBFF, end - index > 1 { end -= 1 }
            let chunk = Array(units[index..<end])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                up.post(tap: .cghidEventTap)
            }
            index = end
        }
    }

    /// 浏览器 KeyboardEvent.code（物理键位，US 布局）→ macOS 虚拟键码。
    static func keyCode(for code: String) -> CGKeyCode? { keyCodeMap[code] }

    static let keyCodeMap: [String: CGKeyCode] = [
        "KeyA": 0, "KeyS": 1, "KeyD": 2, "KeyF": 3, "KeyH": 4, "KeyG": 5, "KeyZ": 6, "KeyX": 7,
        "KeyC": 8, "KeyV": 9, "KeyB": 11, "KeyQ": 12, "KeyW": 13, "KeyE": 14, "KeyR": 15,
        "KeyY": 16, "KeyT": 17, "Digit1": 18, "Digit2": 19, "Digit3": 20, "Digit4": 21,
        "Digit6": 22, "Digit5": 23, "Equal": 24, "Digit9": 25, "Digit7": 26, "Minus": 27,
        "Digit8": 28, "Digit0": 29, "BracketRight": 30, "KeyO": 31, "KeyU": 32, "BracketLeft": 33,
        "KeyI": 34, "KeyP": 35, "Enter": 36, "KeyL": 37, "KeyJ": 38, "Quote": 39, "KeyK": 40,
        "Semicolon": 41, "Backslash": 42, "Comma": 43, "Slash": 44, "KeyN": 45, "KeyM": 46,
        "Period": 47, "Tab": 48, "Space": 49, "Backquote": 50, "Backspace": 51, "Escape": 53,
        "MetaLeft": 55, "MetaRight": 54, "ShiftLeft": 56, "CapsLock": 57, "AltLeft": 58,
        "ControlLeft": 59, "ShiftRight": 60, "AltRight": 61, "ControlRight": 62,
        "F17": 64, "NumpadDecimal": 65, "NumpadMultiply": 67, "NumpadAdd": 69, "NumLock": 71,
        "NumpadDivide": 75, "NumpadEnter": 76, "NumpadSubtract": 78, "F18": 79, "F19": 80,
        "NumpadEqual": 81, "Numpad0": 82, "Numpad1": 83, "Numpad2": 84, "Numpad3": 85,
        "Numpad4": 86, "Numpad5": 87, "Numpad6": 88, "Numpad7": 89, "Numpad8": 91, "Numpad9": 92,
        "F5": 96, "F6": 97, "F7": 98, "F3": 99, "F8": 100, "F9": 101, "F11": 103, "F13": 105,
        "F16": 106, "F14": 107, "F10": 109, "F12": 111, "F15": 113, "Help": 114, "Home": 115,
        "PageUp": 116, "Delete": 117, "ForwardDelete": 117, "F4": 118, "End": 119, "F2": 120,
        "PageDown": 121, "F1": 122, "ArrowLeft": 123, "ArrowRight": 124, "ArrowDown": 125,
        "ArrowUp": 126, "ContextMenu": 110, "NumpadComma": 43,
    ]
}