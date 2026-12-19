import Foundation

public enum ConfigStore {
    public static var appSupportURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("SnipRight", isDirectory: true)
    }

    public static var configURL: URL { appSupportURL.appendingPathComponent("config.json") }
    public static var templatesURL: URL { appSupportURL.appendingPathComponent("Templates", isDirectory: true) }
    public static var historyURL: URL { appSupportURL.appendingPathComponent("History", isDirectory: true) }

    /// 访达扩展运行在沙盒中，读取的是其容器内的 Application Support。
    /// 主 App（非沙盒）每次保存配置时会把配置镜像到扩展容器的同一路径下，供扩展读取。
    public static var extensionContainerSupportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(SnipRightConstants.finderExtensionBundleID)/Data/Library/Application Support/SnipRight", isDirectory: true)
    }
    public static var extensionContainerConfigURL: URL {
        extensionContainerSupportURL.appendingPathComponent("config.json")
    }

    public static func ensureDirectories() {
        let fm = FileManager.default
        for url in [appSupportURL, templatesURL, historyURL] {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    public static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL) else {
            return AppConfig.makeDefault()
        }
        do {
            var config = try JSONDecoder().decode(AppConfig.self, from: data)
            config.normalize()
            return config
        } catch {
            NSLog("SnipRight: 读取配置失败，使用默认配置：\(error)")
            return AppConfig.makeDefault()
        }
    }

    public static func loadOrCreate() -> AppConfig {
        ensureDirectories()
        let url = configURL
        if FileManager.default.fileExists(atPath: url.path) {
            let config = load()
            mirrorConfigToExtension()
            return config
        }
        let config = AppConfig.makeDefault()
        save(config)
        return config
    }

    /// 把配置复制到访达扩展容器，供沙盒中的扩展读取最新右键菜单配置
    public static func mirrorConfigToExtension() {
        guard let data = try? Data(contentsOf: configURL) else { return }
        let mirrorDir = extensionContainerSupportURL
        try? FileManager.default.createDirectory(at: mirrorDir, withIntermediateDirectories: true)
        try? data.write(to: mirrorDir.appendingPathComponent("config.json"), options: .atomic)
    }

    public static func save(_ config: AppConfig) {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(config)
            try data.write(to: configURL, options: .atomic)
        } catch {
            NSLog("SnipRight: 保存配置失败：\(error)")
        }
        mirrorConfigToExtension()
        DistributedNotificationCenter.default().postNotificationName(
            .snipRightConfigChanged, object: nil, userInfo: nil, deliverImmediately: true)
        NotificationCenter.default.post(name: .configDidChange, object: nil)
    }
}