import Foundation
import Darwin

/// `SnipHelper term <list|new|attach|rename|kill>` 命令行入口。
/// 通过本机 Unix domain socket（`RemoteHostPaths.termSocket`，0600）与正在运行的 SnipHelper
/// 内的 `RemoteTerminalManager` 通信，操作的是与手机控制端**同一批**被控端 PTY 会话。
enum RemoteTerminalCLI {

    static func run(_ args: [String]) {
        let command = (args.first ?? "help").lowercased()
        let rest = Array(args.dropFirst())
        switch command {
        case "list", "ls":
            list()
        case "new":
            newSession(rest)
        case "attach":
            attach(rest)
        case "rename":
            rename(rest)
        case "kill":
            kill(rest)
        case "help", "--help", "-h":
            printHelp()
        default:
            fputs("未知命令：\(command)\n", stderr)
            printHelp()
            exit(2)
        }
    }

    // MARK: - 命令

    private static func list() {
        let fd = connectOrExit()
        defer { close(fd) }
        guard let response = request(fd, ["cmd": "list"]), (response["ok"] as? Bool) == true else {
            fputs("读取会话列表失败。\n", stderr)
            exit(1)
        }
        let sessions = (response["sessions"] as? [[String: Any]]) ?? []
        if sessions.isEmpty {
            print("暂无终端会话。新建：SnipHelper term new [名称]")
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        print("终端会话（\(sessions.count)/\(RemoteTerminalManager.maxSessions)）：")
        for s in sessions {
            let sid = (s["sid"] as? Int) ?? 0
            let name = (s["name"] as? String) ?? ""
            let alive = (s["alive"] as? Bool) == true
            let cols = (s["cols"] as? Int) ?? 0
            let rows = (s["rows"] as? Int) ?? 0
            let shell = (s["shell"] as? String) ?? "zsh"
            let attached = (s["attached"] as? Int) ?? 0
            let lastAt = (s["lastActivityAt"] as? Double) ?? 0
            let timeText = lastAt > 0 ? formatter.string(from: Date(timeIntervalSince1970: lastAt)) : "-"
            var line = "  #\(sid)  \(name)  \(alive ? "运行中" : "已结束")  \(cols)×\(rows)  \(shell)  接入 \(attached)  · 最后活动 \(timeText)"
            if let code = s["exitCode"] as? Int { line += "  exit=\(code)" }
            print(line)
        }
    }

    private static func newSession(_ args: [String]) {
        var name: String?
        var shell: String?
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--shell" || a == "-s" {
                i += 1
                if i < args.count { shell = args[i] }
            } else if a.hasPrefix("--shell=") {
                shell = String(a.dropFirst("--shell=".count))
            } else if !a.hasPrefix("-") && name == nil {
                name = a
            }
            i += 1
        }
        let fd = connectOrExit()
        defer { close(fd) }
        var req: [String: Any] = ["cmd": "new"]
        if let name { req["name"] = name }
        if let shell { req["shell"] = shell }
        let response = request(fd, req)
        guard let response, (response["ok"] as? Bool) == true,
              let session = response["session"] as? [String: Any] else {
            let message = (response?["error"] as? String) ?? "创建会话失败"
            fputs("创建会话失败：\(message)\n", stderr)
            exit(1)
        }
        let sid = (session["sid"] as? Int) ?? 0
        let finalName = (session["name"] as? String) ?? ""
        print("已创建会话 \(finalName)（#\(sid)）。接入：SnipHelper term attach \(finalName)")
    }

    private static func attach(_ args: [String]) {
        guard let target = args.first else {
            fputs("用法：SnipHelper term attach <会话名|#sid>\n", stderr)
            exit(2)
        }
        let fd = connectOrExit()
        var cols: Int = 120
        var rows: Int = 36
        var ws = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_col > 0, ws.ws_row > 0 {
            cols = Int(ws.ws_col)
            rows = Int(ws.ws_row)
        }
        var req: [String: Any] = ["cmd": "attach", "cols": cols, "rows": rows]
        if target.hasPrefix("#"), let n = Int(target.dropFirst()) {
            req["sid"] = n
        } else {
            req["name"] = target
        }
        guard sendLine(fd, req) else {
            fputs("发送请求失败。\n", stderr)
            exit(1)
        }
        guard let line = readLine(fd) else {
            fputs("被控端无响应。\n", stderr)
            exit(1)
        }
        guard let response = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else {
            fputs("响应无法解析。\n", stderr)
            exit(1)
        }
        guard (response["ok"] as? Bool) == true else {
            let message = (response["error"] as? String) ?? "接入失败"
            fputs("接入失败：\(message)\n", stderr)
            exit(1)
        }
        let name = (response["name"] as? String) ?? target
        fputs("已接入会话 \(name)（按 Ctrl-] 断开，会话继续在被控端运行）\n", stderr)
        relay(fd: fd, name: name)
    }

    private static func rename(_ args: [String]) {
        guard args.count >= 2 else {
            fputs("用法：SnipHelper term rename <会话名|#sid> <新名称>\n", stderr)
            exit(2)
        }
        let fd = connectOrExit()
        defer { close(fd) }
        guard let sid = resolveSid(fd, args[0]) else {
            fputs("会话不存在：\(args[0])\n", stderr)
            exit(1)
        }
        guard let response = request(fd, ["cmd": "rename", "sid": sid, "name": args[1]]),
              (response["ok"] as? Bool) == true else {
            fputs("重命名失败。\n", stderr)
            exit(1)
        }
        let finalName = (response["name"] as? String) ?? args[1]
        print("已重命名为 \(finalName)")
    }

    private static func kill(_ args: [String]) {
        guard let target = args.first else {
            fputs("用法：SnipHelper term kill <会话名|#sid>\n", stderr)
            exit(2)
        }
        let fd = connectOrExit()
        defer { close(fd) }
        guard let sid = resolveSid(fd, target) else {
            fputs("会话不存在：\(target)\n", stderr)
            exit(1)
        }
        guard let response = request(fd, ["cmd": "kill", "sid": sid]),
              (response["ok"] as? Bool) == true else {
            fputs("终止会话失败。\n", stderr)
            exit(1)
        }
        print("已终止会话 #\(sid)")
    }

    // MARK: - 会话解析

    private static func resolveSid(_ fd: Int32, _ target: String) -> Int? {
        if target.hasPrefix("#"), let n = Int(target.dropFirst()) { return n }
        guard let response = request(fd, ["cmd": "list"]),
              let sessions = response["sessions"] as? [[String: Any]] else { return nil }
        for s in sessions {
            if let name = s["name"] as? String, name.caseInsensitiveCompare(target) == .orderedSame {
                return s["sid"] as? Int
            }
        }
        return nil
    }

    // MARK: - 裸字节转发

    private static func relay(fd: Int32, name: String) {
        signal(SIGPIPE, SIG_IGN)
        var original = termios()
        let haveTermios = tcgetattr(STDIN_FILENO, &original) == 0
        if haveTermios {
            var raw = original
            raw.c_iflag &= ~tcflag_t(ICRNL | IXON | BRKINT | INPCK | ISTRIP)
            raw.c_oflag &= ~tcflag_t(OPOST)
            raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
            withUnsafeMutableBytes(of: &raw.c_cc) { buf in
                buf[Int(VMIN)] = 1
                buf[Int(VTIME)] = 0
            }
            _ = tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        }
        var detached = false
        let exitCode: Int32 = 0
        let descriptors = [
            pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
            pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
        ]
        var stdinOpen = true
        var socketOpen = true
        while stdinOpen && socketOpen {
            var p = descriptors
            let r = poll(&p, nfds_t(p.count), -1)
            if r < 0 {
                if errno == EINTR { continue }
                break
            }
            if (p[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                var buf = [UInt8](repeating: 0, count: 65536)
                let n = read(fd, &buf, buf.count)
                if n > 0 {
                    writeAll(STDOUT_FILENO, buf, 0, n)
                } else if n == 0 {
                    socketOpen = false
                } else if errno != EINTR && errno != EAGAIN {
                    socketOpen = false
                }
            }
            if (p[0].revents & Int16(POLLIN | POLLHUP)) != 0 {
                var buf = [UInt8](repeating: 0, count: 65536)
                let n = read(STDIN_FILENO, &buf, buf.count)
                if n > 0 {
                    if let idx = buf[0..<n].firstIndex(of: 0x1D) {
                        if idx > 0 { writeAll(fd, buf, 0, idx) }
                        detached = true
                        break
                    }
                    writeAll(fd, buf, 0, n)
                } else if n == 0 {
                    stdinOpen = false
                } else if errno != EINTR && errno != EAGAIN {
                    stdinOpen = false
                }
            }
        }
        if haveTermios {
            _ = tcsetattr(STDIN_FILENO, TCSAFLUSH, &original)
        }
        close(fd)
        if detached {
            fputs("\r\n已断开（会话 \(name) 仍在被控端运行，可再次 attach 继续）。\r\n", stderr)
        } else {
            fputs("\r\n会话 \(name) 已结束或连接已关闭。\r\n", stderr)
        }
        exit(exitCode)
    }

    private static func writeAll(_ fd: Int32, _ buf: [UInt8], _ offset: Int, _ count: Int) {
        var off = offset
        let end = offset + count
        while off < end {
            let w = write(fd, Array(buf[off..<end]), end - off)
            if w > 0 { off += w; continue }
            if errno == EINTR { continue }
            break
        }
    }

    // MARK: - Socket 基础

    private static func socketPath() -> String { RemoteHostPaths.termSocket.path }

    private static func connectOrExit() -> Int32 {
        let path = socketPath()
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            fputs("无法创建 socket。\n", stderr)
            exit(1)
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            fputs("socket 路径过长。\n", stderr)
            exit(1)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            let dst = raw.bindMemory(to: CChar.self)
            for (i, b) in pathBytes.enumerated() { dst[i] = CChar(bitPattern: b) }
            dst[pathBytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc != 0 {
            close(fd)
            fputs("无法连接被控端终端服务（未启动？先执行 SnipHelper host start）。\n", stderr)
            exit(1)
        }
        return fd
    }

    private static func sendLine(_ fd: Int32, _ obj: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        var line = String(decoding: data, as: UTF8.self)
        line += "\n"
        let bytes = Array(line.utf8)
        var off = 0
        while off < bytes.count {
            let w = write(fd, Array(bytes[off..<bytes.count]), bytes.count - off)
            if w > 0 { off += w; continue }
            if errno == EINTR { continue }
            return false
        }
        return true
    }

    private static func readLine(_ fd: Int32) -> [UInt8]? {
        var line: [UInt8] = []
        while true {
            var b: UInt8 = 0
            let n = read(fd, &b, 1)
            if n == 1 {
                if b == 0x0A { return line }
                line.append(b)
                if line.count > 262144 { return nil }
                continue
            }
            if n < 0 && errno == EINTR { continue }
            return line.isEmpty ? nil : line
        }
    }

    private static func request(_ fd: Int32, _ obj: [String: Any]) -> [String: Any]? {
        guard sendLine(fd, obj), let line = readLine(fd) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
    }

    private static func printHelp() {
        print("""
        SnipHelper 远程终端（被控端 PTY 会话，和手机控制端看到的是同一个会话）

        用法：
          SnipHelper term list                    列出会话
          SnipHelper term new [名称] [--shell bash|zsh]  新建会话（默认 sessionN、zsh）
          SnipHelper term attach <会话名|#sid>    接入会话（本机 Terminal 直接操作）
          SnipHelper term rename <会话名|#sid> <新名称>
          SnipHelper term kill <会话名|#sid>      终止会话

        说明：
          · 会话跑在 SnipHelper 进程里，断开 attach 不会结束会话，重连会回放历史输出；
          · attach 后按 Ctrl-] 断开；窗口初始尺寸会同步给 PTY；
          · 需先开启被控端：SnipHelper host start（偏好设置 → 远程控制 → 允许远程终端）。
        """)
    }
}
