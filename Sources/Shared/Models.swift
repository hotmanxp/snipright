import Foundation

// MARK: - 快捷键

public struct Hotkey: Codable, Equatable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32 = 0) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum CarbonModifiers {
    public static let command: UInt32 = 256
    public static let shift: UInt32 = 512
    public static let option: UInt32 = 2048
    public static let control: UInt32 = 4096
}

public struct HotkeyConfig: Codable, Equatable {
    /// F1 截图
    public var snip = Hotkey(keyCode: 122)
    /// F3 剪贴板图片贴图
    public var pin = Hotkey(keyCode: 99)
    /// ⌥⌘C 颜色拾取
    public var colorPicker = Hotkey(keyCode: 8, modifiers: CarbonModifiers.command | CarbonModifiers.option)
    /// ⌥⌘M 快速右键菜单
    public var quickMenu = Hotkey(keyCode: 46, modifiers: CarbonModifiers.command | CarbonModifiers.option)
}

public enum HotkeyFormatter {
    private static let keyNames: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
        28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "空格", 50: "`", 51: "⌫", 53: "⎋",
        64: "F17", 65: ".", 67: "*", 69: "+", 71: "⌧", 75: "/", 76: "⌤", 78: "-", 79: "F18",
        80: "F19", 81: "=", 82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7",
        91: "8", 92: "9", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 107: "F14", 109: "F10", 111: "F12", 113: "F15", 114: "?",
        115: "↖", 116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    public static func string(keyCode: UInt32, modifiers: UInt32) -> String {
        var text = ""
        if modifiers & CarbonModifiers.control != 0 { text += "⌃" }
        if modifiers & CarbonModifiers.option != 0 { text += "⌥" }
        if modifiers & CarbonModifiers.shift != 0 { text += "⇧" }
        if modifiers & CarbonModifiers.command != 0 { text += "⌘" }
        text += keyNames[keyCode] ?? "Key\(keyCode)"
        return text
    }

    public static func string(for hotkey: Hotkey?) -> String {
        guard let hotkey else { return "未设置" }
        return string(keyCode: hotkey.keyCode, modifiers: hotkey.modifiers)
    }
}

// MARK: - 文件模板

public struct FileTemplate: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var ext: String
    public var baseName: String
    /// 特殊完整文件名（如 ".gitignore"），设置后忽略 baseName/ext
    public var fileName: String?
    /// 内置文本模板内容
    public var content: String?
    /// 应用包内资源文件名（如 "Template.docx"）
    public var resource: String?
    /// 用户自定义模板源文件路径
    public var templatePath: String?
    public var builtin: Bool
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, ext: String, baseName: String = "未命名",
                fileName: String? = nil, content: String? = nil, resource: String? = nil,
                templatePath: String? = nil, builtin: Bool = false, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.ext = ext
        self.baseName = baseName
        self.fileName = fileName
        self.content = content
        self.resource = resource
        self.templatePath = templatePath
        self.builtin = builtin
        self.enabled = enabled
    }

    public var menuTitle: String {
        if let fileName, !fileName.isEmpty { return "\(name) (\(fileName))" }
        return "\(name) (.\(ext))"
    }
}

public extension FileTemplate {
    static let defaults: [FileTemplate] = [
        FileTemplate(id: "txt", name: "文本", ext: "txt", content: "", builtin: true),
        FileTemplate(id: "md", name: "Markdown", ext: "md", content: "# 标题\n\n", builtin: true),
        FileTemplate(id: "rtf", name: "富文本", ext: "rtf",
                     content: "{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}}\\f0\\fs24 \\par}", builtin: true),
        FileTemplate(id: "html", name: "HTML", ext: "html",
                     content: "<!DOCTYPE html>\n<html lang=\"zh-CN\">\n<head>\n  <meta charset=\"UTF-8\">\n  <title>未命名</title>\n</head>\n<body>\n\n</body>\n</html>\n", builtin: true),
        FileTemplate(id: "xml", name: "XML", ext: "xml", content: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<root>\n</root>\n", builtin: true),
        FileTemplate(id: "json", name: "JSON", ext: "json", content: "{\n  \n}\n", builtin: true),
        FileTemplate(id: "js", name: "JavaScript", ext: "js", content: "\n", builtin: true),
        FileTemplate(id: "py", name: "Python", ext: "py", content: "#!/usr/bin/env python3\n", builtin: true),
        FileTemplate(id: "sh", name: "Shell", ext: "sh", content: "#!/bin/bash\n", builtin: true),
        FileTemplate(id: "css", name: "CSS", ext: "css", content: "\n", builtin: true),
        FileTemplate(id: "docx", name: "Word 文档", ext: "docx", resource: "Template.docx", builtin: true),
        FileTemplate(id: "xlsx", name: "Excel 表格", ext: "xlsx", resource: "Template.xlsx", builtin: true),
        FileTemplate(id: "pptx", name: "PowerPoint 演示", ext: "pptx", resource: "Template.pptx", builtin: true),
        FileTemplate(id: "gitignore", name: "Git 忽略文件", ext: "gitignore", fileName: ".gitignore",
                     content: ".DS_Store\n", builtin: true),
    ]
}

// MARK: - 常用目录 / 应用 / 脚本 / 启动器

public struct CommonFolder: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var path: String
    public var showSubfolders: Bool

    public init(id: String = UUID().uuidString, name: String, path: String, showSubfolders: Bool = true) {
        self.id = id
        self.name = name
        self.path = path
        self.showSubfolders = showSubfolders
    }
}

public struct CommonApp: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var path: String

    public init(id: String = UUID().uuidString, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

public enum ScriptKind: String, Codable, CaseIterable {
    case shell
    case appleScript

    public var title: String {
        switch self {
        case .shell: return "Shell 脚本"
        case .appleScript: return "AppleScript 脚本"
        }
    }
}

public struct CommonScript: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: ScriptKind
    public var content: String
    public var builtin: Bool
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, kind: ScriptKind = .shell,
                content: String, builtin: Bool = false, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.content = content
        self.builtin = builtin
        self.enabled = enabled
    }
}

/// 编辑器 / 终端等“用指定 App 打开”的配置
public struct LauncherEntry: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var appPath: String
    public var menuTitle: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, appPath: String,
                menuTitle: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.menuTitle = menuTitle
        self.enabled = enabled
    }
}

// MARK: - 菜单配置

public struct MenuConfig: Codable, Equatable {
    public var order: [String]
    public var enabled: [String: Bool]

    public init(order: [String] = [], enabled: [String: Bool] = [:]) {
        self.order = order
        self.enabled = enabled
    }

    public static let staticKeys: [String] = [
        "newFile", "commonFolders", "commonApps", "commonScripts",
        "iconTools", "colorPicker", "lanShare", "copyPath", "copyName",
        "hideFiles", "unhideFiles", "moreTools",
    ]

    public func isEnabled(_ key: String) -> Bool {
        enabled[key] ?? true
    }

    public static func title(for key: String, config: AppConfig) -> String {
        switch key {
        case "newFile": return "新建文件"
        case "commonFolders": return "常用目录"
        case "commonApps": return "常用APP"
        case "commonScripts": return "常用脚本"
        case "iconTools": return "文件(夹)图标"
        case "colorPicker": return "颜色拾取"
        case "lanShare": return "局域网传输"
        case "copyPath": return "拷贝路径"
        case "copyName": return "复制文件(夹)名"
        case "hideFiles": return "隐藏全部文件"
        case "unhideFiles": return "取消隐藏文件"
        case "moreTools": return "更多工具"
        default:
            if key.hasPrefix("editor:") {
                let id = String(key.dropFirst("editor:".count))
                return config.editors.first(where: { $0.id == id })?.menuTitle ?? "进入编辑器"
            }
            if key.hasPrefix("terminal:") {
                let id = String(key.dropFirst("terminal:".count))
                return config.terminals.first(where: { $0.id == id })?.menuTitle ?? "进入终端"
            }
            return key
        }
    }
}

// MARK: - 通用 / 截图设置

public struct GeneralConfig: Codable, Equatable {
    public var showMenuBarIcon = true
    public var showDockIcon = false
    public var launchAtLogin = false
    public var openAfterCreate = false
    public var showToasts = true
    public var showWindowHighlight = true
    public var enableQuickMenu = true
}

public enum ImageFormat: String, Codable, CaseIterable {
    case png
    case jpg

    public var title: String {
        switch self {
        case .png: return "PNG（无损）"
        case .jpg: return "JPG（体积小）"
        }
    }

    public var ext: String { rawValue }
}

public enum ColorFormat: String, Codable, CaseIterable {
    case hex
    case hexNoHash
    case rgb
    case hsl
    case nsColor

    public var title: String {
        switch self {
        case .hex: return "HEX（#RRGGBB）"
        case .hexNoHash: return "HEX（无 #）"
        case .rgb: return "RGB（r, g, b）"
        case .hsl: return "HSL（h, s%, l%）"
        case .nsColor: return "NSColor 代码"
        }
    }
}

public struct CaptureConfig: Codable, Equatable {
    public var saveFolder = "~/Desktop/snapshot"
    public var filePrefix = "Snip_"
    public var format: ImageFormat = .png
    public var autoCopyOnConfirm = true
    public var showMagnifier = true
    public var magnifierZoom = 8.0
    public var pinAlwaysOnTop = true
    public var closePinOnDoubleClick = true
    public var colorFormat: ColorFormat = .hex
    public var maxHistory = 50
    public var mosaicBlock = 10.0
    public var blurRadius = 12.0
    public var showHoverWindow = true
}

// MARK: - 局域网传输

public struct LanShareConfig: Codable, Equatable {
    /// 是否开启局域网文件共享与传输服务
    public var enabled = false
    /// 在其他设备上显示的名称（留空则使用电脑名称）
    public var deviceName = ""
    /// HTTP 服务端口（1024–65535）
    public var port = 39271
    /// 接收到的文件保存目录
    public var receiveFolder = "~/Downloads/SnipRight 接收"
    /// 允许局域网内的设备（网页 / 其他 SnipRight）向本机发送文件
    public var allowUpload = true
    /// 自动接收文件；关闭后每次接收前都会询问
    public var autoAccept = true
    /// 自动同步的文件夹：目录里的文件会逐个出现在共享列表中，增删改实时刷新
    public var autoSyncFolders: [String] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, deviceName, port, receiveFolder, allowUpload, autoAccept, autoSyncFolders
    }

    /// 容错解码：旧版本 config.json 缺少新增字段时回退到默认值
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 39271
        receiveFolder = try c.decodeIfPresent(String.self, forKey: .receiveFolder) ?? "~/Downloads/SnipRight 接收"
        allowUpload = try c.decodeIfPresent(Bool.self, forKey: .allowUpload) ?? true
        autoAccept = try c.decodeIfPresent(Bool.self, forKey: .autoAccept) ?? true
        autoSyncFolders = try c.decodeIfPresent([String].self, forKey: .autoSyncFolders) ?? []
    }
}

// MARK: - 远程控制（被控端）

public enum RemoteVideoCodec: String, Codable, CaseIterable {
    case h264
    case hevc

    public var title: String {
        switch self {
        case .h264: return "H.264（兼容性最好）"
        case .hevc: return "HEVC / H.265（体积更小）"
        }
    }
}

public enum RemoteStreamMode: String, Codable, CaseIterable {
    case maxxing
    case dataSaver

    public var title: String {
        switch self {
        case .maxxing: return "拉满（Maxxing）"
        case .dataSaver: return "省流（Data Saver）"
        }
    }
}

/// SnipRight 远程控制被控端配置。
public struct RemoteHostConfig: Codable, Equatable {
    /// 被控端服务总开关（开启后立即监听端口，等待浏览器控制端接入）
    public var enabled = false
    /// HTTPS / WebSocket 监听端口，默认 7443（与 TailRemote 一致）
    public var port = 7443
    /// 视频编码器：H.264 兼容性最好；HEVC 在 Apple Silicon 上体积更小
    public var codec: RemoteVideoCodec = .h264
    /// 帧率上限：30 / 60 / 90 / 120 / 144
    public var maxFrameRate = 60
    /// 画面长边上限（像素）：1280 / 1920 / 2560 / 3840
    public var maxDimension = 2560
    /// 是否把鼠标指针画进画面
    public var showCursor = true
    /// 是否允许控制端注入键鼠事件
    public var allowInput = true
    /// 是否允许控制端写入被控端剪贴板
    public var allowClipboard = true
    /// 是否允许来自公网 IP 的连接（默认只允许回环 / 局域网 / Tailscale 等私有地址）
    public var allowPublicAccess = false
    /// 默认码率模式（控制端也可以在页面上切换）
    public var streamMode: RemoteStreamMode = .maxxing
    /// 被控端状态栏菜单是否显示已开启提示（保留）
    public var showInMenuBar = true
    /// 是否允许控制端使用「远程终端」（被控端托管的 PTY 会话，默认开启）
    public var allowTerminal = true

    enum CodingKeys: String, CodingKey {
        case enabled, port, codec, maxFrameRate, maxDimension, showCursor
        case allowInput, allowClipboard, allowPublicAccess, streamMode, showInMenuBar
        case allowTerminal
    }

    public init() {}

    /// 容错解码：旧版本 config.json 没有 allowTerminal 等新增字段时回退默认值，避免整份配置被重置
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RemoteHostConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? d.port
        codec = try c.decodeIfPresent(RemoteVideoCodec.self, forKey: .codec) ?? d.codec
        maxFrameRate = try c.decodeIfPresent(Int.self, forKey: .maxFrameRate) ?? d.maxFrameRate
        maxDimension = try c.decodeIfPresent(Int.self, forKey: .maxDimension) ?? d.maxDimension
        showCursor = try c.decodeIfPresent(Bool.self, forKey: .showCursor) ?? d.showCursor
        allowInput = try c.decodeIfPresent(Bool.self, forKey: .allowInput) ?? d.allowInput
        allowClipboard = try c.decodeIfPresent(Bool.self, forKey: .allowClipboard) ?? d.allowClipboard
        allowPublicAccess = try c.decodeIfPresent(Bool.self, forKey: .allowPublicAccess) ?? d.allowPublicAccess
        streamMode = try c.decodeIfPresent(RemoteStreamMode.self, forKey: .streamMode) ?? d.streamMode
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? d.showInMenuBar
        allowTerminal = try c.decodeIfPresent(Bool.self, forKey: .allowTerminal) ?? d.allowTerminal
    }

    public mutating func clamp() {
        if port < 1024 || port > 65535 { port = 7443 }
        if ![30, 60, 90, 120, 144].contains(maxFrameRate) { maxFrameRate = 60 }
        if ![1280, 1920, 2560, 3840].contains(maxDimension) { maxDimension = 2560 }
    }
}

// MARK: - 转码服务（VT-FRC 视频插帧控制台）

public struct TranscodeConfig: Codable, Equatable {
    /// 是否由 ZaiHelper 随应用启动并托管该服务（默认开启）
    public var enabled = true
    /// HTTP 服务端口（默认 8780，与 lan-agent「视频插帧控制台」一致）
    public var port = 8780
    /// vt-ui 目录（内含 serve.py；留空回落 ~/soft/vt-ui）
    public var directory = "~/soft/vt-ui"

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, port, directory
    }

    /// 容错解码：旧版本 config.json 缺少新增字段时回退默认值
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TranscodeConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? d.port
        directory = try c.decodeIfPresent(String.self, forKey: .directory) ?? d.directory
    }

    public mutating func clamp() {
        if port < 1024 || port > 65535 { port = 8780 }
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        directory = trimmed.isEmpty ? "~/soft/vt-ui" : trimmed
    }
}

// MARK: - 总配置

public struct AppConfig: Codable, Equatable {
    public var general = GeneralConfig()
    public var menu = MenuConfig()
    public var templates: [FileTemplate] = FileTemplate.defaults
    public var commonFolders: [CommonFolder] = []
    public var commonApps: [CommonApp] = []
    public var scripts: [CommonScript] = []
    public var editors: [LauncherEntry] = []
    public var terminals: [LauncherEntry] = []
    public var capture = CaptureConfig()
    public var hotkeys = HotkeyConfig()
public var lanShare = LanShareConfig()
    public var remote = RemoteHostConfig()
    public var transcode = TranscodeConfig()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case general, menu, templates, commonFolders, commonApps, scripts
        case editors, terminals, capture, hotkeys, lanShare, remote, transcode
    }

    /// 容错解码：旧版本 config.json 缺少新增字段时回退到默认值，避免整份配置被重置
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppConfig.makeDefault()
        general = try container.decodeIfPresent(GeneralConfig.self, forKey: .general) ?? GeneralConfig()
        menu = try container.decodeIfPresent(MenuConfig.self, forKey: .menu) ?? MenuConfig()
        templates = try container.decodeIfPresent([FileTemplate].self, forKey: .templates) ?? FileTemplate.defaults
        commonFolders = try container.decodeIfPresent([CommonFolder].self, forKey: .commonFolders) ?? fallback.commonFolders
        commonApps = try container.decodeIfPresent([CommonApp].self, forKey: .commonApps) ?? fallback.commonApps
        scripts = try container.decodeIfPresent([CommonScript].self, forKey: .scripts) ?? fallback.scripts
        editors = try container.decodeIfPresent([LauncherEntry].self, forKey: .editors) ?? fallback.editors
        terminals = try container.decodeIfPresent([LauncherEntry].self, forKey: .terminals) ?? fallback.terminals
        capture = try container.decodeIfPresent(CaptureConfig.self, forKey: .capture) ?? CaptureConfig()
        hotkeys = try container.decodeIfPresent(HotkeyConfig.self, forKey: .hotkeys) ?? HotkeyConfig()
        lanShare = try container.decodeIfPresent(LanShareConfig.self, forKey: .lanShare) ?? LanShareConfig()
        remote = try container.decodeIfPresent(RemoteHostConfig.self, forKey: .remote) ?? RemoteHostConfig()
        transcode = try container.decodeIfPresent(TranscodeConfig.self, forKey: .transcode) ?? TranscodeConfig()
    }

    public static func makeDefault() -> AppConfig {
        var config = AppConfig()
        config.templates = FileTemplate.defaults
        config.commonFolders = defaultFolders()
        config.commonApps = defaultApps()
        config.scripts = defaultScripts()
        config.editors = defaultEditors()
        config.terminals = defaultTerminals()
        config.normalize()
        return config
    }

    public mutating func normalize() {
        remote.clamp()
        transcode.clamp()
        var seen = Set<String>()
        let editorKeys = editors.map { "editor:\($0.id)" }
        let terminalKeys = terminals.map { "terminal:\($0.id)" }
        let valid = Set(MenuConfig.staticKeys + editorKeys + terminalKeys)
        var result: [String] = []
        for key in menu.order where valid.contains(key) && !seen.contains(key) {
            result.append(key)
            seen.insert(key)
        }
        // 规范顺序：新建/常用 → 编辑器 → 图标/取色/局域网 → 终端 → 拷贝/隐藏/更多
        let canonical: [String] =
            ["newFile", "commonFolders", "commonApps", "commonScripts"] + editorKeys +
            ["iconTools", "colorPicker", "lanShare"] + terminalKeys +
            ["copyPath", "copyName", "hideFiles", "unhideFiles", "moreTools"]
        for key in canonical where !seen.contains(key) {
            // 找到规范顺序中前一个已在 result 中的键，插到它后面；否则插到最前
            var insertIndex = 0
            if let ci = canonical.firstIndex(of: key), ci > 0 {
                for prev in canonical[..<ci].reversed() {
                    if let idx = result.firstIndex(of: prev) {
                        insertIndex = idx + 1
                        break
                    }
                }
            }
            result.insert(key, at: insertIndex)
            seen.insert(key)
        }
        for key in MenuConfig.staticKeys where !seen.contains(key) {
            result.append(key)
            seen.insert(key)
        }
        menu.order = result
        // 规范化局域网端口
        if lanShare.port < 1024 || lanShare.port > 65535 { lanShare.port = 39271 }
        // 自动同步文件夹：去空白、展开 ~、去重
        var seenSyncFolders = Set<String>()
        lanShare.autoSyncFolders = lanShare.autoSyncFolders.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let expanded = (trimmed as NSString).expandingTildeInPath
            return seenSyncFolders.insert(expanded).inserted ? expanded : nil
        }
    }

    // MARK: 默认数据

    static func home(_ relative: String) -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(relative)
    }

    static func firstExisting(_ candidates: [String]) -> String? {
        for path in candidates {
            let expanded = (path as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) { return expanded }
        }
        return nil
    }

    static func defaultFolders() -> [CommonFolder] {
        var folders: [CommonFolder] = [
            CommonFolder(id: "folder-desktop", name: "桌面", path: home("Desktop")),
            CommonFolder(id: "folder-documents", name: "文稿", path: home("Documents")),
            CommonFolder(id: "folder-downloads", name: "下载", path: home("Downloads")),
        ]
        if FileManager.default.fileExists(atPath: home("code")) {
            folders.append(CommonFolder(id: "folder-code", name: "代码", path: home("code")))
        }
        folders.append(CommonFolder(id: "folder-applications", name: "应用程序", path: "/Applications"))
        return folders
    }

    static func defaultApps() -> [CommonApp] {
        let candidates: [(String, [String])] = [
            ("Visual Studio Code", ["/Applications/Visual Studio Code.app", "~/soft/Visual Studio Code.app"]),
            ("Zed", ["/Applications/Zed.app"]),
            ("终端", ["/System/Applications/Utilities/Terminal.app"]),
            ("iTerm2", ["/Applications/iTerm.app"]),
            ("Ghostty", ["/Applications/Ghostty.app"]),
            ("Safari 浏览器", ["/Applications/Safari.app"]),
            ("Google Chrome", ["/Applications/Google Chrome.app"]),
            ("文本编辑", ["/System/Applications/TextEdit.app"]),
            ("计算器", ["/System/Applications/Calculator.app"]),
        ]
        var apps: [CommonApp] = []
        for (name, paths) in candidates {
            if let existing = firstExisting(paths) {
                apps.append(CommonApp(id: "app-\(name)", name: name, path: existing))
            }
        }
        return apps
    }

    static func defaultScripts() -> [CommonScript] {
        [
            CommonScript(id: "script-copy-name", name: "复制文件(夹)名到剪贴板", kind: .shell,
                         content: "printf '%s\\n' @rfname | pbcopy", builtin: true),
            CommonScript(id: "script-mkdir-same-name", name: "基于文件新建同名文件夹", kind: .shell,
                         content: "for f in @rfpath; do\n  d=\"${f%.*}\"\n  mkdir -p \"$d\"\ndone", builtin: true),
            CommonScript(id: "script-tar", name: "Tar 压缩", kind: .shell,
                         content: "for f in @rfpath; do\n  tar -czf \"${f}.tar.gz\" -C \"$(dirname \"$f\")\" \"$(basename \"$f\")\"\ndone", builtin: true),
            CommonScript(id: "script-open-folder", name: "打开所在位置", kind: .appleScript,
                         content: "tell application \"Finder\"\n  activate\n  open (POSIX file @rfpos)\nend tell", builtin: true),
        ]
    }

    static func defaultEditors() -> [LauncherEntry] {
        var editors: [LauncherEntry] = []
        let codePath = firstExisting(["/Applications/Visual Studio Code.app", "~/soft/Visual Studio Code.app"]) ?? "/Applications/Visual Studio Code.app"
        editors.append(LauncherEntry(id: "editor-vscode", name: "Visual Studio Code", appPath: codePath,
                                     menuTitle: "进入 Visual Studio Code"))
        if let zed = firstExisting(["/Applications/Zed.app"]) {
            editors.append(LauncherEntry(id: "editor-zed", name: "Zed", appPath: zed, menuTitle: "进入 Zed"))
        }
        if let cursor = firstExisting(["/Applications/Cursor.app"]) {
            editors.append(LauncherEntry(id: "editor-cursor", name: "Cursor", appPath: cursor, menuTitle: "进入 Cursor"))
        }
        editors.append(LauncherEntry(id: "editor-sublime", name: "Sublime Text",
                                     appPath: "/Applications/Sublime Text.app", menuTitle: "进入 Sublime Text"))
        return editors
    }

    static func defaultTerminals() -> [LauncherEntry] {
        var terminals: [LauncherEntry] = [
            LauncherEntry(id: "terminal-apple", name: "终端", appPath: "/System/Applications/Utilities/Terminal.app",
                          menuTitle: "进入终端"),
        ]
        if let iterm = firstExisting(["/Applications/iTerm.app", "/Applications/iTerm2.app"]) {
            terminals.append(LauncherEntry(id: "terminal-iterm", name: "iTerm2", appPath: iterm, menuTitle: "进入 iTerm2"))
        }
        if let ghostty = firstExisting(["/Applications/Ghostty.app"]) {
            terminals.append(LauncherEntry(id: "terminal-ghostty", name: "Ghostty", appPath: ghostty, menuTitle: "进入 Ghostty"))
        }
        return terminals
    }
}