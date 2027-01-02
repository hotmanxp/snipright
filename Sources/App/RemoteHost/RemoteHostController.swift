import Foundation
import AppKit
import Network
import CoreImage
import Security
import IOKit.pwr_mgt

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

/// 被控端托管的终端会话快照（设置页 / state.json / CLI 展示用）
struct RemoteTerminalSnapshot: Codable, Equatable, Identifiable {
    var sid: Int
    var name: String
    var alive: Bool
    var cols: Int
    var rows: Int
    var shell: String
    var createdAt: Double
    var lastActivityAt: Double
    var exitCode: Int?
    var attached: Int
    var id: Int { sid }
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
    var allowTerminal: Bool = true
    var terminalSessions: [RemoteTerminalSnapshot] = []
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
    private var _clientFrameRateOverride: Int?
    private var _clientMaxDimensionOverride: Int?
    private var _clientCodecOverride: RemoteVideoCodec?
    private var _clientBitrateOverride: Int?
    private var _pendingStreamRestart = false
    private var _policyLockOnEnd = false
    private var _policyMuteHost = false
    private var _mutedByController = false
    private var _mutedOriginalState = false
    private var _selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private var _displays: [RemoteDisplayDescriptor] = []
    private var _stats = RemoteStatsCounter()
    private var _captureStarting = false
    private var _captureStopWorkItem: DispatchWorkItem?
    private var _statsTimer: Timer?
    private var _startGeneration: UInt64 = 0
    private var _listenerFailureHandled = false
    private var _captureRecoveryWorkItem: DispatchWorkItem?
    private var _displaySleepAssertion: IOPMAssertionID = 0
    private var _activityTimer: DispatchSourceTimer?
    private var _displayObserverTokens: [NSObjectProtocol] = []

    private let server = RemoteHTTPServer()
    private let capture = RemoteCaptureEngine()
    private let injector = RemoteInputInjector.shared
    /// 远程终端会话注册表（被控端托管的 PTY 会话，独立于屏幕控制会话）
    let terminals = RemoteTerminalManager()
    private var _terminalConnections: [UUID: RemoteTerminalConnection] = [:]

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
            guard let self else { return }
            self.setLastError(message)
            self.broadcastSystemError(message)
            // 显示器休眠 / 唤醒后 SCStream 可能被系统停掉：有控制端在线时自动重建采集，避免一直黑屏断流。
            self.scheduleCaptureRecovery(after: 0.8)
        }

        let center = NotificationCenter.default
        _displayObserverTokens.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshDisplays()
        })
        // 显示器休眠/重连后 SCDisplay ID 会变化（例如 25 → 28），旧 ID 失效会导致采集失败、鼠标坐标落到 (0,0)。
        // 唤醒和分辨率/显示器变化时都重新枚举显示器并自动纠正选中项。
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        _displayObserverTokens.append(workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshDisplays(forceRestart: true)
        })
        _displayObserverTokens.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshDisplays(forceRestart: true)
        })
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
        let configuredCodec = _clientCodecOverride ?? _config.codec
        let allowTerminal = _config.allowTerminal
        lock.unlock()
        let terminalSnapshots: [RemoteTerminalSnapshot] = terminals.listSnapshots().map { d in
            RemoteTerminalSnapshot(
                sid: d["sid"] as? Int ?? 0,
                name: d["name"] as? String ?? "",
                alive: d["alive"] as? Bool ?? false,
                cols: d["cols"] as? Int ?? 0,
                rows: d["rows"] as? Int ?? 0,
                shell: d["shell"] as? String ?? "zsh",
                createdAt: d["createdAt"] as? Double ?? 0,
                lastActivityAt: d["lastActivityAt"] as? Double ?? 0,
                exitCode: d["exitCode"] as? Int,
                attached: d["attached"] as? Int ?? 0
            )
        }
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
            updatedAt: Date().timeIntervalSince1970,
            allowTerminal: allowTerminal,
            terminalSessions: terminalSnapshots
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
        if old.allowTerminal && !cfg.allowTerminal {
            closeTerminalConnections()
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

            self.terminals.startLocalServer()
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
        resetRemoteSessionState(lockAfterEnd: false)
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
        closeTerminalConnections()
        resetRemoteSessionState(lockAfterEnd: false)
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
        _captureRecoveryWorkItem?.cancel()
        _captureRecoveryWorkItem = nil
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
        closeTerminalConnections()
        terminals.killAll()
        terminals.stopLocalServer()
        if hadState { capture.stop() }
        server.stop()
        stopRemoteSessionKeepAwake()
        injector.resetPressed()
        resetRemoteSessionState(lockAfterEnd: false)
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
        closeTerminalConnections()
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
        case "/api/update/check":
            guard updateRequestAuthorized(request) else {
                return .json(["error": "配对令牌无效或已过期"], status: 401)
            }
            guard let pkg = AppUpdateStore.currentPackage() else {
                return .json(["error": "尚未发布 lan-agent 更新包"], status: 404)
            }
            return .json(updateJSON(pkg))
        case "/api/update/download":
            guard updateRequestAuthorized(request) else {
                return .json(["error": "配对令牌无效或已过期"], status: 401)
            }
            guard let pkg = AppUpdateStore.currentPackage() else {
                return .json(["error": "尚未发布 lan-agent 更新包"], status: 404)
            }
            var extra: [String: String] = [:]
            if !pkg.sha256.isEmpty { extra["X-Checksum-SHA256"] = pkg.sha256 }
            if let response = RemoteHTTPResponse.file(
                url: pkg.fileURL,
                contentType: "application/vnd.android.package-archive",
                downloadName: pkg.manifest.file,
                extraHeaders: extra
            ) {
                return response
            }
            return .json(["error": "更新包读取失败"], status: 500)
        default:
            return .text("Not Found", status: 404)
        }
    }

    /// 应用更新接口沿用被控端令牌校验：配对令牌或端口号后门令牌，仍受私有网络限制。
    private func updateRequestAuthorized(_ request: RemoteHTTPRequest) -> Bool {
        lock.lock()
        let token = _token
        let port = _config.port
        let running = _running
        lock.unlock()
        guard running, !token.isEmpty else { return false }
        let provided = request.query["t"] ?? request.headers["x-zai-token"] ?? ""
        return constantTimeEquals(provided, token) || constantTimeEquals(provided, String(port))
    }

    private func updateJSON(_ pkg: AppUpdatePackage) -> [String: Any] {
        var dict: [String: Any] = [
            "app": "lan-agent",
            "versionCode": pkg.manifest.versionCode,
            "versionName": pkg.manifest.versionName,
            "fileName": pkg.manifest.file,
            "sizeBytes": pkg.sizeBytes,
            "downloadPath": "/api/update/download",
        ]
        if !pkg.sha256.isEmpty { dict["sha256"] = pkg.sha256 }
        if let notes = pkg.manifest.notes, !notes.isEmpty { dict["notes"] = notes }
        if let publishedAt = pkg.manifest.publishedAt { dict["publishedAt"] = publishedAt }
        return dict
    }

    private func statusJSON(running: Bool) -> [String: Any] {
        let snap = snapshot()
        return [
            "app": "ZaiHelper",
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
        // 除每次启动随机生成的配对令牌外，额外接受「端口号字符串」作为固定后门令牌
        // (如 ?t=7443)，方便免扫码重连；仍受下方私有网络访问限制。
        let authorized = running && !token.isEmpty
            && (constantTimeEquals(provided, token) || constantTimeEquals(provided, String(cfg.port)))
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
        // /term：远程终端（独立于屏幕控制会话，同样复用令牌 + 私有网校验）
        if request.path == "/term" {
            handleTerminalWebSocket(request, ws)
            return
        }
        let session = RemoteHostSession(ws: ws, remoteIP: request.remoteIP ?? "unknown", controller: self)
        lock.lock()
        _sessions[session.id] = session
        lock.unlock()
        session.start()
        sessionDidOpen(session)
    }

    // MARK: - 远程终端连接

    func allowTerminal() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return _config.allowTerminal
    }

    /// 终端会话被本机（设置页）手动终止后刷新状态：写 state.json + 通知界面
    func terminalSessionsDidChange() {
        writeStateFile()
        notifyState()
    }

    private func handleTerminalWebSocket(_ request: RemoteHTTPRequest, _ ws: RemoteWSConnection) {
        let connection = RemoteTerminalConnection(ws: ws, controller: self, manager: terminals)
        lock.lock()
        _terminalConnections[connection.id] = connection
        lock.unlock()
        connection.start()
    }

    func terminalConnectionDidClose(_ id: UUID) {
        lock.lock()
        _terminalConnections.removeValue(forKey: id)
        lock.unlock()
    }

    private func closeTerminalConnections() {
        lock.lock()
        let all = Array(_terminalConnections.values)
        _terminalConnections.removeAll()
        lock.unlock()
        for c in all { c.close(code: 1001, reason: "host closed") }
    }

    private func sessionDidOpen(_ session: RemoteHostSession) {
        let pendingStop = lock.withLock { () -> DispatchWorkItem? in
            let item = _captureStopWorkItem
            _captureStopWorkItem = nil
            return item
        }
        pendingStop?.cancel()
        // 新控制端会话从被控端默认配置开始，等待客户端通过 stream-config / host-policy 下发偏好
        let isFirstSession = lock.withLock { () -> Bool in
            guard _sessions.count == 1 else { return false }
            _clientFrameRateOverride = nil
            _clientMaxDimensionOverride = nil
            _clientBitrateOverride = nil
            _clientCodecOverride = nil
            _pendingStreamRestart = false
            _policyLockOnEnd = false
            return true
        }
        _ = isFirstSession
        startRemoteSessionKeepAwake()
        startCaptureIfNeeded()
        writeStateFile()
        notifyState()
    }

    func sessionDidClose(_ session: RemoteHostSession) {
        lock.lock()
        _sessions.removeValue(forKey: session.id)
        let remaining = _sessions.count
        let running = _running
        if remaining == 0 {
            stopRemoteSessionKeepAwake()
        }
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
                    self.resetRemoteSessionState(lockAfterEnd: true)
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
            "locked": RemoteScreenLock.isLocked,
            "muted": isHostMuted(),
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
        let displayID = _selectedDisplayID
        if capture.isRunning {
            let activeID = capture.activeDisplayID
            lock.unlock()
            if activeID != displayID {
                restartCapture()
            } else {
                capture.requestKeyframe()
            }
            return
        }
        _captureStarting = true
        let cfg = effectiveCaptureConfigLocked()
        let mode = _mode
        let bitrateOverride = _clientBitrateOverride
        lock.unlock()
        beginCapture(config: cfg, displayID: displayID, mode: mode, bitrateOverride: bitrateOverride)
    }

    private func beginCapture(config cfg: RemoteHostConfig, displayID: CGDirectDisplayID, mode: RemoteStreamMode, bitrateOverride: Int?) {
        capture.start(displayID: displayID, config: cfg, mode: mode, bitrateOverride: bitrateOverride) { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            self._captureStarting = false
            let running = self._running
            let hasClients = !self._sessions.isEmpty
            self.lock.unlock()
            guard running else { return }
            switch result {
            case .success:
                // 用采集引擎实际选中的显示器（请求的 ID 失效时会回退到主显示器），避免注入坐标用到失效 ID。
                let actualDisplayID = self.capture.activeDisplayID
                self.lock.lock()
                self._selectedDisplayID = actualDisplayID
                self._lastError = nil
                self.lock.unlock()
                self.injector.setDisplay(actualDisplayID)
                let pendingRestart = self.lock.withLock { () -> Bool in
                    let pending = self._pendingStreamRestart
                    self._pendingStreamRestart = false
                    return pending
                }
                if pendingRestart {
                    // 采集启动期间收到新的 fps / 分辨率配置：按最新配置再重启一次
                    self.restartCapture()
                    return
                }
                self.notifyState()
                self.writeStateFile()
            case .failure(let error):
                self.lock.lock()
                self._pendingStreamRestart = false
                self.lock.unlock()
                if let hostError = error as? RemoteHostError, hostError.message == "已取消" { return }
                let message = self.describeCaptureError(error)
                self.setLastError(message)
                if hasClients {
                    self.broadcastSystemError(message)
                    self.scheduleCaptureRecovery(after: 1.2)
                }
            }
        }
    }

    private func restartCapture() {
        lock.lock()
        _captureRecoveryWorkItem?.cancel()
        _captureRecoveryWorkItem = nil
        let running = _running
        guard running else {
            lock.unlock()
            return
        }
        let cfg = effectiveCaptureConfigLocked()
        let displayID = _selectedDisplayID
        let mode = _mode
        let bitrateOverride = _clientBitrateOverride
        _videoConfig = nil
        _captureStarting = true
        _pendingStreamRestart = false
        lock.unlock()
        capture.stop()
        beginCapture(config: cfg, displayID: displayID, mode: mode, bitrateOverride: bitrateOverride)
    }

    /// 重新枚举显示器（显示器休眠/唤醒、插拔、改分辨率后 SCDisplay ID 可能变化），
    /// 若缓存的选中项失效则切到当前主显示器；有控制端在线时按需重启采集。
    private func refreshDisplays(forceRestart: Bool = false) {
        RemoteCaptureEngine.listDisplays { [weak self] displays in
            guard let self, !displays.isEmpty else { return }
            self.lock.lock()
            self._displays = displays
            var selectionChanged = false
            if !displays.contains(where: { $0.id == self._selectedDisplayID }),
               let target = displays.first(where: { $0.isMain }) ?? displays.first {
                self._selectedDisplayID = target.id
                selectionChanged = true
            }
            let selected = self._selectedDisplayID
            let running = self._running
            let hasClients = !self._sessions.isEmpty
            let starting = self._captureStarting
            self.lock.unlock()
            let captureRunning = self.capture.isRunning
            let activeID = self.capture.activeDisplayID
            if running && hasClients {
                let needsRestart = forceRestart || selectionChanged || (captureRunning && activeID != selected)
                if needsRestart && !starting {
                    self.restartCapture()
                } else if !captureRunning && !starting {
                    self.startCaptureIfNeeded()
                } else if captureRunning {
                    self.capture.requestKeyframe()
                }
            } else {
                self.injector.setDisplay(selected)
            }
            self.notifyState()
            self.writeStateFile()
        }
    }

    /// 采集失败/被系统停止后的自动恢复：延迟后检查是否仍有控制端在线，重新枚举显示器并重启采集。
    private func scheduleCaptureRecovery(after delay: TimeInterval) {
        lock.lock()
        _captureRecoveryWorkItem?.cancel()
        guard _running else {
            _captureRecoveryWorkItem = nil
            lock.unlock()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self._captureRecoveryWorkItem = nil
            let running = self._running
            let hasClients = !self._sessions.isEmpty
            let starting = self._captureStarting
            self.lock.unlock()
            guard running, hasClients, !starting else { return }
            if self.capture.isRunning {
                self.capture.requestKeyframe()
            } else {
                self.refreshDisplays(forceRestart: true)
            }
        }
        _captureRecoveryWorkItem = item
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// 有控制端在线期间的防休眠保活：
    /// 1. 持有「阻止显示器空闲睡眠」断言；
    /// 2. 每 15 秒声明一次用户活动（IOPMAssertionDeclareUserActivity）——锁屏状态下 loginwindow 的空闲计时
    ///    不受普通断言约束（实测会被 requestDisplayIdle 关掉显示器），定期声明用户活动既重置空闲计时，
    ///    也能在显示器休眠时把它唤醒，避免远程画面黑屏断流。
    private func startRemoteSessionKeepAwake() {
        acquireDisplaySleepAssertion()
        declareRemoteUserActivity()
        lock.lock()
        let exists = _activityTimer != nil
        lock.unlock()
        guard !exists else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 15.0, repeating: 15.0, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            self?.declareRemoteUserActivity()
        }
        timer.activate()
        lock.lock()
        _activityTimer = timer
        lock.unlock()
    }

    private func stopRemoteSessionKeepAwake() {
        releaseDisplaySleepAssertion()
        lock.lock()
        let timer = _activityTimer
        _activityTimer = nil
        lock.unlock()
        timer?.cancel()
    }

    private func declareRemoteUserActivity() {
        var assertionID: IOPMAssertionID = 0
        _ = IOPMAssertionDeclareUserActivity("ZaiHelper 远程控制中：保持会话活跃" as CFString, kIOPMUserActiveLocal, &assertionID)
    }

    private func acquireDisplaySleepAssertion() {
        lock.lock()
        let already = _displaySleepAssertion != 0
        lock.unlock()
        guard !already else { return }
        var assertionID: IOPMAssertionID = 0
        let reason = "ZaiHelper 远程控制中：保持显示器唤醒" as CFString
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )
        guard status == kIOReturnSuccess else { return }
        lock.lock()
        if _displaySleepAssertion == 0 {
            _displaySleepAssertion = assertionID
        } else {
            lock.unlock()
            IOPMAssertionRelease(assertionID)
            return
        }
        lock.unlock()
    }

    private func releaseDisplaySleepAssertion() {
        lock.lock()
        let id = _displaySleepAssertion
        _displaySleepAssertion = 0
        lock.unlock()
        if id != 0 { IOPMAssertionRelease(id) }
    }

    private func describeCaptureError(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" || nsError.code == -3801 || nsError.code == -3807 {
            return "无法采集屏幕：请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中为 ZaiHelper 授权，然后重新开启被控端服务（错误 \(nsError.code)）"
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

    // MARK: - 控制端会话级画面参数 / 会话策略（UU 控制端）

    /// 不含控制端覆盖的原始配置副本。
    private func captureConfigLocked(fpsOverride: Int?, dimensionOverride: Int?, codecOverride: RemoteVideoCodec? = nil) -> RemoteHostConfig {
        var cfg = _config
        if let fpsOverride { cfg.maxFrameRate = fpsOverride }
        if let dimensionOverride { cfg.maxDimension = dimensionOverride }
        if let codecOverride { cfg.codec = codecOverride }
        return cfg
    }

    /// 当前生效的采集配置（被控端配置 + 控制端会话覆盖）。
    private func effectiveCaptureConfigLocked() -> RemoteHostConfig {
        captureConfigLocked(fpsOverride: _clientFrameRateOverride, dimensionOverride: _clientMaxDimensionOverride, codecOverride: _clientCodecOverride)
    }

    /// 控制端下发 stream-config：fps / 分辨率长边上限 / 码率(bps，0=自动) / 视频编码器。
    /// fps、分辨率或编码器变化时重启采集；仅码率变化时直接更新编码器码率。
    func applyStreamConfig(fps: Int?, maxDimension: Int?, bitrate: Int?, codec: String? = nil) {
        let allowedFPS = [30, 60, 90, 120, 144]
        let allowedDimensions = [1280, 1920, 2560, 3840]
        lock.lock()
        let oldFps = _clientFrameRateOverride
        let oldDim = _clientMaxDimensionOverride
        let oldBitrate = _clientBitrateOverride
        let oldCodec = _clientCodecOverride
        if let fps, fps > 0 {
            _clientFrameRateOverride = allowedFPS.contains(fps) ? fps : 60
        } else {
            _clientFrameRateOverride = nil
        }
        if let maxDimension, maxDimension > 0 {
            _clientMaxDimensionOverride = allowedDimensions.contains(maxDimension) ? maxDimension : 2560
        } else {
            _clientMaxDimensionOverride = nil
        }
        if let bitrate, bitrate > 0 {
            _clientBitrateOverride = min(max(bitrate, 500_000), 60_000_000)
        } else {
            _clientBitrateOverride = nil
        }
        if let codec {
            switch codec.lowercased() {
            case "hevc", "h265", "h.265": _clientCodecOverride = .hevc
            case "h264", "avc", "h.264": _clientCodecOverride = .h264
            default: break
            }
        }
        let oldCfg = captureConfigLocked(fpsOverride: oldFps, dimensionOverride: oldDim, codecOverride: oldCodec)
        let newCfg = effectiveCaptureConfigLocked()
        let streamChanged = oldCfg.maxFrameRate != newCfg.maxFrameRate
            || oldCfg.maxDimension != newCfg.maxDimension
            || oldCfg.codec != newCfg.codec
        let bitrateChanged = oldBitrate != _clientBitrateOverride
        let running = _running
        let hasClients = !_sessions.isEmpty
        let starting = _captureStarting
        if streamChanged && running && hasClients && starting {
            _pendingStreamRestart = true
        }
        let newBitrateOverride = _clientBitrateOverride
        lock.unlock()
        guard running, hasClients else { return }
        if streamChanged {
            if starting {
                // 采集正在启动，等 beginCapture 成功后按最新配置重启（_pendingStreamRestart）
                return
            }
            restartCapture()
        } else if bitrateChanged {
            capture.setBitrateOverride(newBitrateOverride)
        }
    }

    /// 控制端下发 host-policy：远程结束后是否锁屏、远程期间是否静音被控端。
    func applyHostPolicy(lockOnEnd: Bool, muteHost: Bool) {
        lock.lock()
        _policyLockOnEnd = lockOnEnd
        if muteHost {
            if !_mutedByController {
                let original = RemoteSystemAudio.isMuted()
                _mutedOriginalState = original
                _mutedByController = true
                if !original {
                    RemoteSystemAudio.setMuted(true)
                }
            }
            _policyMuteHost = true
        } else {
            _policyMuteHost = false
            if _mutedByController {
                let original = _mutedOriginalState
                _mutedByController = false
                _mutedOriginalState = false
                RemoteSystemAudio.setMuted(original)
            }
        }
        lock.unlock()
        broadcastMuteState()
    }

    /// 控制端手动切换「声音」快捷键：直接设置被控端静音状态，并接管此前的策略静音恢复逻辑。
    func setHostMuted(_ muted: Bool) {
        RemoteSystemAudio.setMuted(muted)
        lock.lock()
        if _mutedByController {
            _mutedByController = false
            _mutedOriginalState = false
            _policyMuteHost = false
        }
        lock.unlock()
        broadcastMuteState()
    }

    func isHostMuted() -> Bool {
        RemoteSystemAudio.isMuted()
    }

    func broadcastMuteState() {
        let muted = RemoteSystemAudio.isMuted()
        lock.lock()
        let sessions = Array(_sessions.values)
        lock.unlock()
        for session in sessions {
            session.sendJSON(["type": "mute-state", "muted": muted])
        }
    }

    /// 清理控制端会话级状态：重置 fps/分辨率/码率覆盖；按需恢复被控端原静音状态；
    /// lockAfterEnd 为 true 且客户端开启了「远程结束后锁屏」时发送锁屏快捷键。
    private func resetRemoteSessionState(lockAfterEnd: Bool) {
        lock.lock()
        _clientFrameRateOverride = nil
        _clientMaxDimensionOverride = nil
        _clientBitrateOverride = nil
        _clientCodecOverride = nil
        _pendingStreamRestart = false
        let shouldLock = lockAfterEnd && _policyLockOnEnd
        _policyLockOnEnd = false
        _policyMuteHost = false
        let restoreMute = _mutedByController
        let originalMute = _mutedOriginalState
        _mutedByController = false
        _mutedOriginalState = false
        lock.unlock()
        if restoreMute {
            RemoteSystemAudio.setMuted(originalMute)
        }
        if shouldLock && !RemoteScreenLock.isLocked {
            injector.lockScreen()
        }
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