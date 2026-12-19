import SwiftUI
import AppKit
import ServiceManagement

final class ConfigModel: ObservableObject {
    static let shared = ConfigModel()

    @Published var config: AppConfig {
        didSet {
            guard !isLoading else { return }
            ConfigStore.save(config)
            onChange?()
        }
    }

    var onChange: (() -> Void)?
    private var isLoading = false

    private init() {
        config = ConfigStore.loadOrCreate()
    }

    func reload() {
        isLoading = true
        config = ConfigStore.load()
        isLoading = false
    }

    func mutate(_ body: (inout AppConfig) -> Void) {
        var copy = config
        body(&copy)
        copy.normalize()
        config = copy
    }

    // MARK: - 列表维护

    func addFolder(_ url: URL) {
        mutate { config in
            config.commonFolders.append(CommonFolder(name: url.lastPathComponent, path: url.path))
        }
    }

    func addApp(_ url: URL) {
        mutate { config in
            let name = url.deletingPathExtension().lastPathComponent
            config.commonApps.append(CommonApp(name: name, path: url.path))
        }
    }

    func addScript() {
        mutate { config in
            config.scripts.append(CommonScript(name: "新脚本", kind: .shell, content: ""))
        }
    }

    func addLauncher(kind: EditorTerminalKind) {
        guard let appURL = Dialogs.chooseApp(title: kind == .editor ? "选择编辑器应用" : "选择终端应用") else { return }
        let name = appURL.deletingPathExtension().lastPathComponent
        let entry = LauncherEntry(name: name, appPath: appURL.path,
                                  menuTitle: "进入 \(name)")
        mutate { config in
            if kind == .editor { config.editors.append(entry) } else { config.terminals.append(entry) }
        }
    }

    func removeLauncher(kind: EditorTerminalKind, id: String) {
        mutate { config in
            if kind == .editor { config.editors.removeAll { $0.id == id } }
            else { config.terminals.removeAll { $0.id == id } }
        }
    }

    func addTemplate() {
        guard let url = Dialogs.chooseFiles(title: "选择模板文件", allowsMultiple: false).first else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        mutate { config in
            config.templates.append(FileTemplate(name: name, ext: ext, baseName: "未命名",
                                                 templatePath: url.path, builtin: false))
            if config.menu.enabled["newFile"] == nil { config.menu.enabled["newFile"] = true }
        }
    }

    func removeTemplate(id: String) {
        mutate { config in
            config.templates.removeAll { $0.id == id && !$0.builtin }
        }
    }

    func moveMenuItem(_ key: String, offset: Int) {
        guard let index = config.menu.order.firstIndex(of: key) else { return }
        let target = index + offset
        guard target >= 0, target < config.menu.order.count else { return }
        var copy = config
        copy.menu.order.swapAt(index, target)
        config = copy
    }

    func resetToDefaults() {
        config = AppConfig.makeDefault()
    }
}

enum EditorTerminalKind { case editor, terminal }

enum LaunchAtLogin {
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("SnipRight: 设置开机启动失败：\(error)")
            return false
        }
    }
}

// MARK: - 快捷键录制控件

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var hotkey: Hotkey

    func makeNSView(context: Context) -> RecorderNSView {
        let view = RecorderNSView()
        view.hotkey = hotkey
        view.onChange = { newValue in hotkey = newValue }
        return view
    }

    func updateNSView(_ nsView: RecorderNSView, context: Context) {
        nsView.onChange = { newValue in hotkey = newValue }
        if !nsView.isRecording { nsView.hotkey = hotkey }
        nsView.needsDisplay = true
    }
}

final class RecorderNSView: NSView {
    var hotkey = Hotkey(keyCode: UInt32.max)
    var onChange: ((Hotkey) -> Void)?
    var isRecording = false

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 130, height: 26) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.14) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = 1
        path.stroke()

        let text: String
        if isRecording {
            text = "请按下快捷键…"
        } else if hotkey.keyCode == UInt32.max {
            text = "未设置"
        } else {
            text = HotkeyFormatter.string(for: hotkey)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: isRecording ? NSColor.controlAccentColor : NSColor.labelColor,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                                withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording = true
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Esc 取消录制
            isRecording = false
            needsDisplay = true
            return
        }
        var modifiers: UInt32 = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers |= CarbonModifiers.command }
        if flags.contains(.shift) { modifiers |= CarbonModifiers.shift }
        if flags.contains(.option) { modifiers |= CarbonModifiers.option }
        if flags.contains(.control) { modifiers |= CarbonModifiers.control }
        let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113]
        if modifiers == 0 && !functionKeys.contains(UInt32(event.keyCode)) {
            NSSound.beep()
            return
        }
        let value = Hotkey(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        hotkey = value
        isRecording = false
        onChange?(value)
        needsDisplay = true
    }
}

// MARK: - 通用界面组件

struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07)))
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 2)
            }
        }
    }
}

struct SettingsPageTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .bold))
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}

struct IconButton: View {
    let symbol: String
    var help: String = ""
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(help)
    }
}