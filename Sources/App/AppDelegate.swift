import AppKit
import SwiftUI

enum FinderSelection {
    private static let script = """
    tell application "Finder"
        set out to ""
        repeat with a in (selection as alias list)
            set out to out & (POSIX path of a) & linefeed
        end repeat
        return out
    end tell
    """

    static func current() -> [URL] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return []
        }
        let deadline = Date().addingTimeInterval(0.9)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning {
            process.terminate()
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

extension URL {
    func queryValue(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == name })?.value
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var distributedObserver: NSObjectProtocol?
    private var remoteControlObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self

        let model = ConfigModel.shared
        model.reload()
        model.onChange = { [weak self] in self?.applyConfig() }

        NSApp.setActivationPolicy(model.config.general.showDockIcon ? .regular : .accessory)

        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: .snipRightCommand, object: nil, queue: .main) { [weak self] _ in
                self?.drainCommands()
            }

        remoteControlObserver = DistributedNotificationCenter.default().addObserver(
            forName: .remoteHostControlRequest, object: nil, queue: .main) { note in
                if let action = note.userInfo?["action"] as? String {
                    DispatchQueue.main.async { RemoteHostController.shared.handleControlAction(action) }
                }
            }

        applyConfig()
        if CommandLine.arguments.contains("--remote-start") {
            ConfigModel.shared.mutate { $0.remote.enabled = true }
        }
        drainCommands()
    }

    func applicationWillTerminate(_ notification: Notification) {
        RemoteHostController.shared.shutdown()
        TranscodeServiceManager.shared.shutdown()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
        if let remoteControlObserver {
            DistributedNotificationCenter.default().removeObserver(remoteControlObserver)
        }
        LanShareManager.shared.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handleURL(url) }
        drainCommands()
    }

    // MARK: - 配置应用

    func applyConfig() {
        let config = ConfigModel.shared.config
        updateStatusItem(show: config.general.showMenuBarIcon)
        applyActivationPolicy()
        LanShareManager.shared.applyConfig(config.lanShare)
        RemoteHostController.shared.applyConfig(config.remote)
        TranscodeServiceManager.shared.applyConfig(config.transcode)
        HotKeyManager.shared.updateHotkeys(config.hotkeys, handlers: [
            .snip: { CaptureSession.shared.start() },
            .pin: { PinManager.shared.pinFromClipboard() },
            .colorPicker: { ColorPickerSession.shared.start() },
            .quickMenu: { [weak self] in
                if ConfigModel.shared.config.general.enableQuickMenu { self?.showQuickMenu() }
            },
        ])
    }

    func applyActivationPolicy() {
        let config = ConfigModel.shared.config
        let showRegular = config.general.showDockIcon || SettingsWindowController.shared.isVisible
        let policy: NSApplication.ActivationPolicy = showRegular ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    private func updateStatusItem(show: Bool) {
        if !show {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            statusMenu = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnipRight")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "ZaiHelper 电脑端服务（截图 / 右键助手 / 远程控制 / 远程终端 / 应用更新）"
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        statusMenu = menu
    }

    // MARK: - 状态栏菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildStatusMenu(menu)
    }

    private func rebuildStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let config = ConfigStore.load()
        let selection = FinderSelection.current()

        addCommandItem(menu, title: "截图", symbol: "camera.viewfinder",
                       shortcut: HotkeyFormatter.string(for: config.hotkeys.snip), command: .snip)
        addCommandItem(menu, title: "贴图剪贴板图片", symbol: "pin",
                       shortcut: HotkeyFormatter.string(for: config.hotkeys.pin), command: .pinClipboard)
        addCommandItem(menu, title: "截图历史…", symbol: "photo.on.rectangle.angled", command: .showHistory)
        addCommandItem(menu, title: "颜色拾取", symbol: "eyedropper",
                       shortcut: HotkeyFormatter.string(for: config.hotkeys.colorPicker), command: .pickColor)
        addCommandItem(menu, title: "局域网传输…", symbol: "antenna.radiowaves.left.and.right", command: .showLanShare)

        let pins = PinManager.shared.pins
        if !pins.isEmpty {
            let pinItem = NSMenuItem(title: "全部贴图（\(pins.count)）", action: nil, keyEquivalent: "")
            pinItem.image = NSImage.symbol("square.on.square", size: 14, color: .labelColor)
            let submenu = NSMenu(title: "全部贴图")
            submenu.autoenablesItems = false
            submenu.addItem(commandMenuItem("恢复鼠标穿透", symbol: "cursorarrow", command: .resetPinClickThrough))
            submenu.addItem(commandMenuItem("关闭全部贴图", symbol: "xmark.circle", command: .closeAllPins))
            pinItem.submenu = submenu
            menu.addItem(pinItem)
        }
        menu.addItem(.separator())
        let remoteSnapshot = RemoteHostController.shared.snapshot()
        let remoteItem = NSMenuItem(title: remoteSnapshot.running ? "远程控制：已开启（\(remoteSnapshot.clientCount) 台连接）" : "远程控制：已关闭",
                                    action: #selector(toggleRemoteHost), keyEquivalent: "")
        remoteItem.target = self
        remoteItem.image = NSImage.symbol("antenna.radiowaves.left.and.right", size: 14, color: .labelColor)
        menu.addItem(remoteItem)
        let remoteQR = NSMenuItem(title: "远程控制二维码与地址…", action: #selector(showRemoteHostSettings), keyEquivalent: "")
        remoteQR.target = self
        remoteQR.image = NSImage.symbol("qrcode", size: 14, color: .labelColor)
        menu.addItem(remoteQR)
        menu.addItem(.separator())
        let transcode = TranscodeServiceManager.shared
        let transcodeTitle: String
        switch transcode.state {
        case .running(let port, _, let external):
            transcodeTitle = external ? "转码服务：运行中（端口 \(port)，外部启动）" : "转码服务：运行中（端口 \(port)）"
        case .starting:
            transcodeTitle = "转码服务：启动中…"
        case .failed:
            transcodeTitle = config.transcode.enabled ? "转码服务：启动异常（点按重试）" : "转码服务：已关闭"
        case .stopped:
            transcodeTitle = "转码服务：已关闭"
        }
        let transcodeItem = NSMenuItem(title: transcodeTitle, action: #selector(toggleTranscodeService), keyEquivalent: "")
        transcodeItem.target = self
        transcodeItem.image = NSImage.symbol("film", size: 14, color: .labelColor)
        menu.addItem(transcodeItem)
        if transcode.isRunning {
            let openTranscode = NSMenuItem(title: "打开视频插帧控制台…", action: #selector(openTranscodeConsole), keyEquivalent: "")
            openTranscode.target = self
            openTranscode.image = NSImage.symbol("play.rectangle", size: 14, color: .labelColor)
            menu.addItem(openTranscode)
        }
        menu.addItem(.separator())
        addCommandItem(menu, title: "偏好设置…", symbol: "gearshape", shortcut: "⌘,", command: .showSettings)
        menu.addItem(.separator())

        let context = makeMenuContext(config: config, selection: selection)
        let headerTitle: String
        if selection.isEmpty {
            headerTitle = "桌面 右键菜单"
        } else if selection.count == 1 && SharedUtils.isDirectory(selection[0]) {
            headerTitle = "文件夹 右键菜单"
        } else {
            headerTitle = "文件 右键菜单"
        }
        let header = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.attributedTitle = NSAttributedString(string: headerTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        menu.addItem(header)

        MenuCommandDispatcher.shared.handler = { command in AppDelegate.shared?.run(command) }
        let builder = MenuBuilder(context: context)
        for item in builder.buildItems() { menu.addItem(item) }

        menu.addItem(.separator())
        addCommandItem(menu, title: "选择文件(夹)…", symbol: "cursorarrow.click.2", command: .chooseFiles)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 ZaiHelper", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func makeMenuContext(config: AppConfig, selection: [URL]) -> MenuContext {
        if selection.isEmpty {
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
            return MenuContext(config: config, targets: [desktop], isSelection: false, baseDirectory: desktop)
        }
        let first = selection[0]
        let base = SharedUtils.isDirectory(first) ? first : first.deletingLastPathComponent()
        return MenuContext(config: config, targets: selection, isSelection: true, baseDirectory: base)
    }

    private func commandMenuItem(_ title: String, symbol: String?, shortcut: String = "", command: MainCommand) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuCommandDispatcher.fire(_:)), keyEquivalent: "")
        item.target = MenuCommandDispatcher.shared
        item.representedObject = CommandBox(command)
        if let symbol {
            item.image = NSImage.symbol(symbol, size: 14, weight: .regular, color: .labelColor)
        }
        if !shortcut.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 240)]
            let attributed = NSMutableAttributedString(string: "\(title)\t\(shortcut)", attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .paragraphStyle: paragraph,
            ])
            let range = (attributed.string as NSString).range(of: "\t\(shortcut)")
            attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
            item.attributedTitle = attributed
        }
        return item
    }

    private func addCommandItem(_ menu: NSMenu, title: String, symbol: String?, shortcut: String = "", command: MainCommand) {
        menu.addItem(commandMenuItem(title, symbol: symbol, shortcut: shortcut, command: command))
    }

    // MARK: - 快速右键菜单

    func showQuickMenu() {
        let config = ConfigStore.load()
        let selection = FinderSelection.current()
        let context = makeMenuContext(config: config, selection: selection)
        MenuCommandDispatcher.shared.handler = { command in AppDelegate.shared?.run(command) }
        let builder = MenuBuilder(context: context)
        let menu = NSMenu(title: "ZaiHelper")
        menu.autoenablesItems = false
        for item in builder.buildItems() { menu.addItem(item) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func run(_ command: MainCommand) {
        if command == .showSettings {
            SettingsWindowController.shared.show()
        } else {
            CommandExecutor.shared.execute(command)
        }
    }

    private func drainCommands() {
        for command in CommandTransport.drain() {
            run(command)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func toggleRemoteHost() {
        RemoteHostController.shared.handleControlAction("toggle")
    }

    @objc private func showRemoteHostSettings() {
        SettingsWindowController.shared.show(tab: .remoteHost)
    }

    @objc private func toggleTranscodeService() {
        let model = ConfigModel.shared
        if model.config.transcode.enabled, case .failed = TranscodeServiceManager.shared.state {
            TranscodeServiceManager.shared.retry()
            return
        }
        model.mutate { $0.transcode.enabled.toggle() }
    }

    @objc private func openTranscodeConsole() {
        if let url = TranscodeServiceManager.shared.localConsoleURL {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - URL Scheme

    private func handleURL(_ url: URL) {
        guard url.scheme == "zaihelper" || url.scheme == SnipRightConstants.urlScheme else { return }
        switch (url.host ?? "").lowercased() {
        case "snip": CaptureSession.shared.start()
        case "pin": PinManager.shared.pinFromClipboard()
        case "color": ColorPickerSession.shared.start()
        case "history": HistoryWindowController.shared.show()
        case "lanshare": LanShareWindowController.shared.show()
        case "settings":
            let tab = url.queryValue("tab").flatMap { SettingsTab(rawValue: $0) }
            SettingsWindowController.shared.show(tab: tab)
        case "menu": showQuickMenu()
        case "cancel":
            CaptureSession.shared.cancel()
            ColorPickerSession.shared.finish()
        case "remote":
            let action = (url.queryValue("action") ?? "").lowercased()
            if ["start", "stop", "toggle", "refresh-token", "refresh-urls", "authorize", "authorize-screen"].contains(action) {
                RemoteHostController.shared.handleControlAction(action)
            }
            SettingsWindowController.shared.show(tab: .remoteHost)
        case "close-pins": PinManager.shared.closeAll()
        case "selftest":
            let ok = CaptureSelfTest.run(outputPath: url.queryValue("path") ?? "/tmp/snipright_selftest.png")
            Toast.show(ok ? "渲染自检完成，已输出到 /tmp/snipright_selftest.png" : "渲染自检失败")
        case "fullscreen": performFullScreenCapture(action: url.queryValue("action") ?? "save")
        default: break
        }
    }

    private func performFullScreenCapture(action: String) {
        guard ScreenCapturer.hasPermission() else {
            _ = ScreenCapturer.requestPermission()
            Dialogs.alert("需要屏幕录制权限", "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中打开 SnipRight 的开关（如已打开请先关闭再重新打开），然后重新启动 SnipRight。")
            return
        }
        Task { [weak self] in
            let snapshots = await ScreenCapturer.captureAllScreens()
            await MainActor.run {
                _ = self
                guard let first = snapshots.first else {
                    Dialogs.error("无法获取屏幕画面，请检查屏幕录制权限。")
                    return
                }
                let cg = first.image
                switch action {
                case "copy":
                    ImageClipboard.copy(cg)
                    HistoryStore.shared.add(cg)
                    Toast.show("已复制全屏截图  \(cg.width) × \(cg.height)")
                case "pin":
                    PinManager.shared.pin(cgImage: cg, screenRect: nil)
                default:
                    if let url = ImageClipboard.save(cg, config: ConfigStore.load().capture) {
                        HistoryStore.shared.add(cg)
                        Toast.show("已保存到 \(url.path)")
                    }
                }
            }
        }
    }
}