import AppKit

/// 所有菜单项点击后通过单例派发，避免 builder 生命周期问题
public final class MenuCommandDispatcher: NSObject {
    public static let shared = MenuCommandDispatcher()
    public var handler: ((MainCommand) -> Void)?

    @objc public func fire(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? CommandBox else { return }
        handler?(box.command)
    }
}

public struct MenuContext {
    public var config: AppConfig
    /// 有效目标：选中项；没有选中项时为当前容器目录（桌面 / 当前文件夹）
    public var targets: [URL]
    /// 是否真的有选中项
    public var isSelection: Bool
    /// 新建文件等操作的基准目录
    public var baseDirectory: URL

    public init(config: AppConfig, targets: [URL], isSelection: Bool, baseDirectory: URL) {
        self.config = config
        self.targets = targets
        self.isSelection = isSelection
        self.baseDirectory = baseDirectory
    }
}

public final class MenuBuilder {
    public let context: MenuContext

    public init(context: MenuContext) {
        self.context = context
    }

    public var targetPaths: [String] { context.targets.map { $0.path } }

    public func buildItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let config = context.config
        for key in config.menu.order where config.menu.isEnabled(key) {
            guard let item = buildItem(for: key, config: config) else { continue }
            items.append(item)
        }
        return items
    }

    // MARK: - 单项构建

    private func buildItem(for key: String, config: AppConfig) -> NSMenuItem? {
        switch key {
        case "newFile":
            return newFileItem(config: config)
        case "commonFolders":
            return commonFoldersItem(config: config)
        case "commonApps":
            return commonAppsItem(config: config)
        case "commonScripts":
            return commonScriptsItem(config: config)
        case "iconTools":
            return iconToolsItem()
        case "colorPicker":
            return makeItem(title: "颜色拾取", symbol: "eyedropper", command: .pickColor)
        case "lanShare":
            return lanShareItem()
        case "copyPath":
            let paths = targetPaths
            return makeItem(title: "拷贝路径", symbol: "doc.on.doc",
                            command: .copyText(text: paths.joined(separator: "\n")),
                            enabled: !paths.isEmpty)
        case "copyName":
            let names = context.targets.map { $0.lastPathComponent }.joined(separator: "\n")
            return makeItem(title: "复制文件(夹)名", symbol: "textformat.abc",
                            command: .copyText(text: names), enabled: !context.targets.isEmpty)
        case "hideFiles":
            return makeItem(title: "隐藏全部文件", symbol: "eye.slash",
                            command: .hideFiles(paths: targetPaths), enabled: context.isSelection)
        case "unhideFiles":
            return makeItem(title: "取消隐藏文件", symbol: "eye",
                            command: .unhideFiles(paths: targetPaths), enabled: context.isSelection)
        case "moreTools":
            return moreToolsItem(config: config)
        default:
            if key.hasPrefix("editor:") {
                let id = String(key.dropFirst("editor:".count))
                guard let editor = config.editors.first(where: { $0.id == id }), editor.enabled else { return nil }
                let item = makeItem(title: editor.menuTitle, symbol: nil,
                                    command: .openInApp(appPath: editor.appPath, paths: targetPaths, mode: "folder"))
                item.image = NSImage.appIcon(at: editor.appPath, size: 16)
                return item
            }
            if key.hasPrefix("terminal:") {
                let id = String(key.dropFirst("terminal:".count))
                guard let terminal = config.terminals.first(where: { $0.id == id }), terminal.enabled else { return nil }
                let item = makeItem(title: terminal.menuTitle, symbol: nil,
                                    command: .openInApp(appPath: terminal.appPath, paths: targetPaths, mode: "folder"))
                item.image = NSImage.appIcon(at: terminal.appPath, size: 16)
                return item
            }
            return nil
        }
    }

    // MARK: - 各菜单分组

    private func newFileItem(config: AppConfig) -> NSMenuItem {
        let templates = config.templates.filter { $0.enabled }
        if templates.isEmpty {
            let empty = NSMenuItem(title: "暂无可用模板", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return submenuItem(title: "新建文件", symbol: "doc.badge.plus", items: [empty])
        }
        let dir = context.baseDirectory.path
        let items = templates.map { template -> NSMenuItem in
            makeItem(title: template.menuTitle, symbol: templateSymbol(template.ext),
                     command: .newFile(templateID: template.id, directory: dir))
        }
        return submenuItem(title: "新建文件", symbol: "doc.badge.plus", items: items)
    }

    private func templateSymbol(_ ext: String) -> String {
        switch ext.lowercased() {
        case "txt", "md", "rtf", "docx": return "doc.text"
        case "xlsx": return "tablecells"
        case "pptx": return "play.rectangle"
        case "html", "xml", "json", "js", "py", "sh", "css": return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }

    private func commonFoldersItem(config: AppConfig) -> NSMenuItem {
        let folders = config.commonFolders
        if folders.isEmpty {
            let empty = NSMenuItem(title: "暂无常用目录（可在偏好设置中添加）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return submenuItem(title: "常用目录", symbol: "folder", items: [empty])
        }
        let firstTerminal = config.terminals.first { $0.enabled }
        let firstEditor = config.editors.first { $0.enabled }
        let fm = FileManager.default
        var items: [NSMenuItem] = []
        for folder in folders {
            let path = SharedUtils.expandPath(folder.path)
            let url = URL(fileURLWithPath: path)
            guard fm.fileExists(atPath: path) else {
                let missing = NSMenuItem(title: "\(folder.name)（路径不存在）", action: nil, keyEquivalent: "")
                missing.isEnabled = false
                missing.image = NSImage.symbol("folder.badge.questionmark", size: 14)
                items.append(missing)
                continue
            }
            var children: [URL] = []
            if folder.showSubfolders,
               let list = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) {
                children = list.filter { SharedUtils.isDirectory($0) }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                if children.count > 20 { children = Array(children.prefix(20)) }
            }
            if children.isEmpty {
                let item = makeItem(title: folder.name, symbol: nil, command: .open(paths: [path]))
                item.image = NSImage.appIcon(at: path, size: 16)
                items.append(item)
            } else {
                var subItems: [NSMenuItem] = []
                for child in children {
                    let childItem = makeItem(title: child.lastPathComponent, symbol: nil,
                                             command: .open(paths: [child.path]))
                    childItem.image = NSImage.appIcon(at: child.path, size: 16)
                    subItems.append(childItem)
                }
                subItems.append(.separator())
                let open = makeItem(title: "打开“\(folder.name)”", symbol: "folder", command: .open(paths: [path]))
                subItems.append(open)
                if let terminal = firstTerminal {
                    let terminalItem = makeItem(title: "在 \(terminal.name) 中打开", symbol: "terminal",
                                                command: .openInApp(appPath: terminal.appPath, paths: [path], mode: "folder"))
                    subItems.append(terminalItem)
                }
                if let editor = firstEditor {
                    let editorItem = makeItem(title: "用 \(editor.name) 打开", symbol: nil,
                                              command: .openInApp(appPath: editor.appPath, paths: [path], mode: "folder"))
                    editorItem.image = NSImage.appIcon(at: editor.appPath, size: 16)
                    subItems.append(editorItem)
                }
                subItems.append(makeItem(title: "拷贝路径", symbol: "doc.on.doc", command: .copyText(text: path)))
                let parent = submenuItem(title: folder.name, symbol: nil, items: subItems)
                parent.image = NSImage.appIcon(at: path, size: 16)
                items.append(parent)
            }
        }
        return submenuItem(title: "常用目录", symbol: "folder", items: items)
    }

    private func commonAppsItem(config: AppConfig) -> NSMenuItem {
        let apps = config.commonApps
        if apps.isEmpty {
            let empty = NSMenuItem(title: "暂无常用 APP（可在偏好设置中添加）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return submenuItem(title: "常用APP", symbol: "square.grid.2x2", items: [empty])
        }
        let fm = FileManager.default
        let items = apps.map { app -> NSMenuItem in
            let exists = fm.fileExists(atPath: app.path)
            let paths = context.isSelection ? targetPaths : []
            let title = exists ? app.name : "\(app.name)（未安装）"
            let item = makeItem(title: title, symbol: nil, command: .openWith(appPath: app.path, paths: paths), enabled: true)
            item.image = NSImage.appIcon(at: exists ? app.path : "/Applications", size: 16)
            return item
        }
        return submenuItem(title: "常用APP", symbol: "square.grid.2x2", items: items)
    }

    private func commonScriptsItem(config: AppConfig) -> NSMenuItem {
        let scripts = config.scripts.filter { $0.enabled }
        if scripts.isEmpty {
            let empty = NSMenuItem(title: "暂无常用脚本（可在偏好设置中添加）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return submenuItem(title: "常用脚本", symbol: "chevron.left.forwardslash.chevron.right", items: [empty])
        }
        let items = scripts.map { script in
            makeItem(title: script.name, symbol: script.kind == .shell ? "terminal" : "applescript",
                     command: .runScript(id: script.id, paths: targetPaths))
        }
        return submenuItem(title: "常用脚本", symbol: "chevron.left.forwardslash.chevron.right", items: items)
    }

    private func lanShareItem() -> NSMenuItem {
        let count = context.targets.count
        let share = makeItem(title: context.isSelection ? "共享所选文件（\(count)）" : "共享所选文件",
                             symbol: "square.and.arrow.up", command: .lanShare(paths: targetPaths),
                             enabled: context.isSelection)
        let send = makeItem(title: "发送所选文件到设备…", symbol: "paperplane",
                            command: .lanSend(paths: targetPaths), enabled: context.isSelection)
        let open = makeItem(title: "打开局域网传输…", symbol: "antenna.radiowaves.left.and.right",
                            command: .showLanShare)
        return submenuItem(title: "局域网传输", symbol: "antenna.radiowaves.left.and.right",
                           items: [share, send, .separator(), open])
    }

    private func iconToolsItem() -> NSMenuItem {
        let set = makeItem(title: "选择图片设置图标…", symbol: "photo", command: .setIcon(paths: targetPaths),
                           enabled: context.isSelection)
        let reset = makeItem(title: "恢复默认图标", symbol: "arrow.counterclockwise", command: .resetIcon(paths: targetPaths),
                             enabled: context.isSelection)
        return submenuItem(title: "文件(夹)图标", symbol: "photo.on.rectangle.angled", items: [set, reset])
    }

    private func moreToolsItem(config: AppConfig) -> NSMenuItem {
        let selection = context.isSelection ? targetPaths : []
        var items: [NSMenuItem] = []

        // 复制到 / 移动到
        let copyItems = config.commonFolders.map { folder -> NSMenuItem in
            let dest = SharedUtils.expandPath(folder.path)
            return makeItem(title: folder.name, symbol: nil,
                            command: .copyTo(dest: dest, paths: selection, move: false),
                            enabled: context.isSelection)
        }
        if copyItems.isEmpty {
            let empty = NSMenuItem(title: "暂无常用目录", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            items.append(submenuItem(title: "复制到", symbol: "doc.on.doc", items: [empty]))
        } else {
            items.append(submenuItem(title: "复制到", symbol: "doc.on.doc", items: copyItems))
        }
        let moveItems = config.commonFolders.map { folder -> NSMenuItem in
            let dest = SharedUtils.expandPath(folder.path)
            return makeItem(title: folder.name, symbol: nil, command: .copyTo(dest: dest, paths: selection, move: true),
                            enabled: context.isSelection)
        }
        items.append(submenuItem(title: "移动到", symbol: "arrow.right.doc.on.clipboard", items: moveItems))
        items.append(.separator())

        items.append(makeItem(title: "嵌入文件夹…", symbol: "folder.badge.plus",
                              command: .embedFolder(paths: selection, directory: context.baseDirectory.path),
                              enabled: context.isSelection))
        items.append(makeItem(title: "取消嵌入文件夹", symbol: "folder.badge.minus",
                              command: .unembedFolder(paths: selection), enabled: context.isSelection))
        items.append(.separator())
        items.append(makeItem(title: "压缩为 ZIP", symbol: "archivebox", command: .compress(paths: selection),
                              enabled: context.isSelection))
        items.append(makeItem(title: "解压", symbol: "archivebox.fill", command: .decompress(paths: selection),
                              enabled: context.isSelection))
        items.append(.separator())
        items.append(makeItem(title: "文件哈希…", symbol: "number", command: .fileHash(paths: selection),
                              enabled: context.isSelection))
        items.append(makeItem(title: "显示简介", symbol: "info.circle", command: .showInfo(paths: targetPaths)))
        items.append(makeItem(title: "图片转 PNG", symbol: "photo", command: .convertImage(paths: selection, format: "png"),
                              enabled: context.isSelection))
        items.append(makeItem(title: "图片转 JPG", symbol: "photo.fill", command: .convertImage(paths: selection, format: "jpg"),
                              enabled: context.isSelection))
        items.append(makeItem(title: "设为桌面壁纸", symbol: "desktopcomputer", command: .setWallpaper(path: selection.first ?? ""),
                              enabled: context.isSelection && !selection.isEmpty))
        items.append(.separator())
        items.append(makeItem(title: "锁定", symbol: "lock", command: .lock(paths: selection, lock: true),
                              enabled: context.isSelection))
        items.append(makeItem(title: "解锁", symbol: "lock.open", command: .lock(paths: selection, lock: false),
                              enabled: context.isSelection))
        items.append(makeItem(title: "彻底删除…", symbol: "trash", command: .trash(paths: selection),
                              enabled: context.isSelection))
        items.append(.separator())
        let finderHidden = makeItem(title: "显示 / 隐藏系统隐藏文件", symbol: "eye.trianglebadge.exclamationmark",
                                    command: .toggleSystemHiddenFiles)
        items.append(finderHidden)
        return submenuItem(title: "更多工具", symbol: "wrench.and.screwdriver", items: items)
    }

    private func relabel(_ item: NSMenuItem, command: MainCommand) -> NSMenuItem {
        item.representedObject = CommandBox(command)
        return item
    }

    private func folderPath(of item: NSMenuItem) -> String {
        if let box = item.representedObject as? CommandBox, case let .copyTo(dest, _, _) = box.command { return dest }
        return ""
    }

    // MARK: - 基础构造

    private func makeItem(title: String, symbol: String?, command: MainCommand?, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuCommandDispatcher.fire(_:)), keyEquivalent: "")
        item.target = MenuCommandDispatcher.shared
        if let command { item.representedObject = CommandBox(command) }
        item.isEnabled = enabled
        if let symbol { item.image = NSImage.symbol(symbol, size: 14, weight: .regular, color: .labelColor) }
        return item
    }

    private func submenuItem(title: String, symbol: String?, items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { parent.image = NSImage.symbol(symbol, size: 14, weight: .regular, color: .labelColor) }
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for item in items { menu.addItem(item) }
        parent.submenu = menu
        return parent
    }
}