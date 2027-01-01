import Foundation
import Network
import Security

/// 远程控制被控端的数据目录：~/Library/Application Support/ZaiHelper/RemoteHost/
enum RemoteHostPaths {
    static var dir: URL { ConfigStore.appSupportURL.appendingPathComponent("RemoteHost", isDirectory: true) }
    static var identityP12: URL { dir.appendingPathComponent("identity.p12") }
    static var certPEM: URL { dir.appendingPathComponent("cert.pem") }
    static var keyPEM: URL { dir.appendingPathComponent("key.pem") }
    static var sanFile: URL { dir.appendingPathComponent("identity.san") }
    static var stateFile: URL { dir.appendingPathComponent("state.json") }
    static var termSocket: URL { dir.appendingPathComponent("term.sock") }

    static func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

enum RemoteHostConstants {
    static let defaultPort: UInt16 = 7443
    static let protocolVersion = 1
    static let appVersion = "1.0.0"
    /// HTTPS 自签证书导入内存时使用的口令（不落盘到钥匙串）
    static let p12Passphrase = "snipright-remote-ephemeral"
    static let wsMagicGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
}

/// 网络信息探测：局域网 IPv4、Tailscale 状态、私有地址判断。
enum RemoteNetworkInfo {
    /// 返回当前启用中的非回环 IPv4 地址（接口名, IP）。
    static func ipv4Addresses() -> [(name: String, ip: String)] {
        var results: [(String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(addr.pointee.sa_len)
            if getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !ip.isEmpty { results.append((name, ip)) }
            }
        }
        return results
    }

    struct TailscaleInfo {
        let dnsName: String
        let ips: [String]
    }

    /// 读取本机 Tailscale 状态（`tailscale status --json`）。未登录 / 未运行 / 未安装时返回 nil。
    static func tailscaleInfo() -> TailscaleInfo? {
        let candidates = [
            "/usr/local/bin/tailscale",
            "/opt/homebrew/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        ]
        guard let cli = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let result = runProcess(cli, ["status", "--json"], timeout: 2.5)
        guard result.status == 0,
              let obj = try? JSONSerialization.jsonObject(with: result.data) as? [String: Any],
              let backendState = obj["BackendState"] as? String, backendState == "Running",
              let selfInfo = obj["Self"] as? [String: Any] else { return nil }
        let dns = ((selfInfo["DNSName"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let ips = selfInfo["TailscaleIPs"] as? [String] ?? []
        guard !dns.isEmpty || !ips.isEmpty else { return nil }
        return TailscaleInfo(dnsName: dns, ips: ips)
    }

    /// 回环 / 局域网 / Tailscale（100.64/10、fd7a:115c:a1e0::/48）/ ULA / 链路本地地址。
    static func isPrivateOrLocal(_ rawIP: String?) -> Bool {
        guard var ip = rawIP?.lowercased().trimmingCharacters(in: .whitespaces), !ip.isEmpty else { return false }
        if let pct = ip.firstIndex(of: "%") { ip = String(ip[..<pct]) }
        if ip.hasPrefix("::ffff:") { ip = String(ip.dropFirst("::ffff:".count)) }
        if ip == "::1" || ip == "localhost" { return true }
        if ip.contains(":") {
            return ip.hasPrefix("fe80:") || ip.hasPrefix("fc") || ip.hasPrefix("fd")
        }
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch parts[0] {
        case 10, 127: return true
        case 172: return parts[1] >= 16 && parts[1] <= 31
        case 192: return parts[1] == 168
        case 169: return parts[1] == 254
        case 100: return parts[1] >= 64 && parts[1] <= 127
        default: return false
        }
    }

    static func hostName() -> String {
        let process = ProcessInfo.processInfo.hostName
        let local = Host.current().localizedName ?? ""
        return local.isEmpty ? process : local
    }

    static func asciiDNSNames() -> [String] {
        var names: [String] = ["localhost"]
        let host = ProcessInfo.processInfo.hostName
        if !host.isEmpty, host.unicodeScalars.allSatisfy({ $0.isASCII }) { names.append(host) }
        let res = runProcess("/usr/sbin/scutil", ["--get", "LocalHostName"], timeout: 1)
        if let s = String(data: res.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty, s.unicodeScalars.allSatisfy({ $0.isASCII }) {
            names.append("\(s).local")
        }
        if let ts = tailscaleInfo(), !ts.dnsName.isEmpty, ts.dnsName.unicodeScalars.allSatisfy({ $0.isASCII }) {
            names.append(ts.dnsName)
        }
        return Array(Set(names)).sorted()
    }

    /// 运行命令行工具并等待输出（带超时；被控端只用于读取系统状态，不承载用户输入）。
    @discardableResult
    static func runProcess(_ path: String, _ args: [String], timeout: TimeInterval = 4) -> (status: Int32, data: Data) {
        guard FileManager.default.isExecutableFile(atPath: path) else { return (-1, Data()) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, Data()) }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        return (process.isRunning ? -2 : process.terminationStatus, data)
    }

    /// 生成 32 位 URL 安全的随机配对令牌。
    static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 提取 NWConnection 对端 IP（去掉 IPv6 zone / IPv4-mapped 前缀）。
    static func remoteIP(of endpoint: NWEndpoint) -> String? {
        switch endpoint {
        case .hostPort(let host, _):
            var text: String
            switch host {
            case .ipv4(let address): text = "\(address)"
            case .ipv6(let address): text = "\(address)"
            case .name(let name, _): text = name
            @unknown default: text = "\(host)"
            }
            if let pct = text.firstIndex(of: "%") { text = String(text[..<pct]) }
            if text.hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }
            return text
        default:
            return nil
        }
    }
}

/// 简单的线程安全字典封装（避免多处加锁遗漏）。
final class LockedBox<T> {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func with<R>(_ body: (inout T) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}