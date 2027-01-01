import Foundation

/// 被控端远程终端会话注册表：命名（session1…）、多开（最多 8 个）、重命名、终止、本机 CLI 通道。
final class RemoteTerminalManager {

    static let maxSessions = 8

    private let lock = NSLock()
    private var sessions: [UInt32: RemoteTerminalSession] = [:]
    private var nextSid: UInt32 = 1
    private var localServer: RemoteTerminalLocalServer?

    // MARK: - 查询

    func count() -> Int {
        lock.lock(); defer { lock.unlock() }
        return sessions.count
    }

    func listSnapshots() -> [[String: Any]] {
        lock.lock()
        let all = Array(sessions.values)
        lock.unlock()
        return all.sorted { $0.sid < $1.sid }.map { $0.infoDict() }
    }

    func find(sid: UInt32) -> RemoteTerminalSession? {
        lock.lock(); defer { lock.unlock() }
        return sessions[sid]
    }

    func find(name: String) -> RemoteTerminalSession? {
        lock.lock(); defer { lock.unlock() }
        return sessions.values.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: - 创建 / 重命名 / 终止

    /// 创建会话；达到上限或 forkpty 失败返回 nil。
    func create(name: String?, shell: String?, cols: Int, rows: Int) -> RemoteTerminalSession? {
        lock.lock()
        if sessions.count >= Self.maxSessions {
            lock.unlock()
            return nil
        }
        var sid = nextSid
        while sessions[sid] != nil { sid &+= 1 }
        nextSid = sid &+ 1
        let preferred = Self.sanitizeName(name) ?? defaultNameLocked()
        let finalName = uniqueNameLocked(preferred)
        let sh = (shell?.lowercased() == "bash") ? "bash" : "zsh"
        let session = RemoteTerminalSession(sid: sid, name: finalName, shell: sh, cols: cols, rows: rows)
        sessions[sid] = session
        lock.unlock()

        guard session.start() else {
            lock.lock()
            sessions.removeValue(forKey: sid)
            lock.unlock()
            return nil
        }
        return session
    }

    /// 重命名会话。返回最终名称；会话不存在返回 nil。
    @discardableResult
    func rename(sid: UInt32, name: String) -> String? {
        guard let clean = Self.sanitizeName(name) else { return nil }
        lock.lock()
        guard let session = sessions[sid] else { lock.unlock(); return nil }
        let others = sessions.values.filter { $0.sid != sid }.map { $0.name.lowercased() }
        var candidate = clean
        var i = 2
        while others.contains(candidate.lowercased()) {
            candidate = "\(clean)-\(i)"
            i += 1
        }
        lock.unlock()
        session.rename(candidate)
        return candidate
    }

    func kill(sid: UInt32) -> Bool {
        lock.lock()
        let session = sessions.removeValue(forKey: sid)
        lock.unlock()
        guard let session else { return false }
        session.kill()
        return true
    }

    func killAll() {
        lock.lock()
        let all = Array(sessions.values)
        sessions.removeAll()
        lock.unlock()
        for s in all { s.kill() }
    }

    // MARK: - 命名

    private func defaultNameLocked() -> String {
        let names = Set(sessions.values.map { $0.name.lowercased() })
        var i = 1
        while names.contains("session\(i)") { i += 1 }
        return "session\(i)"
    }

    private func uniqueNameLocked(_ preferred: String) -> String {
        let names = Set(sessions.values.map { $0.name.lowercased() })
        if !names.contains(preferred.lowercased()) { return preferred }
        var i = 2
        while names.contains("\(preferred.lowercased())-\(i)") { i += 1 }
        return "\(preferred)-\(i)"
    }

    /// 去掉控制字符、首尾空白，最长 32 字符；空串返回 nil。
    static func sanitizeName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var scalars = String.UnicodeScalarView()
        for ch in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) { continue }
            scalars.append(contentsOf: ch.unicodeScalars)
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(32))
    }

    // MARK: - 本机控制通道（CLI）

    func startLocalServer() {
        lock.lock()
        if localServer != nil { lock.unlock(); return }
        let server = RemoteTerminalLocalServer(manager: self)
        localServer = server
        lock.unlock()
        server.start()
    }

    func stopLocalServer() {
        lock.lock()
        let server = localServer
        localServer = nil
        lock.unlock()
        server?.stop()
    }
}
