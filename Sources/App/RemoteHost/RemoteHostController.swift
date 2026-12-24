import Foundation
import AppKit
import Network
import CoreImage
import Security

extension Notification.Name {
    /// 被控端状态变化（主线程通知，偏好设置页监听刷新）
    static let remoteHostStateDidChange = Notification.Name("com.snipright.app.remoteHost.stateDidChange")
    /// DistributedNotificationCenter：CLI / 快捷指令控制被控端（userInfo["action"] = start/stop/toggle/refresh-token）
    static let remoteHostControlRequest = Notification.Name("com.snipright.app.remoteHost.control")
}

struct RemoteAccessURL: Codable, Equatable {
    let label: String
    let url: String
    let kind: String   // "lan" | "tailscale" | "loopback"
}

struct RemoteHostSnapshot: Codable {
    var running: Bool
    var port: Int
    var token: String
    var urls: [RemoteAccessURL]
    var clientCount: Int
    var clients: [String]
    var lastError: String?
    var screenRecordingGranted: Bool
    var accessibilityGranted: Bool
    var fps: Double
    var kbps: Double
    var width: Int
    var height: Int
    var codec: String
    var codecString: String?
    var bitrate: Int
    var mode: String
    var selectedDisplayID: UInt32?
    var displays: [RemoteDisplayDescriptor]
    var hostName: String
    var version: String
    var updatedAt: Double
}

private struct RemoteStatsCounter {
    var framesWindow = 0
    var bytesWindow = 0
    var fps: Double = 0
    var kbps: Double = 0
}

/// 远程控制被控端总控：管理 TLS HTTPS/WebSocket 服务、屏幕采集与编码、客户端会话、令牌与二维码。
final class RemoteHostController {
    static let shared = RemoteHostController()

    private let lock = NSRecursiveLock()
    private var _config = RemoteHostConfig()
    private var _running = false
    private var _starting = false
    private var _token = ""
    private var _urls: [RemoteAccessURL] = []
    private var _lastError: String?
    private var _sessions: [UUID: RemoteHostSession] = [:]
    private var _videoConfig: RemoteVideoConfigPayload?
    private var _mode: RemoteStreamMode = .maxxing
    private var _selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private var _displays: [RemoteDisplayDescriptor] = []
    private var _stats = RemoteStatsCounter()
    private var _captureStarting = false
    private var _captureStopWorkItem: DispatchWorkItem?
    private var _statsTimer: Timer?
    private var _startGeneration: UInt64 = 0
    private var _listenerFailureHandled = false

    private let server = RemoteHTTPServer()
    private let capture = RemoteCaptureEngine()
    private let injector = RemoteInputInjector.shared

    private init() {
        server.router = { [weak self] request in
            self?.handleHTTP(request) ?? RemoteHTTPResponse.text("服务未就绪", status: 503)
        }
        server.wsHandler = { [weak self] request, ws in
            self?.handleWebSocket(request, ws)
        }
        capture.onConfig = { [weak self] payload in
            self?.captureDidOutputConfig(payload)
        }
        capture.onEncoded = { [weak self] data, keyframe, pts in
            self?.captureDidEncode(data, keyframe: keyframe, pts: pts)
        }
        capture.onError = { [weak self] message in
            self?.setLastError(message)
            self?.broadcastSystemError(message)
        }
    }

    // MARK: - 状态快照

    func snapshot() -> RemoteHostSnapshot {
        lock.lock()
        let running = _running
        let port = _config.port
        let token = _token
        let urls = _urls
        let clients = Array(_sessions.values).map { $0.remoteIP + " · " + $0.shortID }
        let lastError = _lastError
        let stats = _stats
        let size = capture.activeSize
        let vc = _videoConfig
        let mode = _mode
        let displayID = _selectedDisplayID
        let displays = _displays
        let configuredCodec = _config.codec
        lock.unlock()
        return RemoteHostSnapshot(
            running: running,
            port: port,
            token: token,
            urls: urls,
            clientCount: clients.count,
            clients: clients,
            lastError: lastError,
            screenRecordingGranted: CGPreflightScreenCaptureAccess(),
            accessibilityGranted: AXIsProcessTrusted(),
            fps: stats.fps,
            kbps: stats.kbps,
            width: size.width > 0 ? size.width : (vc?.width ?? 0),
            height: size.height > 0 ? size.height : (vc?.height ?? 0),
            codec: vc?.codec.rawValue ?? configuredCodec.rawValue,
            codecString: vc?.codecString,
            bitrate: vc?.bitrate ?? 0,
            mode: mode.rawValue,
            selectedDisplayID: displayID,
            displays: displays,
            hostName: RemoteNetworkInfo.hostName(),
            version: RemoteHostConstants.appVersion,
            updatedAt: Date().timeIntervalSince1970
        )
    }

    private func notifyState() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .remoteHostStateDidChange, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .remoteHostStateDidChange, object: nil)
            }
        }
    }

    private func setLastError(_ message: String?) {
        lock.lock()
        _lastError = message
        lock.unlock()
        notifyState()
        writeStateFile()
    }

    // MARK: - 配置应用

    func applyConfig(_ newConfig: RemoteHostConfig) {
        var cfg = newConfig
        cfg.clamp()
        lock.lock()
        let old = _config
        if old == cfg {
            lock.unlock()
            return
        }
        _config = cfg
        let running = _running || _starting
        lock.unlock()

        if !cfg.enabled {
            if running { stop() }
            return
        }
        if !running {
            start()
            return
        }
        if old.port != cfg.port {
            restartServer()
        }
        let captureChanged = old.codec != cfg.codec || old.maxFrameRate != cfg.maxFrameRate
            || old.maxDimension != cfg.maxDimension || old.showCursor != cfg.showCursor
        if captureChanged, hasClients() {
            restartCapture()
        }
        if old.streamMode != cfg.streamMode {
            setMode(cfg.streamMode)
        }
        if !cfg.allowInput {
            injector.resetPressed()
        }
        refreshURLs()
        writeStateFile()
        notifyState()
    }

    /// 被控端总开关（设置界面 / CLI 的 start / stop 都走这里，并持久化到 config.json）。
    func handleControlAction(_ action: String) {
        switch action {
        case "start":
            ConfigModel.shared.mutate { $0.remote.enabled = true }
            if !isEnabled() { start() }
        case "stop":
            ConfigModel.shared.mutate { $0.remote.enabled = false }
        case "toggle":
            let enabled = ConfigModel.shared.config.remote.enabled
            ConfigModel.shared.mutate { $0.remote.enabled = !enabled }
        case "refresh-token":
            refreshToken()
        case "refresh-urls":
            refreshURLs()
            writeStateFile()
            notifyState()
        case "authorize":
            DispatchQueue.main.async {
                RemoteInputInjector.requestAccessibilityPrompt()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case "authorize-screen":
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                _ = CGRequestScreenCaptureAccess()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        default:
            break
        }
    }

    private func isEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return _config.enabled
    }

    // MARK: - 启动 / 停止

    func start() {
        lock.lock()
        if _running || _starting { lock.unlock(); return }
        _starting = true
        _lastError = nil
        _listenerFailureHandled = false
        _startGeneration &+= 1
        let gen = _startGeneration
        let cfg = _config
        lock.unlock()
        notifyState()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            RemoteCaptureEngine.listDisplays { displays in
                self.lock.lock()
                self._displays = displays
                if !displays.contains(where: { $0.id == self._selectedDisplayID }), let first = displays.first {
                    self._selectedDisplayID = first.id
                }
                self.lock.unlock()
            }
            guard let identity = RemoteTLSIdentity.secIdentity() else {
                self.finishStartFailure("无法创建 TLS 自签证书（需要系统自带的 /usr/bin/openssl）", generation: gen)
                return
            }
            if let errorMessage = self.launchServer(port: cfg.port, identity: identity) {
                self.finishStartFailure(errorMessage, generation: gen)
                return
            }
            self.lock.lock()
            guard gen == self._startGeneration, self._starting else {
                // 启动过程中被停止
                self.lock.unlock()
                self.server.stop()
                return
            }
            self._starting = false
            self._running = true
            self._token = RemoteNetworkInfo.makeToken()
            self._mode = cfg.streamMode
            self._videoConfig = nil
            self._stats = RemoteStatsCounter()
            self.lock.unlock()

            self.refreshURLs()
            self.startTimers()
            self.writeStateFile()
            self.notifyState()
        }
    }

    private func finishStartFailure(_ message: String, generation gen: UInt64?) {
        lock.lock()
        if let gen, gen != _startGeneration {
            lock.unlock()
            return
        }
        _starting = false
        _running = false
        _lastError = message
        lock.unlock()
        notifyState()
        writeStateFile()
    }

    /// 同步拉起 NWListener 并等待 ready / failed（最多 2.5 秒）。
    private func launchServer(port: Int, identity: sec_identity_t) -> String? {
        let semaphore = DispatchSemaphore(value: 0)
        let failure = LockedBox<String?>(nil)
        server.onListenerState = { state in
            switch state {
            case .ready:
                semaphore.signal()
            case .failed(let error):
                failure.with { if $0 == nil { $0 = error.localizedDescription } }
                semaphore.signal()
            case .waiting(let error):
                failure.with { if $0 == nil { $0 = error.localizedDescription } }
            default:
                break
            }
        }
        do {
            try server.start(port: UInt16(port), identity: identity)
        } catch {
            return "无法在端口 \(port) 启动 HTTPS 服务：\(error.localizedDescription)"
        }
        let waitResult = semaphore.wait(timeout: .now() + 2.5)
        if let errorMessage = failure.with({ $0 }) {
            server.stop()
            return "无法在端口 \(port) 启动 HTTPS 服务：\(errorMessage)（端口可能已被占用）"
        }
        if waitResult == .timedOut {
            server.stop()
            return "在端口 \(port) 启动 HTTPS 服务超时"
        }
        server.onListenerState = { [weak self] state in
            if case .failed(let error) = state {
                self?.listenerFailed(error)
            }
        }
        return nil
    }

    private func listenerFailed(_ error: Error) {
        lock.lock()
        let wasRunning = _running
        _running = false
        _captureStarting = false
        let sessions = Array(_sessions.values)
        _sessions.removeAll()
        _urls = []
        if wasRunning {
            _lastError = "HTTPS 服务意外停止：\(error.localizedDescription)"
        }
        lock.unlock()
        guard wasRunning else { return }
        for session in sessions { session.close(code: 1011, reason: "listener failed") }
        capture.stop()
        stopTimers()
        injector.resetPressed()
        writeStateFile()
        notifyState()
    }

    private func restartServer() {
        lock.lock()
        let wasRunning = _running
        let sessions = Array(_sessions.values)
        _sessions.removeAll()
        _running = false
        _videoConfig = nil
        _token = ""
        _urls = []
        let gen = _startGeneration
        lock.unlock()
        capture.stop()
        stopTimers()
        for session in sessions { session.close(code: 1012, reason: "server restart") }
        server.stop()
        if wasRunning {
            lock.lock()
            _startGeneration = gen &+ 1
            _starting = false
            lock.unlock()
            start()
        }
    }

    func stop() {
        stopInternal(removeState: true)
        notifyState()
    }

    private func stopInternal(removeState: Bool) {
        lock.lock()
        let hadState = _running || _starting
        _running = false
        _starting = false
        _startGeneration &+= 1
        _captureStopWorkItem?.cancel()
        _captureStopWorkItem = nil
        _captureStarting = false
        _videoConfig = nil
        let sessions = Array(_sessions.values)
        _sessions.removeAll()
        _urls = []
        _token = ""
        _lastError = nil
        _stats = RemoteStatsCounter()
        lock.unlock()
        guard hadState || removeState else { return }
        stopTimers()
        for session in sessions { session.close(code: 1001, reason: "host stopped") }
        if hadState { capture.stop() }
        server.stop()
        injector.resetPressed()
        if removeState {
            try? FileManager.default.removeItem(at: RemoteHostPaths.stateFile)
        }
    }

    /// App 退出时同步清理（避免异步队列来不及执行）。
    func shutdown() {
        stopInternal(removeState: true)
    }

    func refreshToken() {
        lock.lock()
        let running = _running
        let oldSessions = Array(_sessions.values)
        _sessions.removeAll()
        if running { _token = RemoteNetworkInfo.makeToken() } else { _token = "" }
        lock.unlock()
        for session in oldSessions { session.close(code: 1008, reason: "token refreshed") }
        if running {
            capture.requestKeyframe()
            refreshURLs()
            writeStateFile()
        }
        notifyState()
    }

    private func hasClients() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !_sessions.isEmpty
    }

    // MARK: - 地址与二维码

    private func refreshURLs() {
        lock.lock()
        let token = _token
        let port = _config.port
        let running = _running
        lock.unlock()
        guard running, !token.isEmpty else {
            lock.lock(); _urls = []; lock.unlock()
            return
        }
        var urls: [RemoteAccessURL] = []
        var lanIPs = Set<String>()
        for item in RemoteNetworkInfo.ipv4Addresses() {
            if item.ip.hasPrefix("169.254.") || item.ip.hasPrefix("100.") { continue }
            guard RemoteNetworkInfo.isPrivateOrLocal(item.ip), !lanIPs.contains(item.ip) else { continue }
            lanIPs.insert(item.ip)
            urls.append(RemoteAccessURL(label: "局域网 · \(item.name)", url: "https://\(item.ip):\(port)/?t=\(token)", kind: "lan"))
        }
        if let ts = RemoteNetworkInfo.tailscaleInfo() {
            if !ts.dnsName.isEmpty {
                urls.append(RemoteAccessURL(label: "Tailscale", url: "https://\(ts.dnsName):\(port)/?t=\(token)", kind: "tailscale"))
            } else if let ip = ts.ips.first(where: { $0.contains(".") }) ?? ts.ips.first {
                let host = ip.contains(":") ? "[\(ip)]" : ip
                urls.append(RemoteAccessURL(label: "Tailscale", url: "https://\(host):\(port)/?t=\(token)", kind: "tailscale"))
            }
        }
        urls.append(RemoteAccessURL(label: "本机回环", url: "https://127.0.0.1:\(port)/?t=\(token)", kind: "loopback"))
        lock.lock()
        _urls = urls
        lock.unlock()
    }

    /// 首选连接地址（二维码内容）：优先局域网，其次 Tailscale，最后回环。
    func primaryURL() -> String? {
        lock.lock(); defer { lock.unlock() }
        return _urls.first?.url
    }

    func qrImage(for string: String, side: CGFloat = 220) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, side / max(output.extent.width, output.extent.height))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: - 定时器 / 状态文件

    private func startTimers() {
        stopTimers()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tickStats()
            }
            timer.tolerance = 0.2
            self._statsTimer = timer
        }
    }

    private func stopTimers() {
        DispatchQueue.main.async { [weak self] in
            self?._statsTimer?.invalidate()
            self?._statsTimer = nil
        }
    }

    private func tickStats() {
        lock.lock()
        let running = _running
        let frames = _stats.framesWindow
        let bytes = _stats.bytesWindow
        _stats.framesWindow = 0
        _stats.bytesWindow = 0
        if running {
            _stats.fps = Double(frames)
            _stats.kbps = Double(bytes * 8) / 1000.0
        }
        lock.unlock()
        guard running else { return }
        writeStateFile()
        notifyState()
    }

    private func writeStateFile() {
        RemoteHostPaths.ensureDir()
        let snap = snapshot()
        guard let data = try? JSONEncoder().encode(snap) else { return }
        let url = RemoteHostPaths.stateFile
        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // 状态文件仅用于 CLI 读取，不影响主流程
        }
    }

    // MARK: - HTTP 路由

    private func handleHTTP(_ request: RemoteHTTPRequest) -> RemoteHTTPResponse {
        lock.lock()
        let cfg = _config
        let running = _running
        lock.unlock()
        if !cfg.allowPublicAccess && !RemoteNetworkInfo.isPrivateOrLocal(request.remoteIP) {
            return .json(["error": "仅允许回环 / 局域网 / Tailscale 等私有网络地址访问被控端"], status: 403)
        }
        guard request.method == "GET" || request.method == "HEAD" else {
            return .text("Method Not Allowed", status: 405)
        }
        switch request.path {
        case "/", "/index.html":
            return .html(RemoteViewerPage.html)
        case "/api/status":
            return .json(statusJSON(running: running))
        case "/healthz":
            return .text("ok")
        case "/favicon.ico":
            return .empty()
        default:
            return .text("Not Found", status: 404)
        }
    }

    private func statusJSON(running: Bool) -> [String: Any] {
        let snap = snapshot()
        return [
            "app": "SnipRight Remote Host",
            "version": RemoteHostConstants.appVersion,
            "protocol": RemoteHostConstants.protocolVersion,
            "host": snap.hostName,
            "running": running,
            "requiresToken": true,
            "displays": snap.displays.map { ["id": $0.id, "name": $0.name, "width": $0.width, "height": $0.height, "isMain": $0.isMain] },
        ]
    }

    // MARK: - WebSocket 会话

    private func handleWebSocket(_ request: RemoteHTTPRequest, _ ws: RemoteWSConnection) {
        lock.lock()
        let token = _token
        let running = _running
        let cfg = _config
        lock.unlock()
        let provided = request.query["t"] ?? ""
        let authorized = running && !token.isEmpty && constantTimeEquals(provided, token)
        if !authorized {
            ws.sendJSON(["type": "error", "code": "unauthorized", "message": "配对令牌无效或已过期，请重新扫描被控端二维码"])
            ws.close(code: 4401, reason: "unauthorized")
            return
        }
        if !cfg.allowPublicAccess && !RemoteNetworkInfo.isPrivateOrLocal(request.remoteIP) {
            ws.sendJSON(["type": "error", "code": "forbidden", "message": "仅允许私有网络地址访问"])
            ws.close(code: 4403, reason: "forbidden")
            return
        }
        let session = RemoteHostSession(ws: ws, remoteIP: request.remoteIP ?? "unknown", controller: self)
        lock.lock()
        _sessions[session.id] = session
        lock.unlock()
        session.start()
        sessionDidOpen(session)
    }

    private func sessionDidOpen(_ session: RemoteHostSession) {
        let pendingStop = lock.withLock { () -> DispatchWorkItem? in
            let item = _captureStopWorkItem
            _captureStopWorkItem = nil
            return item
        }
        pendingStop?.cancel()
        startCaptureIfNeeded()
        writeStateFile()
        notifyState()
    }

    func sessionDidClose(_ session: RemoteHostSession) {
        lock.lock()
        _sessions.removeValue(forKey: session.id)
        let remaining = _sessions.count
        let running = _running
        if remaining == 0 && running {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillEmpty = self._sessions.isEmpty
                self._captureStopWorkItem = nil
                self.lock.unlock()
                if stillEmpty {
                    self.capture.stop()
                    self.lock.lock()
                    self._videoConfig = nil
                    self._stats.fps = 0
                    self._stats.kbps = 0
                    self.lock.unlock()
                    self.injector.resetPressed()
                    self.notifyState()
                    self.writeStateFile()
                }
            }
            _captureStopWorkItem?.cancel()
            _captureStopWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
        }
        lock.unlock()
        writeStateFile()
        notifyState()
    }

    func helloMessage(for session: RemoteHostSession) -> [String: Any] {
        let snap = snapshot()
        return [
            "type": "hello",
            "host": snap.hostName,
            "version": snap.version,
            "protocol": RemoteHostConstants.protocolVersion,
            "allowInput": allowInput(),
            "accessibilityGranted": AXIsProcessTrusted(),
            "selectedDisplayID": snap.selectedDisplayID.map { Int($0) } ?? 0,
            "displays": snap.displays.map {
                ["id": Int($0.id), "name": $0.name, "width": $0.width, "height": $0.height, "isMain": $0.isMain] as [String: Any]
            },
        ]
    }

    func currentVideoConfig() -> RemoteVideoConfigPayload? {
        lock.lock(); defer { lock.unlock() }
        return _videoConfig
    }

    func videoConfigMessage(_ payload: RemoteVideoConfigPayload) -> [String: Any] {
        [
            "type": "video-config",
            "codec": payload.codecString,
            "codecKind": payload.codec.rawValue,
            "description": payload.description.base64EncodedString(),
            "width": payload.width,
            "height": payload.height,
            "fps": payload.fps,
            "bitrate": payload.bitrate,
        ]
    }

    // MARK: - 采集与分发

    /// 屏幕录制权限刚授予后，浏览器端轮询 permissions 时尝试恢复采集（无需重启 App）。
    func retryCaptureIfNeeded() {
        guard CGPreflightScreenCaptureAccess() else { return }
        lock.lock()
        let hasClients = !_sessions.isEmpty
        let running = _running
        lock.unlock()
        guard running, hasClients else { return }
        startCaptureIfNeeded()
    }

    private func startCaptureIfNeeded() {
        lock.lock()
        _captureStopWorkItem?.cancel()
        _captureStopWorkItem = nil
        if _captureStarting || !_running {
            lock.unlock()
            return
        }
        if capture.isRunning {
            lock.unlock()
            capture.requestKeyframe()
            return
        }
        _captureStarting = true
        let cfg = _config
        let displayID = _selectedDisplayID
        let mode = _mode
        lock.unlock()
        beginCapture(config: cfg, displayID: displayID, mode: mode)
    }

    private func beginCapture(config cfg: RemoteHostConfig, displayID: CGDirectDisplayID, mode: RemoteStreamMode) {
        capture.start(displayID: displayID, config: cfg, mode: mode) { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            self._captureStarting = false
            let running = self._running
            let hasClients = !self._sessions.isEmpty
            self.lock.unlock()
            guard running else { return }
            switch result {
            case .success:
                self.injector.setDisplay(displayID)
                self.lock.lock()
                self._lastError = nil
                self.lock.unlock()
                self.notifyState()
                self.writeStateFile()
            case .failure(let error):
                if let hostError = error as? RemoteHostError, hostError.message == "已取消" { return }
                let message = self.describeCaptureError(error)
                self.setLastError(message)
                if hasClients { self.broadcastSystemError(message) }
            }
        }
    }

    private func restartCapture() {
        lock.lock()
        let running = _running
        let cfg = _config
        let displayID = _selectedDisplayID
        let mode = _mode
        lock.unlock()
        guard running else { return }
        capture.stop()
        lock.lock()
        _videoConfig = nil
        _captureStarting = true
        lock.unlock()
        beginCapture(config: cfg, displayID: displayID, mode: mode)
    }

    private func describeCaptureError(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" || nsError.code == -3801 || nsError.code == -3807 {
            return "无法采集屏幕：请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中为 SnipHelper 授权，然后重新开启被控端服务（错误 \(nsError.code)）"
        }
        return "无法采集屏幕：\(error.localizedDescription)"
    }

    private func captureDidOutputConfig(_ payload: RemoteVideoConfigPayload) {
        lock.lock()
        _videoConfig = payload
        let sessions = Array(_sessions.values)
        lock.unlock()
        let message = videoConfigMessage(payload)
        for session in sessions {
            session.sendJSON(message)
        }
        notifyState()
    }

    private func captureDidEncode(_ data: Data, keyframe: Bool, pts: UInt64) {
        var packet = Data(capacity: data.count + 10)
        packet.append(0x01)
        packet.append(keyframe ? 0x01 : 0x00)
        var timestamp = pts.bigEndian
        withUnsafeBytes(of: &timestamp) { packet.append(contentsOf: $0) }
        packet.append(data)

        lock.lock()
        let sessions = Array(_sessions.values)
        if !sessions.isEmpty {
            _stats.framesWindow += 1
            _stats.bytesWindow += data.count
        }
        lock.unlock()
        for session in sessions {
            session.sendVideo(packet)
        }
    }

    private func broadcastSystemError(_ message: String) {
        lock.lock()
        let sessions = Array(_sessions.values)
        lock.unlock()
        for session in sessions {
            session.sendJSON(["type": "error", "code": "capture", "message": message])
        }
    }

    func requestKeyframeFromClient() {
        capture.requestKeyframe()
    }

    func setMode(_ mode: RemoteStreamMode) {
        lock.lock()
        _mode = mode
        lock.unlock()
        capture.updateMode(mode)
        notifyState()
    }

    func allowInput() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return _config.allowInput
    }

    func allowClipboard() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return _config.allowClipboard
    }

    func selectDisplay(_ displayID: CGDirectDisplayID) {
        lock.lock()
        let valid = _displays.isEmpty || _displays.contains(where: { $0.id == displayID })
        guard valid, _selectedDisplayID != displayID else {
            lock.unlock()
            return
        }
        _selectedDisplayID = displayID
        let hasClients = !_sessions.isEmpty
        lock.unlock()
        if hasClients {
            restartCapture()
        }
        notifyState()
        writeStateFile()
    }

    // MARK: - 工具

    private func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}

private extension NSRecursiveLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}