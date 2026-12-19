import AppKit
import UniformTypeIdentifiers

enum Dialogs {
    static func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    static func alert(_ title: String, _ message: String, style: NSAlert.Style = .informational) {
        activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    static func error(_ message: String, title: String = "操作失败") {
        alert(title, message, style: .warning)
    }

    static func confirm(_ title: String, _ message: String, confirmTitle: String = "确定", destructive: Bool = false) -> Bool {
        activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .critical : .warning
        let ok = alert.addButton(withTitle: confirmTitle)
        if destructive { ok.hasDestructiveAction = true }
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func prompt(title: String, message: String, defaultValue: String = "", placeholder: String = "") -> String? {
        activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let result = alert.runModal()
        guard result == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    static func chooseDirectory(title: String = "选择文件夹", startingAt path: String? = nil) -> URL? {
        activateApp()
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let path { panel.directoryURL = URL(fileURLWithPath: SharedUtils.expandPath(path)) }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFiles(title: String = "选择文件", allowsMultiple: Bool = true, directories: Bool = false, allowedTypes: [String]? = nil) -> [URL] {
        activateApp()
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = directories
        panel.allowsMultipleSelection = allowsMultiple
        if let allowedTypes {
            panel.allowedContentTypes = allowedTypes.compactMap { UTType(filenameExtension: $0) }
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseApp(title: String = "选择应用程序") -> URL? {
        activateApp()
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseImage() -> URL? {
        activateApp()
        let panel = NSOpenPanel()
        panel.title = "选择图标图片"
        panel.allowedContentTypes = [.png, .jpeg, .icns, .tiff, .image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// 通用文本结果窗口（哈希 / 简介等）
final class TextPanelController: NSObject, NSWindowDelegate {
    private static var openPanels: [TextPanelController] = []
    private var window: NSWindow?
    private let text: String
    private let titleText: String

    private init(title: String, text: String) {
        self.titleText = title
        self.text = text
        super.init()
    }

    static func show(title: String, text: String) {
        let controller = TextPanelController(title: title, text: text)
        openPanels.append(controller)
        controller.present()
    }

    private func present() {
        Dialogs.activateApp()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 460),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = titleText
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        let textView = NSTextView(frame: scroll.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.string = text
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        TextPanelController.openPanels.removeAll { $0 === self }
    }
}