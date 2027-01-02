// Agent-driven screen unlock for the shared Computer Use helper.
// Password is stored locally with 0600 permissions in ZaiHelper's Application Support directory;
// it is never returned over the native socket or logged.
import Foundation
import ApplicationServices
import CoreGraphics
import IOKit.pwr_mgt

/// Public storage shared with ZaiHelper's preferences UI (App target imports CuaNative).
public enum CuaUnlockStore {
    public static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let target = base.appendingPathComponent("ZaiHelper", isDirectory: true)
        let legacy = base.appendingPathComponent("SnipRight", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: target.path), fm.fileExists(atPath: legacy.path) {
            try? fm.copyItem(at: legacy, to: target)
        }
        return target.appendingPathComponent("ComputerUse", isDirectory: true)
    }

    public static var passwordURL: URL {
        directoryURL.appendingPathComponent("unlock-password")
    }

    public static func loadPassword() -> String? {
        guard let data = try? Data(contentsOf: passwordURL),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    public static var hasPassword: Bool { loadPassword() != nil }

    public static func savePassword(_ password: String) {
        guard !password.isEmpty, let data = password.data(using: .utf8) else {
            clearPassword()
            return
        }
        let fm = FileManager.default
        let dir = directoryURL
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try data.write(to: passwordURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passwordURL.path)
        } catch {
            NSLog("ZaiHelper: 保存 Agent 屏幕解锁密码失败：\(error.localizedDescription)")
        }
    }

    public static func clearPassword() {
        try? FileManager.default.removeItem(at: passwordURL)
    }
}

enum CuaScreenLock {
    /// Same truth source as the remote-control host (`CGSSessionScreenIsLocked`).
    static var isLocked: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let value = dict["CGSSessionScreenIsLocked"] as? Bool { return value }
        if let number = dict["CGSSessionScreenIsLocked"] as? NSNumber { return number.boolValue }
        return false
    }
}

/// Serializes unlock attempts and reuses ZaiHelper's proven remote-unlock key injection sequence:
/// wake display with a user-activity assertion → wait for loginwindow UI → clear field with Backspace →
/// type password via Unicode key events → submit Unicode Return (keyDown only) → poll lock state up to 6s.
final class CuaScreenUnlocker: @unchecked Sendable {
    static let shared = CuaScreenUnlocker()

    private let queue = DispatchQueue(label: "com.snipright.cua.unlock", qos: .userInteractive)
    private let stateLock = NSLock()
    private var inFlight = false
    private var lastAttempt = Date.distantPast
    private let cooldown: TimeInterval = 3.0

    private init() {}

    func unlock(password: String) async -> JSONValue {
        if let immediate = beginAttempt(password: password) { return immediate }
        return await withCheckedContinuation { continuation in
            queue.async {
                self.performUnlock(password: password) { ok in
                    self.stateLock.withLock { self.inFlight = false }
                    let locked = CuaScreenLock.isLocked
                    continuation.resume(returning: .object([
                        "ok": .bool(ok),
                        "locked": .bool(locked),
                        "reason": .string(ok ? "unlocked" : "unlock-failed"),
                    ]))
                }
            }
        }
    }

    /// Returns an immediate result when no input should be attempted; nil means perform the unlock.
    private func beginAttempt(password: String) -> JSONValue? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if !CuaScreenLock.isLocked {
            // Still wake a sleeping display even though no authentication is needed.
            var assertionID: IOPMAssertionID = 0
            _ = IOPMAssertionDeclareUserActivity("ZaiHelper Agent 唤醒显示器" as CFString, kIOPMUserActiveLocal, &assertionID)
            return .object([
                "ok": .bool(true),
                "locked": .bool(false),
                "alreadyUnlocked": .bool(true),
                "reason": .string("already-unlocked"),
            ])
        }
        if password.isEmpty {
            return .object([
                "ok": .bool(false),
                "locked": .bool(true),
                "reason": .string("password-not-configured"),
            ])
        }
        if !AXIsProcessTrusted() {
            return .object([
                "ok": .bool(false),
                "locked": .bool(true),
                "reason": .string("permission"),
            ])
        }
        if inFlight {
            return .object([
                "ok": .bool(false),
                "locked": .bool(true),
                "reason": .string("busy"),
            ])
        }
        let now = Date()
        if now.timeIntervalSince(lastAttempt) < cooldown {
            return .object([
                "ok": .bool(false),
                "locked": .bool(true),
                "reason": .string("throttled"),
            ])
        }
        inFlight = true
        lastAttempt = now
        return nil
    }

    private func performUnlock(password: String, completion: @escaping @Sendable (Bool) -> Void) {
        var assertionID: IOPMAssertionID = 0
        _ = IOPMAssertionDeclareUserActivity("ZaiHelper Agent 解锁唤醒显示器" as CFString, kIOPMUserActiveLocal, &assertionID)
        // Display sleep can swallow synthetic keys; wait for the loginwindow authentication UI.
        queue.asyncAfter(deadline: .now() + 1.4) {
            guard CuaScreenLock.isLocked else { completion(true); return }
            self.performPasswordEntry(password: password, completion: completion)
        }
    }

    private func performPasswordEntry(password: String, completion: @escaping @Sendable (Bool) -> Void) {
        let source = CGEventSource(stateID: .hidSystemState)
        // The secure password field may contain a previous partial entry; clear it with Backspace.
        let backspace: CGKeyCode = 51
        for _ in 0..<40 {
            Self.postKey(backspace, down: true, source: source)
            Self.postKey(backspace, down: false, source: source)
        }
        Self.typeUnicode(password, source: source)
        queue.asyncAfter(deadline: .now() + 0.35) {
            self.submitUnicodeReturn()
            self.waitForUnlock(deadline: Date().addingTimeInterval(6.0), completion: completion)
        }
    }

    private func submitUnicodeReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        let units: [UniChar] = [0x000D]
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            up.post(tap: .cghidEventTap)
        }
    }

    private func waitForUnlock(deadline: Date, completion: @escaping @Sendable (Bool) -> Void) {
        if !CuaScreenLock.isLocked { completion(true); return }
        if Date() >= deadline { completion(false); return }
        queue.asyncAfter(deadline: .now() + 0.3) {
            self.waitForUnlock(deadline: deadline, completion: completion)
        }
    }

    private static func postKey(_ keyCode: CGKeyCode, down: Bool, source: CGEventSource?) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.post(tap: .cghidEventTap)
    }

    private static func typeUnicode(_ text: String, source: CGEventSource?) {
        guard !text.isEmpty else { return }
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            var end = min(index + 16, units.count)
            // Do not split a surrogate pair across two key events.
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
}
