import Foundation
import AppKit
import ApplicationServices

/// 单个浏览器控制端会话：处理文本消息（键鼠 / 文本 / 剪贴板 / 上传控制 / 统计）与二进制上传分片。
final class RemoteHostSession {
    let id = UUID()
    let remoteIP: String
    var shortID: String { String(id.uuidString.prefix(4)) }

    private let ws: RemoteWSConnection
    private weak var controller: RemoteHostController?
    private var uploads: [Int: UploadState] = [:]
    private var nextUploadID = 1
    private var closed = false
    private var lastInputDeniedAt: TimeInterval = 0
    private var lastAXCheckAt: TimeInterval = 0
    private var lastAXTrusted = false
    private let unlockLock = NSLock()
    private var lastUnlockAttemptAt: TimeInterval = 0
    private var unlockInFlight = false

    private struct UploadState {
        let id: Int
        let handle: FileHandle
        let url: URL
        let name: String
        let expectedSize: Int64
        var received: Int64
    }

    init(ws: RemoteWSConnection, remoteIP: String, controller: RemoteHostController) {
        self.ws = ws
        self.remoteIP = remoteIP
        self.controller = controller
        ws.onMessage = { [weak self] message in
            self?.handle(message)
        }
        ws.onClose = { [weak self] in
            self?.finish()
        }
        ws.onVideoOverflow = { [weak self] in
            guard let self else { return }
            self.ws.sendText("{\"type\":\"video-reset\"}")
            self.controller?.requestKeyframeFromClient()
        }
    }

    /// 在连接队列上调用：发送 hello 与当前视频参数（若采集已在运行）。
    func start() {
        guard let controller else { return }
        ws.sendJSON(controller.helloMessage(for: self))
        if let config = controller.currentVideoConfig() {
            ws.sendJSON(controller.videoConfigMessage(config))
        }
    }

    func sendJSON(_ object: [String: Any]) {
        ws.sendJSON(object)
    }

    func sendVideo(_ packet: Data) {
        ws.sendVideo(packet)
    }

    func close(code: UInt16, reason: String) {
        ws.close(code: code, reason: reason)
    }

    // MARK: - 消息处理

    private func handle(_ message: RemoteWSMessage) {
        switch message.kind {
        case .text(let text):
            handleText(text)
        case .binary(let data):
            handleBinary(data)
        case .ping, .pong, .close:
            break
        }
    }

    private func handleText(_ text: String) {
        guard !closed, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        guard let controller else { return }
        switch type {
        case "ping":
            ws.sendJSON(["type": "pong", "t": object["t"] ?? 0, "locked": RemoteScreenLock.isLocked])
        case "unlock":
            handleUnlock(object)
        case "mouse":
            if inputAllowed() { RemoteInputInjector.shared.handleMouse(object) }
        case "key":
            if inputAllowed() { RemoteInputInjector.shared.handleKey(object) }
        case "text":
            if inputAllowed(), let value = object["text"] as? String {
                RemoteInputInjector.shared.handleText(value)
            }
        case "permissions":
            ws.sendJSON(["type": "permissions",
                         "allowInput": controller.allowInput(),
                         "accessibilityGranted": freshAccessibilityTrusted()])
            if freshAccessibilityTrusted() { controller.retryCaptureIfNeeded() }
        case "authorize-accessibility":
            DispatchQueue.main.async {
                RemoteInputInjector.requestAccessibilityPrompt()
            }
            ws.sendJSON(["type": "permission-requested", "ok": true])
        case "clipboard-set":
            if controller.allowClipboard(), let value = object["text"] as? String {
                RemoteInputInjector.shared.copyToPasteboard(value)
                ws.sendJSON(["type": "clipboard-ok"])
            }
        case "mode":
            if let raw = object["mode"] as? String, let mode = RemoteStreamMode(rawValue: raw) {
                controller.setMode(mode)
            }
        case "stream-config":
            controller.applyStreamConfig(
                fps: (object["fps"] as? NSNumber)?.intValue,
                maxDimension: (object["maxDimension"] as? NSNumber)?.intValue,
                bitrate: (object["bitrate"] as? NSNumber)?.intValue,
                codec: object["codec"] as? String
            )
        case "host-policy":
            controller.applyHostPolicy(
                lockOnEnd: (object["lockOnEnd"] as? Bool) ?? false,
                muteHost: (object["muteHost"] as? Bool) ?? false
            )
        case "set-muted":
            if let muted = object["muted"] as? Bool {
                controller.setHostMuted(muted)
                ws.sendJSON(["type": "mute-state", "muted": controller.isHostMuted()])
            }
        case "request-keyframe":
            controller.requestKeyframeFromClient()
        case "select-display":
            if let number = object["id"] as? NSNumber {
                controller.selectDisplay(CGDirectDisplayID(number.uint32Value))
            }
        case "upload-begin":
            handleUploadBegin(object)
        case "upload-end":
            handleUploadEnd(object)
        default:
            break
        }
    }

    // MARK: - 锁屏自动解锁

    /// 手机控制端发来「解锁」：仅在当前确实锁屏、已授权键鼠且未处于尝试冷却期时，
    /// 清空密码框 → 输入密码 → 回车，并把最终锁屏状态回给控制端。
    private func handleUnlock(_ object: [String: Any]) {
        let password = (object["password"] as? String) ?? ""
        guard !password.isEmpty else {
            ws.sendJSON(["type": "unlock-result", "ok": false, "locked": RemoteScreenLock.isLocked, "reason": "empty-password"])
            return
        }
        guard controller?.allowInput() == true, freshAccessibilityTrusted() else {
            ws.sendJSON(["type": "unlock-result", "ok": false, "locked": RemoteScreenLock.isLocked, "reason": "permission"])
            return
        }
        if !RemoteScreenLock.isLocked {
            ws.sendJSON(["type": "unlock-result", "ok": true, "locked": false, "reason": "already-unlocked"])
            return
        }
        unlockLock.lock()
        let now = CFAbsoluteTimeGetCurrent()
        if unlockInFlight || now - lastUnlockAttemptAt < 6.0 {
            unlockLock.unlock()
            ws.sendJSON(["type": "unlock-result", "ok": false, "locked": true, "reason": "throttled"])
            return
        }
        unlockInFlight = true
        lastUnlockAttemptAt = now
        unlockLock.unlock()
        RemoteInputInjector.shared.unlockScreen(password: password) { [weak self] ok in
            guard let self else { return }
            self.unlockLock.lock()
            self.unlockInFlight = false
            self.unlockLock.unlock()
            let locked = RemoteScreenLock.isLocked
            let success = ok && !locked
            self.ws.sendJSON([
                "type": "unlock-result",
                "ok": success,
                "locked": locked,
                "reason": success ? "unlocked" : "failed",
            ])
        }
    }

    // MARK: - 权限检查

    /// 键鼠消息是否允许注入；未授权时通知浏览器控制端显示提示（限频 2 秒）。
    private func inputAllowed() -> Bool {
        guard let controller else { return false }
        let allow = controller.allowInput()
        if allow, accessibilityTrusted() { return true }
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastInputDeniedAt > 2.0 {
            lastInputDeniedAt = now
            ws.sendJSON(["type": "input-denied", "reason": allow ? "accessibility" : "disabled"])
        }
        return false
    }

    private func accessibilityTrusted() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastAXCheckAt > 0.5 {
            lastAXTrusted = AXIsProcessTrusted()
            lastAXCheckAt = now
        }
        return lastAXTrusted
    }

    private func freshAccessibilityTrusted() -> Bool {
        lastAXTrusted = AXIsProcessTrusted()
        lastAXCheckAt = CFAbsoluteTimeGetCurrent()
        return lastAXTrusted
    }

    // MARK: - 文件上传（浏览器拖拽文件 → 被控端「下载」或「桌面」）

    private func handleUploadBegin(_ object: [String: Any]) {
        let cid = (object["cid"] as? String) ?? ""
        let rawName = (object["name"] as? String) ?? "file"
        let cleaned = rawName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (cleaned as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            ws.sendJSON(["type": "upload-error", "cid": cid, "message": "文件名无效"])
            return
        }
        let expectedSize = (object["size"] as? NSNumber)?.int64Value ?? 0
        let target = (object["target"] as? String) == "desktop" ? "desktop" : "downloads"
        let directory: URL
        if target == "desktop" {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
        } else {
            directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        }
        let finalURL = Self.uniqueURL(in: directory, name: name)
        guard FileManager.default.createFile(atPath: finalURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: finalURL) else {
            ws.sendJSON(["type": "upload-error", "cid": cid, "message": "无法写入 \(directory.path)"])
            return
        }
        let uploadID = nextUploadID
        nextUploadID += 1
        uploads[uploadID] = UploadState(id: uploadID, handle: handle, url: finalURL, name: finalURL.lastPathComponent, expectedSize: expectedSize, received: 0)
        ws.sendJSON(["type": "upload-ready", "id": uploadID, "cid": cid, "name": finalURL.lastPathComponent])
    }

    private func handleBinary(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 5, bytes[0] == 0x02 else { return }
        let uploadID = Int(bytes[1]) << 24 | Int(bytes[2]) << 16 | Int(bytes[3]) << 8 | Int(bytes[4])
        guard var state = uploads[uploadID] else { return }
        let chunk = Data(bytes[5...])
        if state.expectedSize > 0, state.received + Int64(chunk.count) > state.expectedSize + 1024 * 1024 {
            // 超出声明大小，放弃该上传
            try? state.handle.close()
            try? FileManager.default.removeItem(at: state.url)
            uploads.removeValue(forKey: uploadID)
            return
        }
        do {
            try state.handle.write(contentsOf: chunk)
            state.received += Int64(chunk.count)
            uploads[uploadID] = state
        } catch {
            try? state.handle.close()
            uploads.removeValue(forKey: uploadID)
        }
    }

    private func handleUploadEnd(_ object: [String: Any]) {
        guard let number = object["id"] as? NSNumber else { return }
        let uploadID = number.intValue
        guard let state = uploads.removeValue(forKey: uploadID) else { return }
        try? state.handle.close()
        ws.sendJSON([
            "type": "upload-done",
            "id": uploadID,
            "name": state.name,
            "path": state.url.path,
            "size": state.received,
            "directory": state.url.deletingLastPathComponent().lastPathComponent,
        ])
    }

    static func uniqueURL(in directory: URL, name: String) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
            if index > 999 { break }
        }
        return candidate
    }

    // MARK: - 关闭

    private func finish() {
        guard !closed else { return }
        closed = true
        for (_, state) in uploads {
            try? state.handle.close()
            if state.expectedSize > 0 && state.received < state.expectedSize {
                try? FileManager.default.removeItem(at: state.url)
            }
        }
        uploads.removeAll()
        controller?.sessionDidClose(self)
    }
}