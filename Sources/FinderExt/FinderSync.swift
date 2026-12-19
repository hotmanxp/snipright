import Cocoa
import FinderSync

/// Finder 右键菜单扩展：根据配置构建菜单，点击后把指令交给主 App 执行。
@objc(FinderSync)
final class FinderSync: FIFinderSync {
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

        MenuCommandDispatcher.shared.handler = { command in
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

        let menu = NSMenu(title: "SnipRight")
        menu.autoenablesItems = false
        for item in items { menu.addItem(item) }
        return menu
    }
}