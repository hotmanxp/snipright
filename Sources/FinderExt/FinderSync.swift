import Cocoa
import FinderSync

/// Finder 右键菜单扩展：根据配置构建菜单，点击后把指令交给主 App 执行。
@objc(FinderSync)
final class FinderSync: FIFinderSync {
    /// Finder 跨进程展示扩展提供的菜单时，只会把点击回调给 FIFinderSync 子类自身声明的 selector，
    /// NSMenuItem 的 target / representedObject 不会原样保留。因此这里用 tag 把菜单项关联回指令。
    private var commandsByTag: [Int: MainCommand] = [:]
    private var nextTag = 1
    private let tagLock = NSLock()

    override init() {
        super.init()
        // 监控根目录，使任意路径下都能显示右键菜单
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let config = ConfigStore.load()
        let controller = FIFinderSyncController.default()
        var targets: [URL] = []
        var isSelection = false

        switch menuKind {
        case .contextualMenuForItems:
            targets = controller.selectedItemURLs() ?? []
            isSelection = !targets.isEmpty
        case .contextualMenuForContainer:
            if let url = controller.targetedURL() { targets = [url] }
            isSelection = false
        case .contextualMenuForSidebar:
            if let url = controller.targetedURL() { targets = [url] }
            isSelection = true
        case .toolbarItemMenu:
            break
        @unknown default:
            break
        }

        if targets.isEmpty, let home = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
            targets = [home]
        }
        guard let first = targets.first else { return nil }

        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: first.path, isDirectory: &isDirectory)
        let baseDirectory = isDirectory.boolValue ? first : first.deletingLastPathComponent()

        let context = MenuContext(config: config, targets: targets, isSelection: isSelection,
                                  baseDirectory: baseDirectory)
        let builder = MenuBuilder(context: context)
        let items = builder.buildItems()
        guard !items.isEmpty else { return nil }

        resetTags()
        wireActions(in: items)

        let menu = NSMenu(title: "SnipRight")
        menu.autoenablesItems = false
        for item in items { menu.addItem(item) }
        return menu
    }

    // MARK: - 菜单动作派发

    /// 把所有带 CommandBox 的菜单项接到 FinderSync 自身声明的 selector 上，并登记 tag。
    private func wireActions(in items: [NSMenuItem]) {
        for item in items {
            if let box = item.representedObject as? CommandBox {
                item.tag = register(box.command)
                // target 设为 FinderSync 自身：Finder 会把 action 发回扩展的主类实例。
                item.target = self
                item.action = #selector(FinderSync.handleMenuAction(_:))
            }
            if let submenu = item.submenu {
                wireActions(in: submenu.items)
            }
        }
    }

    private func resetTags() {
        tagLock.lock()
        commandsByTag.removeAll()
        nextTag = 1
        tagLock.unlock()
    }

    private func register(_ command: MainCommand) -> Int {
        tagLock.lock()
        defer { tagLock.unlock() }
        let tag = nextTag
        nextTag += 1
        if nextTag == Int.max { nextTag = 1 }
        commandsByTag[tag] = command
        return tag
    }

    private func command(for tag: Int) -> MainCommand? {
        tagLock.lock()
        defer { tagLock.unlock() }
        return commandsByTag[tag]
    }

    @objc func handleMenuAction(_ sender: NSMenuItem) {
        let resolved = command(for: sender.tag) ?? (sender.representedObject as? CommandBox)?.command
        guard let command = resolved else { return }
        dispatch(command)
    }

    private func dispatch(_ command: MainCommand) {
        CommandTransport.send(command)
        // 如果主 App 未运行，后台启动它（主 App 启动后会排空指令队列）
        if NSRunningApplication.runningApplications(withBundleIdentifier: SnipRightConstants.appBundleID).isEmpty {
            let appURL = Bundle.main.bundleURL
                .deletingLastPathComponent()   // PlugIns
                .deletingLastPathComponent()   // Contents
                .deletingLastPathComponent()   // SnipRight.app
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
        }
    }
}