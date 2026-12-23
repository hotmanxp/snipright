import Foundation
import Network
import Security
import CryptoKit

/// 生成本机自签 TLS 证书（openssl CLI 仅用于首次生成，不参与运行时控制流），
/// 并以“仅内存”方式导入为 SecIdentity，避免把私钥写进用户钥匙串或触发授权弹窗。
enum RemoteTLSIdentity {
    private static let lock = NSLock()
    private static var cachedIdentity: SecIdentity?

    static func secIdentity() -> sec_identity_t? {
        lock.lock()
        defer { lock.unlock() }
        if cachedIdentity == nil {
            cachedIdentity = loadOrCreateSecIdentity()
        }
        guard let identity = cachedIdentity else { return nil }
        return sec_identity_create(identity)
    }

    /// 证书指纹（SHA-256，十六进制），用于在偏好设置里展示。
    static func certificateFingerprint() -> String? {
        guard let identity = loadSecIdentityFromDisk() else { return nil }
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert,
              let der = SecCertificateCopyData(cert) as Data? else { return nil }
        return sha256Hex(der)
    }

    private static func loadOrCreateSecIdentity() -> SecIdentity? {
        RemoteHostPaths.ensureDir()
        let fm = FileManager.default
        let desiredSAN = desiredSANString()
        let existingSAN = (try? String(contentsOf: RemoteHostPaths.sanFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filesExist = fm.fileExists(atPath: RemoteHostPaths.identityP12.path)
            && fm.fileExists(atPath: RemoteHostPaths.certPEM.path)
            && fm.fileExists(atPath: RemoteHostPaths.keyPEM.path)
        if !filesExist || existingSAN != desiredSAN {
            generateCertificates(san: desiredSAN)
        }
        if let identity = loadSecIdentityFromDisk() { return identity }
        // 兜底：重新生成一次（例如旧 p12 损坏 / 口令变化）
        generateCertificates(san: desiredSAN)
        return loadSecIdentityFromDisk()
    }

    private static func loadSecIdentityFromDisk() -> SecIdentity? {
        guard let data = try? Data(contentsOf: RemoteHostPaths.identityP12) else { return nil }
        var options: [String: Any] = [kSecImportExportPassphrase as String: RemoteHostConstants.p12Passphrase]
        if #available(macOS 15.0, *) {
            // 只保留在进程内存中：不写钥匙串，不会因重新编译（ad-hoc 签名哈希变化）触发钥匙串弹窗
            options[kSecImportToMemoryOnly as String] = true
        } else {
            var access: SecAccess?
            if SecAccessCreate("SnipRight Remote Host" as CFString, nil, &access) == errSecSuccess, let access {
                options[kSecImportExportAccess as String] = access
            }
        }
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let identity = first[kSecImportItemIdentity as String] else {
            NSLog("SnipRight RemoteHost: PKCS12 导入失败 status=\(status)")
            return nil
        }
        return (identity as! SecIdentity)
    }

    private static func desiredSANString() -> String {
        var entries: [String] = []
        for name in RemoteNetworkInfo.asciiDNSNames() where !entries.contains("DNS:\(name)") {
            entries.append("DNS:\(name)")
        }
        var ips: [String] = ["127.0.0.1", "::1"]
        for item in RemoteNetworkInfo.ipv4Addresses() where !ips.contains(item.ip) {
            ips.append(item.ip)
        }
        if let ts = RemoteNetworkInfo.tailscaleInfo() {
            for ip in ts.ips where !ips.contains(ip) { ips.append(ip) }
        }
        for ip in ips { entries.append("IP:\(ip)") }
        return entries.joined(separator: ",")
    }

    private static func generateCertificates(san: String) {
        RemoteHostPaths.ensureDir()
        let openssl = "/usr/bin/openssl"
        let req = RemoteNetworkInfo.runProcess(openssl, [
            "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-days", "3650", "-nodes",
            "-keyout", RemoteHostPaths.keyPEM.path,
            "-out", RemoteHostPaths.certPEM.path,
            "-subj", "/CN=SnipRight Remote Host",
            "-addext", "subjectAltName=\(san)",
        ], timeout: 15)
        guard req.status == 0 else {
            NSLog("SnipRight RemoteHost: 生成自签证书失败 status=\(req.status)")
            return
        }
        let export = RemoteNetworkInfo.runProcess(openssl, [
            "pkcs12", "-export",
            "-out", RemoteHostPaths.identityP12.path,
            "-inkey", RemoteHostPaths.keyPEM.path,
            "-in", RemoteHostPaths.certPEM.path,
            "-passout", "pass:\(RemoteHostConstants.p12Passphrase)",
            "-name", "SnipRight Remote Host",
        ], timeout: 15)
        guard export.status == 0 else {
            NSLog("SnipRight RemoteHost: 导出 PKCS12 失败 status=\(export.status)")
            return
        }
        for url in [RemoteHostPaths.keyPEM, RemoteHostPaths.identityP12] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        try? san.write(to: RemoteHostPaths.sanFile, atomically: true, encoding: .utf8)
    }

    private static func sha256Hex(_ data: Data) -> String {
        data.sha256HexString
    }
}

extension Data {
    var sha256HexString: String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}