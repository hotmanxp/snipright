import Foundation
import Darwin

/// 本机终端控制通道（Unix domain socket，0600）：给 `SnipHelper term list/new/attach/rename/kill` CLI 用。
///
/// 协议：连接后发一行 JSON 请求，服务端回一行 JSON 响应；
/// `attach` 成功后连接切到裸字节流转发（PTY 输出 → socket，socket 输入 → PTY），
/// 这样本机 Terminal 就能和手机接入**同一个会话**（对齐 UU 远程的 `lterm attach`）。
final class RemoteTerminalLocalServer {

    private let manager: RemoteTerminalManager
    private let queue = DispatchQueue(label: "com.snipright.remote.term.local")
    private let socketPath: String
    private var listenFD: Int32 = -1
    private var listenSource: DispatchSourceRead?
    private var clients: [Int32: LocalClient] = [:]

    private final class LocalClient {
        let fd: Int32
        let id = UUID()
        var buffer: [UInt8] = []
        var attachedSid: UInt32?
        var source: DispatchSourceRead?
        var closed = false
        init(fd: Int32) { self.fd = fd }
    }

    init(manager: RemoteTerminalManager) {
        self.manager = manager
        self.socketPath = RemoteHostPaths.termSocket.path
    }

    // MARK: - 监听

    func start() {
        RemoteHostPaths.ensureDir()
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            let dst = raw.bindMemory(to: CChar.self)
            for (i, b) in pathBytes.enumerated() { dst[i] = CChar(bitPattern: b) }
            dst[pathBytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { close(fd); return }
        chmod(socketPath, 0o600)
        guard listen(fd, 16) == 0 else {
            close(fd)
            unlink(socketPath)
            return
        }
        // 监听套接字必须非阻塞：否则 accept 循环在没有新连接时会卡住整个串行队列
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.acceptLoopLocked() }
        src.setCancelHandler { close(fd) }
        listenSource = src
        src.resume()
    }

    func stop() {
        queue.sync {
            let all = Array(clients.values)
            for c in all { closeClientLocked(c) }
            clients.removeAll()
            listenSource?.cancel()
            listenSource = nil
            listenFD = -1
            unlink(socketPath)
        }
    }

    private func acceptLoopLocked() {
        while listenFD >= 0 {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { break }
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let client = LocalClient(fd: fd)
            clients[fd] = client
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            src.setEventHandler { [weak self, weak client] in
                guard let self, let client else { return }
                self.readClientLocked(client)
            }
            src.setCancelHandler { close(fd) }
            client.source = src
            src.resume()
        }
    }

    // MARK: - 连接读写

    private func readClientLocked(_ client: LocalClient) {
        guard !client.closed else { return }
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(client.fd, &buf, buf.count)
        if n <= 0 {
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            closeClientLocked(client)
            return
        }
        if let sid = client.attachedSid {
            if let session = manager.find(sid: sid) {
                session.writeInput(Data(buf[0..<n]))
            }
            return
        }
        client.buffer.append(contentsOf: buf[0..<n])
        while let nl = client.buffer.firstIndex(of: 0x0A) {
            let line = Array(client.buffer[..<nl])
            client.buffer.removeFirst(nl + 1)
            handleLineLocked(client, line)
            if client.attachedSid != nil {
                if !client.buffer.isEmpty {
                    if let sid = client.attachedSid, let session = manager.find(sid: sid) {
                        session.writeInput(Data(client.buffer))
                    }
                    client.buffer.removeAll()
                }
                break
            }
        }
    }

    private func handleLineLocked(_ client: LocalClient, _ line: [UInt8]) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let cmd = (obj["cmd"] as? String)?.lowercased() else {
            sendJSONLineLocked(client, ["ok": false, "error": "bad-request"])
            return
        }
        switch cmd {
        case "list":
            sendJSONLineLocked(client, ["ok": true, "sessions": manager.listSnapshots()])
        case "new":
            let name = obj["name"] as? String
            let shell = obj["shell"] as? String
            let cols = (obj["cols"] as? NSNumber)?.intValue ?? 120
            let rows = (obj["rows"] as? NSNumber)?.intValue ?? 36
            if let session = manager.create(name: name, shell: shell, cols: cols, rows: rows) {
                sendJSONLineLocked(client, ["ok": true, "session": session.infoDict()])
            } else {
                sendJSONLineLocked(client, ["ok": false, "error": "无法创建会话（已达上限或 forkpty 失败）"])
            }
        case "rename":
            guard let sid = sidFrom(obj), let name = obj["name"] as? String else {
                sendJSONLineLocked(client, ["ok": false, "error": "缺少参数"])
                return
            }
            if let finalName = manager.rename(sid: sid, name: name) {
                sendJSONLineLocked(client, ["ok": true, "name": finalName])
            } else {
                sendJSONLineLocked(client, ["ok": false, "error": "会话不存在"])
            }
        case "kill":
            guard let sid = sidFrom(obj) else {
                sendJSONLineLocked(client, ["ok": false, "error": "缺少参数"])
                return
            }
            if manager.kill(sid: sid) {
                sendJSONLineLocked(client, ["ok": true])
            } else {
                sendJSONLineLocked(client, ["ok": false, "error": "会话不存在"])
            }
        case "attach":
            let session: RemoteTerminalSession?
            if let sid = sidFrom(obj) {
                session = manager.find(sid: sid)
            } else if let name = obj["name"] as? String {
                session = manager.find(name: name)
            } else {
                session = nil
            }
            guard let session else {
                sendJSONLineLocked(client, ["ok": false, "error": "会话不存在"])
                return
            }
            guard session.isAlive else {
                sendJSONLineLocked(client, ["ok": false, "error": "会话已结束"])
                return
            }
            let cols = (obj["cols"] as? NSNumber)?.intValue
            let rows = (obj["rows"] as? NSNumber)?.intValue
            let sid = session.sid
            let ok = session.attach(
                clientID: client.id,
                cols: cols,
                rows: rows,
                output: { [weak self, weak client] _, payload in
                    guard let self, let client else { return }
                    self.queue.async { self.writeRawLocked(client, payload) }
                },
                onExit: { [weak self, weak client] code in
                    guard let self, let client else { return }
                    self.queue.async {
                        guard !client.closed else { return }
                        let suffix = code.map { " exit=\($0)" } ?? ""
                        self.writeRawLocked(client, Data("\r\n[会话已结束\(suffix)]\r\n".utf8))
                        self.closeClientLocked(client)
                    }
                },
                onAttached: { [weak self, weak client] _, replay in
                    guard let self, let client else { return }
                    let info = session.infoDict()
                    let header: [String: Any] = [
                        "ok": true,
                        "sid": Int(sid),
                        "name": info["name"] ?? "",
                        "cols": info["cols"] ?? 0,
                        "rows": info["rows"] ?? 0,
                    ]
                    self.queue.async {
                        guard !client.closed else { return }
                        client.attachedSid = sid
                        self.sendJSONLineLocked(client, header)
                        if !replay.isEmpty { self.writeRawLocked(client, replay) }
                    }
                }
            )
            if !ok {
                sendJSONLineLocked(client, ["ok": false, "error": "会话已结束"])
            }
        default:
            sendJSONLineLocked(client, ["ok": false, "error": "未知命令 \(cmd)"])
        }
    }

    private func sidFrom(_ obj: [String: Any]) -> UInt32? {
        if let n = obj["sid"] as? NSNumber { return UInt32(truncatingIfNeeded: n.intValue) }
        return nil
    }

    // MARK: - 写

    private func sendJSONLineLocked(_ client: LocalClient, _ obj: [String: Any]) {
        guard !client.closed else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        writeRawLocked(client, Data(line.utf8))
    }

    private func writeRawLocked(_ client: LocalClient, _ data: Data) {
        guard !client.closed, !data.isEmpty else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = write(client.fd, base + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { usleep(2000); continue }
                break
            }
        }
    }

    private func closeClientLocked(_ client: LocalClient) {
        guard !client.closed else { return }
        client.closed = true
        if let sid = client.attachedSid {
            client.attachedSid = nil
            manager.find(sid: sid)?.detach(clientID: client.id)
        }
        client.source?.cancel()
        client.source = nil
        clients.removeValue(forKey: client.fd)
    }
}
