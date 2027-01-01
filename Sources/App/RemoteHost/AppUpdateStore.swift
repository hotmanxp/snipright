import Foundation
import CryptoKit

/// 发布给手机端 lan-agent 的安装包清单。
/// 文件位置：~/Library/Application Support/ZaiHelper/Update/manifest.json
struct AppUpdateManifest: Codable {
    var versionCode: Int
    var versionName: String
    var file: String = "app-debug.apk"
    var sha256: String?
    var size: Int64?
    var notes: String?
    var publishedAt: Double?
}

struct AppUpdatePackage {
    let manifest: AppUpdateManifest
    let fileURL: URL
    let sizeBytes: Int64
    let sha256: String
}

/// ZaiHelper 作为 zai 电脑端服务提供 lan-agent 更新分发的本地仓库。
enum AppUpdateStore {
    static var directory: URL {
        ConfigStore.appSupportURL.appendingPathComponent("Update", isDirectory: true)
    }

    static var manifestURL: URL {
        directory.appendingPathComponent("manifest.json")
    }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 当前已发布的更新包；没有或文件不合法时返回 nil。
    static func currentPackage() -> AppUpdatePackage? {
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(AppUpdateManifest.self, from: data),
              manifest.versionCode > 0,
              !manifest.versionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let safeName = (manifest.file as NSString).lastPathComponent
        guard !safeName.isEmpty, safeName == manifest.file, !safeName.contains("..") else { return nil }
        let fileURL = directory.appendingPathComponent(safeName)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0
        else { return nil }
        let digest = (manifest.sha256 ?? "").lowercased()
        let actual = digest.isEmpty ? ((try? sha256Hex(of: fileURL)) ?? "") : digest
        return AppUpdatePackage(manifest: manifest, fileURL: fileURL, sizeBytes: size, sha256: actual)
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
