import Foundation

/// 主进程统一执行的动作指令。Finder 扩展、状态栏菜单、快捷菜单都只负责发送指令。
public enum MainCommand: Codable, Equatable {
    // 右键菜单
    case newFile(templateID: String, directory: String)
    case open(paths: [String])
    case openWith(appPath: String, paths: [String])
    case runScript(id: String, paths: [String])
    /// mode: "folder" 打开所在目录（进入），"file" 直接打开文件
    case openInApp(appPath: String, paths: [String], mode: String)
    case copyText(text: String)
    case hideFiles(paths: [String])
    case unhideFiles(paths: [String])
    case copyTo(dest: String, paths: [String], move: Bool)
    case embedFolder(paths: [String], directory: String)
    case unembedFolder(paths: [String])
    case compress(paths: [String])
    case decompress(paths: [String])
    case fileHash(paths: [String])
    case showInfo(paths: [String])
    case convertImage(paths: [String], format: String)
    case setWallpaper(path: String)
    case trash(paths: [String])
    case setIcon(paths: [String])
    case resetIcon(paths: [String])
    case lock(paths: [String], lock: Bool)
    case toggleSystemHiddenFiles
    case reveal(paths: [String])
    case chooseFiles
    // 局域网传输
    case lanShare(paths: [String])
    case lanSend(paths: [String])

    // 应用内功能
    case snip
    case pinClipboard
    case pickColor
    case showHistory
    case showSettings
    case showLanShare
    case showQuickMenu
    case closeAllPins
    case resetPinClickThrough
    case toast(message: String)

    /// 指令是否依赖已选中的文件 / 目录
    public var requiresSelection: Bool {
        switch self {
        case .copyTo, .embedFolder, .unembedFolder, .compress, .decompress, .fileHash,
             .showInfo, .convertImage, .setWallpaper, .trash, .setIcon, .resetIcon, .lock,
             .hideFiles, .unhideFiles, .lanShare, .lanSend:
            return true
        default:
            return false
        }
    }
}

public extension Notification.Name {
    /// DistributedNotificationCenter：Finder 扩展 -> 主 App
    static let snipRightCommand = Notification.Name("com.snipright.app.command")
    /// DistributedNotificationCenter：配置发生变化
    static let snipRightConfigChanged = Notification.Name("com.snipright.app.configChanged")
    /// 进程内通知：配置发生变化
    static let configDidChange = Notification.Name("SnipRightConfigDidChange")
    /// 进程内通知：显示某个提示
    static let showToast = Notification.Name("SnipRightShowToast")
}

public enum SnipRightConstants {
    public static let appBundleID = "com.snipright.app"
    public static let finderExtensionBundleID = "com.snipright.app.finder"
    public static let urlScheme = "snipright"
}

/// 包装成 NSObject 以便塞进 NSMenuItem.representedObject
public final class CommandBox: NSObject {
    public let command: MainCommand
    public init(_ command: MainCommand) { self.command = command }
}

/// 跨进程指令传输：先落盘到队列目录，再发分布式通知；主 App 启动时也会排空队列，避免冷启动丢指令。
public enum CommandTransport {
    public static var queueDirectory: URL {
        ConfigStore.appSupportURL.appendingPathComponent("PendingCommands", isDirectory: true)
    }

    public static func send(_ command: MainCommand) {
        let fm = FileManager.default
        try? fm.createDirectory(at: queueDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(command) else { return }
        let name = String(format: "%.6f-%@.json", Date().timeIntervalSince1970, UUID().uuidString)
        let url = queueDirectory.appendingPathComponent(name)
        try? data.write(to: url, options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(
            .snipRightCommand, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// 访达扩展处于沙盒中，其队列目录位于扩展容器内；主 App 需同时排空该目录
    public static var extensionQueueDirectory: URL {
        ConfigStore.extensionContainerSupportURL.appendingPathComponent("PendingCommands", isDirectory: true)
    }

    public static func drain() -> [MainCommand] {
        let fm = FileManager.default
        var commands: [MainCommand] = []
        for dir in [extensionQueueDirectory, queueDirectory] {
            guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard url.pathExtension == "json" else { continue }
                if let data = try? Data(contentsOf: url) {
                    try? fm.removeItem(at: url)
                    if let command = try? JSONDecoder().decode(MainCommand.self, from: data) {
                        commands.append(command)
                    }
                }
            }
        }
        return commands
    }
}