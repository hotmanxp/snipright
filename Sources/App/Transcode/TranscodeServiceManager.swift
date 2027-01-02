import Foundation
import Darwin

/// ZaiHelper 托管的 VT-FRC 视频插帧（转码）服务状态。
enum TranscodeServiceState: Equatable {
    case stopped
    case starting
    case running(port: Int, pid: Int32?, external: Bool)
    case failed(String)
}

/// 转码服务（VT-FRC 视频插帧控制台）管理器：
/// - 随 ZaiHelper 启动 `~/soft/vt-ui/serve.py`（可用 TranscodeConfig 配置开关/端口/目录）
/// - 关闭 / 退出应用时终止自己拉起的子进程；如果端口上已经跑着外部启动的同一服务，只接管状态不重复启动
/// - 子进程异常退出时自动重启（最多 3 次），并把输出写入 Application Support/ZaiHelper/Logs/transcode-serve.log
final class TranscodeServiceManager: ObservableObject {
    static let shared = TranscodeServiceManager()

    @Published private(set) var state: TranscodeServiceState = .stopped
    /// 当前服务的局域网访问地址（运行中才有值）
    @Published private(set) var localURLs: [String] = []

    private var config = TranscodeConfig()
    private var appliedKey = ""
    private var process: Process?
    private var logHandle: FileHandle?
    private var startPollItem: DispatchWorkItem?
    private var restartItem: DispatchWorkItem?
    private var externalWatchItem: DispatchWorkItem?
    private var restartAttempts = 0
    private var isShuttingDown = false

    private static let maxRestartAttempts = 3

    private init() {}

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var activePort: Int {
        if case .running(let port, _, _) = state { return port }
        return config.port
    }

    /// 本机访问地址（免 PIN）
    var localConsoleURL: URL? {
        URL(string: "http://127.0.0.1:\(activePort)/")
    }

    var logFileURL: URL {
        ConfigStore.appSupportURL.appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("transcode-serve.log")
    }

    // MARK: - 配置 / 生命周期

    func applyConfig(_ newConfig: TranscodeConfig) {
        if Thread.isMainThread {
            _applyConfig(newConfig)
        } else {
            DispatchQueue.main.async { [weak self] in self?._applyConfig(newConfig) }
        }
    }

    /// 手动重启（端口占用 / 崩溃后恢复）
    func retry() {
        onMain { [weak self] in
            guard let self else { return }
            self._applyConfig(self.config, force: true)
        }
    }

    func shutdown() {
        onMain { [weak self] in
            guard let self else { return }
            self.isShuttingDown = true
            self.cancelRestart()
            self.stopCurrentProcess()
            self.updateLocalURLs(port: nil)
            self.state = .stopped
        }
    }

    private func _applyConfig(_ newConfig: TranscodeConfig, force: Bool = false) {
        var normalized = newConfig
        normalized.clamp()
        config = normalized
        let dir = Self.expandedDirectory(normalized.directory)
        let key = normalized.enabled ? "on|\(dir.path)|\(normalized.port)" : "off"
        guard force || key != appliedKey else { return }
        appliedKey = key
        isShuttingDown = false
        restartAttempts = 0
        cancelRestart()
        stopCurrentProcess()
        updateLocalURLs(port: nil)
        if normalized.enabled {
            startService()
        } else {
            state = .stopped
        }
    }

    // MARK: - 启动 / 停止

    private func startService() {
        guard config.enabled, !isShuttingDown else { return }
        let port = config.port
        let dir = Self.expandedDirectory(config.directory)
        let script = dir.appendingPathComponent("serve.py")
        guard FileManager.default.fileExists(atPath: script.path) else {
            state = .failed("未找到 \(script.path)，请确认转码服务目录")
            return
        }
        // 端口上已经有服务在监听：先确认是不是同一个 VT-FRC 控制台，避免误判 / 重复启动
        if Self.isPortOpen(port) {
            state = .starting
            probeExistingService(port: port) { [weak self] isTranscode in
                guard let self, !self.isShuttingDown, self.config.enabled == true, self.config.port == port else { return }
                if isTranscode {
                    self.restartAttempts = 0
                    self.updateLocalURLs(port: port)
                    self.state = .running(port: port, pid: nil, external: true)
                    self.scheduleExternalWatch(port: port)
                } else {
                    self.state = .failed("端口 \(port) 已被其他程序占用，请修改转码服务端口")
                }
            }
            return
        }
        guard let python = Self.pythonExecutable() else {
            state = .failed("找不到 python3，无法启动转码服务")
            return
        }
        let log = openLogHandle()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = [script.path, String(port)]
        proc.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        proc.environment = env
        if let log {
            proc.standardOutput = log
            proc.standardError = log
        } else {
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }
        proc.standardInput = FileHandle.nullDevice
        proc.terminationHandler = { [weak self, weak proc] _ in
            let status = proc?.terminationStatus ?? -1
            DispatchQueue.main.async {
                self?.processDidExit(proc, status: status)
            }
        }
        do {
            try proc.run()
        } catch {
            closeLogHandle()
            state = .failed("启动转码服务失败：\(error.localizedDescription)")
            return
        }
        process = proc
        state = .starting
        waitForListening(proc: proc, port: port, attempt: 0)
    }

    private func waitForListening(proc: Process, port: Int, attempt: Int) {
        guard process === proc else { return }
        guard proc.isRunning else { return }
        if Self.isPortOpen(port) {
            restartAttempts = 0
            updateLocalURLs(port: port)
            state = .running(port: port, pid: proc.processIdentifier, external: false)
            return
        }
        if attempt >= 40 {
            stopCurrentProcess()
            state = .failed("转码服务启动超时（端口 \(port) 未开始监听），请查看日志")
            return
        }
        let item = DispatchWorkItem { [weak self, weak proc] in
            guard let self, let proc else { return }
            self.waitForListening(proc: proc, port: port, attempt: attempt + 1)
        }
        startPollItem?.cancel()
        startPollItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func processDidExit(_ exited: Process?, status: Int32) {
        guard let exited, process === exited else { return }
        process = nil
        closeLogHandle()
        startPollItem?.cancel()
        updateLocalURLs(port: nil)
        guard !isShuttingDown, config.enabled else {
            state = .stopped
            return
        }
        restartAttempts += 1
        if restartAttempts <= Self.maxRestartAttempts {
            state = .failed("转码服务已退出（退出码 \(status)），正在自动重启（\(restartAttempts)/\(Self.maxRestartAttempts)）…")
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isShuttingDown, self.config.enabled else { return }
                self.startService()
            }
            restartItem?.cancel()
            restartItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
        } else {
            state = .failed("转码服务多次异常退出（退出码 \(status)），请查看日志或点「重启服务」")
        }
    }

    /// 外部已启动的实例如果中途退出，ZaiHelper 接手自己拉起一份，保证服务一直可用。
    private func scheduleExternalWatch(port: Int) {
        externalWatchItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard case .running(let activePort, nil, true) = self.state, activePort == port else { return }
            guard self.config.enabled, !self.isShuttingDown else { return }
            if Self.isPortOpen(port) {
                self.scheduleExternalWatch(port: port)
            } else {
                self.state = .starting
                self.startService()
            }
        }
        externalWatchItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
    }

    private func stopCurrentProcess() {
        startPollItem?.cancel()
        startPollItem = nil
        externalWatchItem?.cancel()
        externalWatchItem = nil
        let old = process
        process = nil
        closeLogHandle()
        guard let old else { return }
        old.terminationHandler = nil
        if old.isRunning {
            old.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if old.isRunning {
                    kill(old.processIdentifier, SIGKILL)
                }
            }
        }
    }

    private func cancelRestart() {
        restartItem?.cancel()
        restartItem = nil
    }

    private func updateLocalURLs(port: Int?) {
        guard let port else {
            if !localURLs.isEmpty { localURLs = [] }
            return
        }
        let urls = LanShareUtils.localIPv4Addresses().map { "http://\($0.ip):\(port)/" }
        if urls != localURLs { localURLs = urls }
    }

    // MARK: - 探测

    private func probeExistingService(port: Int, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/") else {
            completion(false)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let ok: Bool = {
                guard let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode),
                      let data, let text = String(data: data, encoding: .utf8) else { return false }
                return text.contains("VT-FRC")
            }()
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    private static func isPortOpen(_ port: Int) -> Bool {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { close(sock) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(sock, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    // MARK: - 工具

    private static func expandedDirectory(_ raw: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (trimmed.isEmpty ? "~/soft/vt-ui" : trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func pythonExecutable() -> String? {
        let candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func openLogHandle() -> FileHandle? {
        let url = logFileURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 日志超过 2MB 时轮转一份，避免无限增长
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 2 * 1024 * 1024 {
            let old = url.appendingPathExtension("old")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? handle.seekToEnd()
        logHandle = handle
        return handle
    }

    private func closeLogHandle() {
        try? logHandle?.close()
        logHandle = nil
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread {
            body()
        } else {
            DispatchQueue.main.async(execute: body)
        }
    }
}
