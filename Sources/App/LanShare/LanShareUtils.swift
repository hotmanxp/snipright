import Foundation
import AppKit
import Network
import UniformTypeIdentifiers
import CoreImage
import CryptoKit

/// 正在共享给局域网的文件 / 文件夹
struct LanSharedItem: Identifiable, Equatable {
    let id: String
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date?
}

/// 本机可用于访问共享服务的局域网地址
struct LanLocalAddress: Identifiable, Equatable {
    let id: String
    let interface: String
    let ip: String
}

enum LanShareUtils {
    static let defaultPort: UInt16 = 39271
    static let serviceType = "_snipshare._tcp"
    static let maxUploadBytes: Int64 = 100 * 1024 * 1024 * 1024 // 100 GB

    // MARK: - 名称 / 端口

    static func defaultDeviceName() -> String {
        if let name = Host.current().localizedName, !name.isEmpty { return name }
        return ProcessInfo.processInfo.hostName
    }

    static func displayDeviceName(configured: String) -> String {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultDeviceName() : trimmed
    }

    /// Bonjour 服务名：去掉控制字符，UTF-8 不超过 60 字节（协议上限 63 字节）
    static func bonjourName(_ raw: String) -> String {
        var cleaned = raw.components(separatedBy: .controlCharacters).joined()
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = "SnipRight" }
        var result = ""
        var bytes = 0
        for ch in cleaned {
            let size = String(ch).utf8.count
            if bytes + size > 60 { break }
            result.append(ch)
            bytes += size
        }
        return result.isEmpty ? "SnipRight" : result
    }

    static func clampedPort(_ port: Int) -> UInt16 {
        let valid = (port >= 1024 && port <= 65535) ? port : Int(defaultPort)
        return UInt16(valid)
    }

    // MARK: - 文件名 / 文本

    static func sanitizeFileName(_ raw: String) -> String {
        var name = raw.components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? raw
        name = name.replacingOccurrences(of: ":", with: "-")
        name = name.components(separatedBy: .controlCharacters).joined()
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "未命名文件" }
        if name.count > 180 {
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            let keep = max(1, 180 - ext.count - 1)
            name = String(base.prefix(keep)) + (ext.isEmpty ? "" : "." + ext)
        }
        return name
    }

    static func sanitizeLabel(_ raw: String, maxLength: Int = 60) -> String {
        var text = raw.components(separatedBy: .controlCharacters).joined()
        text = text.replacingOccurrences(of: "\"", with: "'")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxLength { text = String(text.prefix(maxLength)) + "…" }
        return text
    }

    static func decodeQueryComponent(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "+", with: " ")
        return replaced.removingPercentEncoding ?? replaced
    }

    /// RFC 5987（Content-Disposition filename*）编码
    static func rfc5987Encode(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    /// Content-Disposition 的 ASCII 回退文件名
    static func asciiFallbackName(_ name: String) -> String {
        let ext = (name as NSString).pathExtension
        let extAscii = String(ext.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
        let base = (name as NSString).deletingPathExtension
        var cleaned = ""
        for scalar in base.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar) {
                cleaned.unicodeScalars.append(scalar)
            } else {
                cleaned.append("_")
            }
        }
        while cleaned.contains("__") { cleaned = cleaned.replacingOccurrences(of: "__", with: "_") }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_.- "))
        if cleaned.isEmpty { cleaned = "download" }
        return extAscii.isEmpty ? cleaned : "\(cleaned).\(extAscii)"
    }

    static func tempZipName(for name: String) -> String {
        sanitizeFileName(name) + ".zip"
    }

    // MARK: - 文件信息

    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true { return 0 }
        return Int64(values?.fileSize ?? 0)
    }

    static func mimeType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension), let mime = type.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    static func humanSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useAll]
        return formatter.string(fromByteCount: max(0, bytes))
    }

    /// 共享项的稳定 ID：由文件路径哈希得到，重启、刷新后保持不变
    static func stableItemID(for path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static let itemDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    /// 列表里展示的短时间（月-日 时:分）
    static func shortDateText(_ date: Date) -> String {
        itemDateFormatter.string(from: date)
    }

    /// 用 ditto 把文件夹压缩为 ZIP（保留顶层文件夹与资源分支）
    static func zipDirectory(_ dir: URL, to zipURL: URL) -> Bool {
        let fm = FileManager.default
        try? fm.removeItem(at: zipURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", dir.path, zipURL.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0, fm.fileExists(atPath: zipURL.path) else { return false }
        } catch {
            return false
        }
        markZipUTF8(at: zipURL)
        return true
    }

    /// ditto 生成的 ZIP 里中文文件名写入的是 UTF-8 字节，但没有设置通用标志位 bit 11，
    /// Windows / Android 解压时会按本地代码页解码成乱码；这里在本地文件头与中央目录中补上该标志位。
    private static func markZipUTF8(at url: URL) {
        guard let fh = try? FileHandle(forUpdating: url) else { return }
        defer { try? fh.close() }
        guard let end = try? fh.seekToEnd() else { return }
        let fileSize = Int(end)
        guard fileSize >= 22 else { return }

        func read(_ offset: Int, _ count: Int) -> Data? {
            guard offset >= 0, count >= 0, offset + count <= fileSize else { return nil }
            do {
                try fh.seek(toOffset: UInt64(offset))
                return try fh.read(upToCount: count)
            } catch { return nil }
        }
        func write(_ data: Data, at offset: Int) {
            do {
                try fh.seek(toOffset: UInt64(offset))
                try fh.write(contentsOf: data)
            } catch {}
        }
        func le16(_ d: Data, _ o: Int) -> Int { Int(d[o]) | (Int(d[o + 1]) << 8) }
        func le32(_ d: Data, _ o: Int) -> UInt32 {
            UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
        }
        func le64(_ d: Data, _ o: Int) -> UInt64 { UInt64(le32(d, o)) | (UInt64(le32(d, o + 4)) << 32) }

        let tailLen = min(fileSize, 22 + 65535)
        let tailStart = fileSize - tailLen
        guard let tail = read(tailStart, tailLen) else { return }
        var e = tailLen - 22
        while e >= 0 {
            if tail[e] == 0x50, tail[e + 1] == 0x4b, tail[e + 2] == 0x05, tail[e + 3] == 0x06 { break }
            e -= 1
        }
        guard e >= 0 else { return }

        var cdOffset = Int(le32(tail, e + 16))
        let loc = e - 20
        if loc >= 0, tail[loc] == 0x50, tail[loc + 1] == 0x4b, tail[loc + 2] == 0x06, tail[loc + 3] == 0x07 {
            let z64Offset = Int(le64(tail, loc + 8))
            if let z = read(z64Offset, 56), z[0] == 0x50, z[1] == 0x4b, z[2] == 0x06, z[3] == 0x06 {
                cdOffset = Int(le64(z, 48))
            }
        }
        let cdEnd = tailStart + e
        guard cdOffset >= 0, cdOffset < cdEnd, let cd = read(cdOffset, cdEnd - cdOffset) else { return }

        var central = cd
        var p = 0
        var localOffsets: [Int] = []
        var centralChanged = false
        while p + 46 <= central.count,
              central[p] == 0x50, central[p + 1] == 0x4b, central[p + 2] == 0x01, central[p + 3] == 0x02 {
            let flags = le16(central, p + 8)
            if flags & 0x800 == 0 {
                let newFlags = flags | 0x800
                central[p + 8] = UInt8(newFlags & 0xff)
                central[p + 9] = UInt8((newFlags >> 8) & 0xff)
                centralChanged = true
            }
            let local = le32(central, p + 42)
            if local != 0xFFFF_FFFF { localOffsets.append(Int(local)) }
            let nameLen = le16(central, p + 28)
            let extraLen = le16(central, p + 30)
            let commentLen = le16(central, p + 32)
            p += 46 + nameLen + extraLen + commentLen
        }
        if centralChanged { write(central, at: cdOffset) }

        for lo in localOffsets {
            guard let sig = read(lo, 10),
                  sig[0] == 0x50, sig[1] == 0x4b, sig[2] == 0x03, sig[3] == 0x04 else { continue }
            let flags = le16(sig, 6)
            if flags & 0x800 == 0 {
                let newFlags = flags | 0x800
                write(Data([UInt8(newFlags & 0xff), UInt8((newFlags >> 8) & 0xff)]), at: lo + 6)
            }
        }
    }

    // MARK: - 网络地址

    static func stripZone(_ host: String) -> String {
        if let pct = host.firstIndex(of: "%") { return String(host[..<pct]) }
        return host
    }

    static func hostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr): return stripZone("\(addr)")
        case .ipv6(let addr): return stripZone("\(addr)")
        case .name(let name, _): return stripZone(name)
        @unknown default: return stripZone("\(host)")
        }
    }

    static func hostForURL(_ host: String) -> String {
        let h = stripZone(host)
        return h.contains(":") ? "[\(h)]" : h
    }

    /// 枚举本机局域网 IPv4 地址（en* 优先，过滤回环 / 链路本地 / 隧道接口）
    static func localIPv4Addresses() -> [LanLocalAddress] {
        var results: [LanLocalAddress] = []
        var seen = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            let excludedPrefixes = ["utun", "awdl", "llw", "lo", "gif", "stf", "anpi", "ap", "vmenet", "feth"]
            if excludedPrefixes.contains(where: { name.hasPrefix($0) }) { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard status == 0 else { continue }
            let ip = String(cString: host)
            guard !ip.isEmpty, !ip.hasPrefix("169.254."), !ip.hasPrefix("127.") else { continue }
            guard !seen.contains(ip) else { continue }
            seen.insert(ip)
            results.append(LanLocalAddress(id: ip, interface: name, ip: ip))
        }
        results.sort { lhs, rhs in
            let l = lhs.interface.hasPrefix("en") ? 0 : 1
            let r = rhs.interface.hasPrefix("en") ? 0 : 1
            if l != r { return l < r }
            return lhs.interface.localizedStandardCompare(rhs.interface) == .orderedAscending
        }
        return results
    }

    static func friendlyError(_ error: NWError, port: UInt16? = nil) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .EADDRINUSE:
                if let port { return "端口 \(port) 已被占用，请在偏好设置中更换端口" }
                return "端口已被占用，请在偏好设置中更换端口"
            case .EACCES, .EPERM:
                return "没有权限监听该端口（可能被防火墙或其他安全软件阻止）"
            default:
                return "网络错误（\(code.rawValue)）"
            }
        case .dns(let code):
            return "本地网络 / Bonjour 受限（错误码 \(code)），请检查「系统设置 → 隐私与安全性 → 本地网络」与防火墙设置"
        default:
            return error.localizedDescription
        }
    }

    // MARK: - 二维码

    /// 生成带白底静区的二维码图片，深色模式下同样可扫描
    static func qrImage(for text: String, pixelSide: CGFloat = 240) -> NSImage? {
        guard let data = text.data(using: .utf8), let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = max(1, (pixelSide / extent.width).rounded(.down))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let quiet: CGFloat = 8
        let side = Int(max(cg.width, cg.height)) + Int(quiet * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        let cgSize = NSSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        let image = NSImage(cgImage: cg, size: cgSize)
        image.draw(in: NSRect(x: quiet, y: quiet, width: cgSize.width, height: cgSize.height),
                   from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: NSSize(width: side, height: side))
        result.addRepresentation(rep)
        return result
    }
}