import Foundation
import Darwin

/// 一个被控端托管的终端会话：PTY（forkpty）+ 读循环 + 回放环 + 订阅广播。
///
/// 对齐 UU 远程「终端」的模型：
///   - 会话常驻 SnipHelper 进程，控制端断开/退出页面只 detach，不杀会话；
///   - 重连 attach 时把 ring buffer 里的历史输出整段回放，再接着推实时输出；
///   - 同一次 PTY 可以同时被手机（WebSocket）和本机 `SnipHelper term attach`（Unix socket）接入，
///     任何一端敲的字都会进同一个 PTY —— 也就是「手机和电脑看到的是同一个会话」。
final class RemoteTerminalSession {

    let sid: UInt32
    private(set) var name: String
    let shell: String
    let createdAt = Date()

    private(set) var cols: Int
    private(set) var rows: Int
    private(set) var alive = false
    private(set) var exitCode: Int32?

    private var masterFD: Int32 = -1
    private var pid: pid_t = 0
    private let queue = DispatchQueue(label: "com.snipright.remote.term.session")
    private let queueKey = DispatchSpecificKey<Int>()
    private var readSource: DispatchSourceRead?
    private var scrollback = Data()
    private let scrollbackLimit = 512 * 1024
    private var outputSeq: UInt32 = 0
    private var lastActivityAt = Date()
    private var subscribers: [UUID: (UInt32, Data) -> Void] = [:]
    private var exitSubscribers: [UUID: (Int32?) -> Void] = [:]
    private var finished = false

    init(sid: UInt32, name: String, shell: String, cols: Int, rows: Int) {
        self.sid = sid
        self.name = name
        self.shell = shell
        self.cols = max(20, min(cols, 500))
        self.rows = max(5, min(rows, 200))
        queue.setSpecific(key: queueKey, value: 1)
    }

    private func onQueue<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return body() }
        return queue.sync(execute: body)
    }

    // MARK: - 启动

    /// 启动 PTY 与 shell。返回 false 表示 forkpty 失败。
    func start() -> Bool {
        onQueue {
            if pid > 0 { return alive }
            let shellPath = shell == "bash" ? "/bin/bash" : "/bin/zsh"
            var env = ProcessInfo.processInfo.environment
            env["TERM"] = "xterm-256color"
            env["COLORTERM"] = "truecolor"
            if (env["LANG"] ?? "").isEmpty { env["LANG"] = "en_US.UTF-8" }
            let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            if !path.contains("/opt/homebrew/bin") {
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(path)"
            }
            env["TERM_PROGRAM"] = "SnipHelper"

            // fork 之前把所有 C 字符串/数组准备好：fork 之后子进程只做 async-signal-safe 调用。
            let pathC = strdup(shellPath)!
            let homeC = strdup(NSHomeDirectory())!
            let argv: [UnsafeMutablePointer<CChar>?] = [strdup(shellPath), strdup("-l"), nil]
            let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
            defer {
                free(pathC)
                free(homeC)
                for p in argv { if let p { free(p) } }
                for p in envp { if let p { free(p) } }
            }

            var ws = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
            var mfd: Int32 = -1
            let child = forkpty(&mfd, nil, nil, &ws)
            if child < 0 { return false }
            if child == 0 {
                _ = chdir(homeC)
                var execArgv = argv
                var execEnvp = envp
                _ = execve(pathC, &execArgv, &execEnvp)
                _exit(127)
            }

            masterFD = mfd
            pid = child
            alive = true
            lastActivityAt = Date()
            let source = DispatchSource.makeReadSource(fileDescriptor: mfd, queue: queue)
            source.setEventHandler { [weak self] in self?.drain() }
            source.setCancelHandler { close(mfd) }
            readSource = source
            source.resume()
            return true
        }
    }

    // MARK: - 读写

    private func drain() {
        guard alive, masterFD >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(masterFD, &buf, buf.count)
        if n > 0 {
            let chunk = Data(buf[0..<n])
            scrollback.append(chunk)
            if scrollback.count > scrollbackLimit {
                scrollback.removeFirst(scrollback.count - scrollbackLimit)
            }
            lastActivityAt = Date()
            outputSeq &+= 1
            let seq = outputSeq
            let subs = subscribers
            for (_, send) in subs { send(seq, chunk) }
        } else if n == 0 {
            finishLocked()
        } else {
            if errno == EAGAIN || errno == EINTR { return }
            finishLocked()
        }
    }

    private func finishLocked() {
        guard !finished else { return }
        finished = true
        alive = false
        if pid > 0 {
            var status: Int32 = 0
            let r = waitpid(pid, &status, WNOHANG)
            if r == pid {
                if (status & 0x7f) == 0 {
                    exitCode = (status >> 8) & 0xff
                } else {
                    exitCode = 128 + (status & 0x7f)
                }
            }
        }
        readSource?.cancel()
        readSource = nil
        masterFD = -1
        let exits = exitSubscribers
        exitSubscribers.removeAll()
        subscribers.removeAll()
        for (_, cb) in exits { cb(exitCode) }
    }

    // MARK: - 外部接口（线程安全）

    /// 接入一个订阅者。`onAttached(seq, replay)` 在会话队列内被调用（紧挨着回放，保证顺序不丢不乱）。
    @discardableResult
    func attach(
        clientID: UUID,
        cols: Int?,
        rows: Int?,
        output: @escaping (UInt32, Data) -> Void,
        onExit: @escaping (Int32?) -> Void,
        onAttached: @escaping (UInt32, Data) -> Void
    ) -> Bool {
        onQueue {
            guard alive else { return false }
            if let cols, let rows, cols > 0, rows > 0 {
                resizeLocked(cols: cols, rows: rows)
            }
            subscribers[clientID] = output
            exitSubscribers[clientID] = onExit
            onAttached(outputSeq, Data(scrollback))
            return true
        }
    }

    func detach(clientID: UUID) {
        onQueue {
            subscribers.removeValue(forKey: clientID)
            exitSubscribers.removeValue(forKey: clientID)
        }
    }

    func writeInput(_ data: Data) {
        guard !data.isEmpty else { return }
        onQueue {
            guard alive, masterFD >= 0 else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let n = write(masterFD, base + offset, raw.count - offset)
                    if n > 0 { offset += n; continue }
                    if errno == EINTR { continue }
                    if errno == EAGAIN { usleep(2000); continue }
                    break
                }
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        onQueue { resizeLocked(cols: cols, rows: rows) }
    }

    private func resizeLocked(cols: Int, rows: Int) {
        let c = max(20, min(cols, 500))
        let r = max(5, min(rows, 200))
        guard c != self.cols || r != self.rows else { return }
        self.cols = c
        self.rows = r
        guard masterFD >= 0 else { return }
        var ws = winsize(ws_row: UInt16(clamping: r), ws_col: UInt16(clamping: c), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(masterFD, TIOCSWINSZ, &ws)
        if pid > 0 { _ = Darwin.kill(pid, SIGWINCH) }
    }

    func rename(_ newName: String) {
        onQueue { name = newName }
    }

    /// 终止会话：SIGHUP → 1 秒后还在就 SIGKILL；退出经读循环 EOF 统一收尾。
    /// 注意：这里要强引用 self 直到收尾完成——manager 在 kill 时已把会话移出注册表，
    /// 若此时对象被释放，读循环与 exit 订阅回调都会消失，控制端就收不到 term-exit。
    func kill() {
        onQueue {
            guard alive, pid > 0 else { return }
            _ = Darwin.kill(pid, SIGHUP)
            queue.asyncAfter(deadline: .now() + 1.0) { [self] in
                if self.alive, self.pid > 0 {
                    _ = Darwin.kill(self.pid, SIGKILL)
                    self.finishLocked()
                }
            }
        }
    }

    /// 供 manager 展示的会话快照（纯字典，便于 JSON）。
    func infoDict() -> [String: Any] {
        onQueue {
            var dict: [String: Any] = [
                "sid": Int(sid),
                "name": name,
                "alive": alive,
                "cols": cols,
                "rows": rows,
                "shell": shell,
                "createdAt": createdAt.timeIntervalSince1970,
                "lastActivityAt": lastActivityAt.timeIntervalSince1970,
                "attached": subscribers.count,
            ]
            if let exitCode { dict["exitCode"] = Int(exitCode) }
            return dict
        }
    }

    var isAlive: Bool { onQueue { alive } }
}
