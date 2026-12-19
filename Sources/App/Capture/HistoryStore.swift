import AppKit

final class HistoryStore {
    static let shared = HistoryStore()
    private let fm = FileManager.default

    private init() {
        ConfigStore.ensureDirectories()
    }

    func items() -> [URL] {
        let dir = ConfigStore.historyURL
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
    }

    @discardableResult
    func add(_ image: CGImage) -> URL? {
        ConfigStore.ensureDirectories()
        guard let data = image.pngData() else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let url = ConfigStore.historyURL.appendingPathComponent("Snip_\(formatter.string(from: Date())).png")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        trim()
        NotificationCenter.default.post(name: .historyDidChange, object: nil)
        return url
    }

    func remove(_ url: URL) {
        try? fm.removeItem(at: url)
        NotificationCenter.default.post(name: .historyDidChange, object: nil)
    }

    func clear() {
        for url in items() { try? fm.removeItem(at: url) }
        NotificationCenter.default.post(name: .historyDidChange, object: nil)
    }

    private func trim() {
        let maxCount = max(1, ConfigStore.load().capture.maxHistory)
        let urls = items()
        if urls.count > maxCount {
            for url in urls.dropFirst(maxCount) { try? fm.removeItem(at: url) }
        }
    }
}

extension Notification.Name {
    static let historyDidChange = Notification.Name("SnipRightHistoryDidChange")
}