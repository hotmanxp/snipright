import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.pwr_mgt

/// 当前登录会话的锁屏状态（CGSSessionCopyCurrentDictionary 的 `CGSSessionScreenIsLocked`）。
/// 锁屏界面 / 显示器休眠都会被置为 true，解锁后立刻变回 false。
enum RemoteScreenLock {
    static var isLocked: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let value = dict["CGSSessionScreenIsLocked"] as? Bool { return value }
        if let number = dict["CGSSessionScreenIsLocked"] as? NSNumber { return number.boolValue }
        return false
    }
}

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

    /// 发送锁屏快捷键 Ctrl + Cmd + Q（用于「远程结束后，被控端锁屏」策略）。
    func lockScreen() {
        queue.async {
            let source = CGEventSource(stateID: .hidSystemState)
            let flags: CGEventFlags = [.maskControl, .maskCommand]
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 12, keyDown: true) {
                down.flags = flags
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 12, keyDown: false) {
                // keyUp 必须清零 flags，否则合成修饰键会残留到后续鼠标事件（Ctrl+点击会变成右键）。
                up.flags = []
                up.post(tap: .cghidEventTap)
            }
        }
    }

    /// 重置按下状态（会话断开时调用，避免鼠标键“卡住”）。
    func resetPressed() {
        queue.async { self.pressedButton = nil }
    }

    // MARK: - 锁屏自动解锁

    /// 当前会话是否处于锁屏（登出 / 锁屏界面）。`CGSSessionScreenIsLocked` 在解锁后立即变回 false。
    static var isScreenLocked: Bool { RemoteScreenLock.isLocked }

    /// 尝试解锁锁屏：先唤醒显示器并等锁屏认证界面就绪 → 退格清空密码框 → 输入密码 → 回车，
    /// 并在 6 秒内轮询是否解锁成功。只在「当前确实锁屏」时注入；回调在输入串行队列上调用。
    func unlockScreen(password: String, completion: @escaping (Bool) -> Void) {
        guard !password.isEmpty else { completion(false); return }
        queue.async {
            guard RemoteScreenLock.isLocked else { completion(true); return }
            // 注意：这台机器上显示器休眠后 CGDisplayIsAsleep 仍返回 0（实测），不能依赖它判断。
            // 直接声明用户活动唤醒显示器（已唤醒时也无害）；显示器休眠时直接发合成按键会被
            // loginwindow 的 _wakeForIncomingMessage 吞掉，所以固定等锁屏认证 UI 就绪（日志实测约 0.8s）再输入。
            var assertionID: IOPMAssertionID = 0
            _ = IOPMAssertionDeclareUserActivity("ZaiHelper 远程解锁唤醒显示器" as CFString, kIOPMUserActiveLocal, &assertionID)
            self.queue.asyncAfter(deadline: .now() + 1.4) {
                guard RemoteScreenLock.isLocked else { completion(true); return }
                self.performUnlock(password: password, completion: completion)
            }
        }
    }

    private func performUnlock(password: String, completion: @escaping (Bool) -> Void) {
        let source = CGEventSource(stateID: .hidSystemState)
        // 锁屏密码框可能残留上次输入（例如手动输到一半），先退格清干净。
        // 锁屏安全输入框不接受 Cmd+A 全选，退格最稳妥。
        if let backspace = Self.keyCode(for: "Backspace") {
            for _ in 0..<40 {
                Self.postKey(backspace, down: true, source: source)
                Self.postKey(backspace, down: false, source: source)
            }
        }
        typeUnicode(password)
        queue.asyncAfter(deadline: .now() + 0.35) {
            // 锁屏界面会忽略虚拟键码 36 的回车键，只能发 Unicode 回车；且只在 keyDown 上带字符，
            // 避免 keyUp 再次触发一次提交（连续两次认证会让后一次空密码失败，干扰返回结果）。
            self.submitUnicodeReturn()
            self.waitForUnlock(deadline: Date().addingTimeInterval(6.0), completion: completion)
        }
    }

    private func submitUnicodeReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        let units: [UniChar] = [0x000D]
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
            down.flags = []
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            up.flags = []
            up.post(tap: .cghidEventTap)
        }
    }

    private func waitForUnlock(deadline: Date, completion: @escaping (Bool) -> Void) {
        if !RemoteScreenLock.isLocked { completion(true); return }
        if Date() >= deadline { completion(false); return }
        queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.waitForUnlock(deadline: deadline, completion: completion)
        }
    }

    private static func postKey(_ keyCode: CGKeyCode, down: Bool, source: CGEventSource?) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.flags = []
        event.post(tap: .cghidEventTap)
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
            // 避免残留 Ctrl 让滚轮变成「缩放」手势。
            event.flags = []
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

    /// 选中的显示器 ID 可能因为显示器休眠/重连/改分辨率而失效（CGDisplayBounds 返回零矩形），
    /// 这时必须回退到当前主显示器，否则所有鼠标坐标都会落到 (0,0) 触发左上角「使显示器进入睡眠」的触发角。
    private func resolvedDisplayID() -> CGDirectDisplayID {
        let bounds = CGDisplayBounds(displayID)
        if bounds.width >= 2, bounds.height >= 2, CGDisplayIsOnline(displayID) != 0 {
            return displayID
        }
        let main = CGMainDisplayID()
        displayID = main
        return main
    }

    private func globalPoint(_ message: [String: Any]) -> CGPoint? {
        guard let nx = message["x"] as? Double, let ny = message["y"] as? Double else { return nil }
        let id = resolvedDisplayID()
        let bounds = CGDisplayBounds(id)
        guard bounds.width >= 2, bounds.height >= 2 else { return nil }
        // 四周留 5pt 内边距：实测光标停在本机左上角 (0,0)/(1,1) 都会触发「触发角 → 使显示器进入睡眠」，
        // 内缩 5pt 后坐标不会落进触发角区域（避免远程滑动鼠标时黑屏断流）。
        let inset: CGFloat = 5
        let usableW = max(1, bounds.width - inset * 2)
        let usableH = max(1, bounds.height - inset * 2)
        let x = bounds.minX + inset + CGFloat(max(0, min(1, nx))) * usableW
        let y = bounds.minY + inset + CGFloat(max(0, min(1, ny))) * usableH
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
        // CGEvent 会继承当前会话残留的修饰键（例如上一条合成快捷键的 Ctrl/Fn），
        // Ctrl+左键会被 macOS 当成右键点击；鼠标事件显式清空 flags。
        event.flags = []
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
        // 只有 keyDown 携带修饰键；keyUp 必须清空 flags，否则合成的 Ctrl/Fn 会滞留在
        // 会话事件状态里，后续左键点击会继承 Ctrl 变成 macOS 的右键点击。
        event.flags = isDown ? flags(from: message["modifiers"] as? [String: Any], code: code) : []
        event.post(tap: .cghidEventTap)
    }

    private func flags(from modifiers: [String: Any]?, code: String) -> CGEventFlags {
        var flags: CGEventFlags = []
        if (modifiers?["shift"] as? Bool) == true { flags.insert(.maskShift) }
        if (modifiers?["ctrl"] as? Bool) == true { flags.insert(.maskControl) }
        if (modifiers?["alt"] as? Bool) == true { flags.insert(.maskAlternate) }
        if (modifiers?["meta"] as? Bool) == true { flags.insert(.maskCommand) }
        if (modifiers?["fn"] as? Bool) == true { flags.insert(.maskSecondaryFn) }
        // 真实 macOS 键盘的方向键 / 功能键事件自带 Function 标记；CGEvent 合成事件默认不带，
        // 缺了它 Ctrl+Up（调度中心）、Fn+F11（显示桌面）等系统快捷键不会触发。
        if Self.arrowKeys.contains(code) {
            flags.insert(.maskSecondaryFn)
            flags.insert(.maskNumericPad)
        } else if Self.functionKeys.contains(code) {
            flags.insert(.maskSecondaryFn)
        }
        return flags
    }

    private static let arrowKeys: Set<String> = ["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"]
    private static let functionKeys: Set<String> = Set((1...20).map { "F\($0)" })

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
                down.flags = []
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.flags = []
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