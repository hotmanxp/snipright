import Foundation

/// 一条 `/term` WebSocket 连接：远程终端控制通道。
///
/// 协议（与 lan-agent `RemoteTerminalClient` 对齐）：
///   S→C 文本 JSON：term-hello / term-sessions / term-created / term-attached / term-renamed /
///                  term-killed / term-exit / term-auth-result / term-error
///   C→S 文本 JSON：term-list / term-create / term-attach / term-resize / term-rename /
///                  term-kill / term-detach / term-auth
///   S→C 二进制帧：`[0x03][4B sid][4B seq][raw payload]`（终端输出）
///   C→S 二进制帧：`[0x04][4B sid][raw payload]`（终端输入）
final class RemoteTerminalConnection {

    let id = UUID()
    private let ws: RemoteWSConnection
    private weak var controller: RemoteHostController?
    private let manager: RemoteTerminalManager

    private let stateLock = NSLock()
    private var authed = false
    private var failedAuth = 0
    private var blockedUntil: TimeInterval = 0

    // 只在 WebSocket 队列上访问
    private var attachedSid: UInt32?
    private var closed = false

    init(ws: RemoteWSConnection, controller: RemoteHostController, manager: RemoteTerminalManager) {
        self.ws = ws
        self.controller = controller
        self.manager = manager
    }

    func start() {
        ws.onMessage = { [weak self] message in self?.handle(message) }
        ws.onClose = { [weak self] in self?.finish() }
        sendHello()
    }

    func close(code: UInt16, reason: String = "") {
        ws.close(code: code, reason: reason)
    }

    private func sendHello() {
        ws.sendJSON([
            "type": "term-hello",
            "host": RemoteNetworkInfo.hostName(),
            "version": RemoteHostConstants.appVersion,
            "locked": RemoteScreenLock.isLocked,
            "allowTerminal": controller?.allowTerminal() ?? false,
            "requireAuth": RemoteScreenLock.isLocked,
        ])
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        detachCurrent()
        controller?.terminalConnectionDidClose(id)
    }

    // MARK: - 消息分发

    private func handle(_ message: RemoteWSMessage) {
        guard !closed else { return }
        switch message.kind {
        case .text(let text):
            guard let data = text.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let type = obj["type"] as? String else {
                sendError("bad-request", "无法解析消息")
                return
            }
            switch type {
            case "term-list": handleList()
            case "term-create": handleCreate(obj)
            case "term-attach": handleAttach(obj)
            case "term-resize": handleResize(obj)
            case "term-rename": handleRename(obj)
            case "term-kill": handleKill(obj)
            case "term-detach": detachCurrent()
            case "term-auth": handleAuth(obj)
            default: break
            }
        case .binary(let data):
            handleBinaryInput(data)
        default:
            break
        }
    }

    // MARK: - 控制指令

    private func handleList() {
        guard ensureEnabled() else { return }
        ws.sendJSON(["type": "term-sessions", "sessions": manager.listSnapshots()])
    }

    private func handleCreate(_ obj: [String: Any]) {
        guard ensureEnabled(), requireUnlocked() else { return }
        let cols = intVal(obj["cols"]) ?? 120
        let rows = intVal(obj["rows"]) ?? 36
        let name = obj["name"] as? String
        let shell = obj["shell"] as? String
        if manager.count() >= RemoteTerminalManager.maxSessions {
            sendError("limit", "终端会话已达上限（最多 \(RemoteTerminalManager.maxSessions) 个）")
            return
        }
        guard let session = manager.create(name: name, shell: shell, cols: cols, rows: rows) else {
            sendError("create-failed", "无法创建终端会话（PTY 启动失败）")
            return
        }
        ws.sendJSON(["type": "term-created", "session": session.infoDict()])
    }

    private func handleAttach(_ obj: [String: Any]) {
        guard ensureEnabled(), requireUnlocked() else { return }
        guard let sid = sidVal(obj["sid"]) else { sendError("bad-request", "缺少 sid"); return }
        guard let session = manager.find(sid: sid) else { sendError("not-found", "会话不存在"); return }
        guard session.isAlive else { sendError("exited", "会话已结束"); return }

        detachCurrent()
        let cols = intVal(obj["cols"])
        let rows = intVal(obj["rows"])
        let ok = session.attach(
            clientID: id,
            cols: cols,
            rows: rows,
            output: { [weak self] seq, payload in
                guard let self else { return }
                self.ws.sendBinary(Self.outputFrame(sid: sid, seq: seq, payload: payload))
            },
            onExit: { [weak self] code in
                guard let self else { return }
                if self.attachedSid == sid { self.attachedSid = nil }
                var msg: [String: Any] = ["type": "term-exit", "sid": Int(sid)]
                if let code { msg["exitCode"] = Int(code) }
                self.ws.sendJSON(msg)
            },
            onAttached: { [weak self] seq, replay in
                guard let self else { return }
                let info = session.infoDict()
                self.ws.sendJSON([
                    "type": "term-attached",
                    "sid": Int(sid),
                    "name": info["name"] ?? "",
                    "cols": info["cols"] ?? 0,
                    "rows": info["rows"] ?? 0,
                    "replayBytes": replay.count,
                ])
                // 回放按 64KiB 分片发，避免单个超大 WS 帧卡住移动端
                if !replay.isEmpty {
                    let bytes = [UInt8](replay)
                    var off = 0
                    let chunk = 64 * 1024
                    while off < bytes.count {
                        let end = min(off + chunk, bytes.count)
                        let part = Data(bytes[off..<end])
                        self.ws.sendBinary(Self.outputFrame(sid: sid, seq: seq, payload: part))
                        off = end
                    }
                }
            }
        )
        if ok {
            attachedSid = sid
        } else {
            sendError("exited", "会话已结束")
        }
    }

    private func handleResize(_ obj: [String: Any]) {
        guard let sid = sidVal(obj["sid"]) ?? attachedSid else { return }
        guard let session = manager.find(sid: sid) else { return }
        if let cols = intVal(obj["cols"]), let rows = intVal(obj["rows"]) {
            session.resize(cols: cols, rows: rows)
        }
    }

    private func handleRename(_ obj: [String: Any]) {
        guard ensureEnabled() else { return }
        guard let sid = sidVal(obj["sid"]) ?? attachedSid else { sendError("bad-request", "缺少 sid"); return }
        guard let name = obj["name"] as? String else { sendError("bad-request", "缺少 name"); return }
        guard let finalName = manager.rename(sid: sid, name: name) else { sendError("not-found", "会话不存在"); return }
        ws.sendJSON(["type": "term-renamed", "sid": Int(sid), "name": finalName])
    }

    private func handleKill(_ obj: [String: Any]) {
        guard ensureEnabled() else { return }
        guard let sid = sidVal(obj["sid"]) ?? attachedSid else { sendError("bad-request", "缺少 sid"); return }
        if manager.kill(sid: sid) {
            ws.sendJSON(["type": "term-killed", "sid": Int(sid)])
        } else {
            sendError("not-found", "会话不存在")
        }
    }

    private func detachCurrent() {
        guard let sid = attachedSid else { return }
        attachedSid = nil
        manager.find(sid: sid)?.detach(clientID: id)
    }

    // MARK: - 二进制输入

    private func handleBinaryInput(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 5, bytes[0] == 0x04 else { return }
        let sid = UInt32(bytes[1]) << 24 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 8 | UInt32(bytes[4])
        guard sid == attachedSid, let session = manager.find(sid: sid) else { return }
        if bytes.count > 5 {
            session.writeInput(Data(bytes[5...]))
        }
    }

    private static func outputFrame(sid: UInt32, seq: UInt32, payload: Data) -> Data {
        var frame = Data(capacity: 9 + payload.count)
        frame.append(0x03)
        frame.append(UInt8((sid >> 24) & 0xff))
        frame.append(UInt8((sid >> 16) & 0xff))
        frame.append(UInt8((sid >> 8) & 0xff))
        frame.append(UInt8(sid & 0xff))
        frame.append(UInt8((seq >> 24) & 0xff))
        frame.append(UInt8((seq >> 16) & 0xff))
        frame.append(UInt8((seq >> 8) & 0xff))
        frame.append(UInt8(seq & 0xff))
        frame.append(payload)
        return frame
    }

    // MARK: - 锁屏验证

    private func handleAuth(_ obj: [String: Any]) {
        let password = obj["password"] as? String ?? ""
        let now = Date().timeIntervalSince1970
        stateLock.lock()
        if now < blockedUntil {
            let wait = Int(blockedUntil - now) + 1
            stateLock.unlock()
            ws.sendJSON(["type": "term-auth-result", "ok": false, "reason": "throttled", "retryAfter": wait])
            return
        }
        if !RemoteScreenLock.isLocked {
            authed = true
            stateLock.unlock()
            ws.sendJSON(["type": "term-auth-result", "ok": true, "reason": "not-locked"])
            return
        }
        stateLock.unlock()
        guard !password.isEmpty else {
            ws.sendJSON(["type": "term-auth-result", "ok": false, "reason": "empty-password"])
            return
        }
        // PAM 校验耗时 ~2s，放到后台线程，不阻塞 WebSocket 队列
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let ok = RemoteTerminalAuth.verify(password: password)
            self.stateLock.lock()
            var blocked = false
            if ok {
                self.authed = true
                self.failedAuth = 0
            } else {
                self.failedAuth += 1
                if self.failedAuth >= 5 {
                    self.blockedUntil = Date().timeIntervalSince1970 + 60
                    self.failedAuth = 0
                    blocked = true
                }
            }
            self.stateLock.unlock()
            var result: [String: Any] = ["type": "term-auth-result", "ok": ok]
            if ok {
                result["reason"] = "ok"
            } else if blocked {
                result["reason"] = "throttled"
                result["retryAfter"] = 60
            } else {
                result["reason"] = "invalid-password"
            }
            self.ws.sendJSON(result)
        }
    }

    /// 被控端已锁屏时，必须先通过系统账户密码验证（只验证不解锁，对齐 UU 远程）。
    private func requireUnlocked() -> Bool {
        if !RemoteScreenLock.isLocked { return true }
        stateLock.lock()
        let ok = authed
        stateLock.unlock()
        if ok { return true }
        sendError("locked", "被控端已锁屏，请先验证系统账户密码")
        return false
    }

    // MARK: - 工具

    private func ensureEnabled() -> Bool {
        guard controller?.allowTerminal() ?? false else {
            sendError("disabled", "被控端未开启远程终端")
            return false
        }
        return true
    }

    private func sendError(_ code: String, _ message: String) {
        ws.sendJSON(["type": "term-error", "code": code, "message": message])
    }

    private func intVal(_ any: Any?) -> Int? {
        (any as? NSNumber)?.intValue
    }

    private func sidVal(_ any: Any?) -> UInt32? {
        guard let n = any as? NSNumber else { return nil }
        let v = n.intValue
        return v > 0 ? UInt32(truncatingIfNeeded: v) : nil
    }
}
