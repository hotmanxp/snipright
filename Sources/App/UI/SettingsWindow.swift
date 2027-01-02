import SwiftUI
import AppKit

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, menuItems, templates, folders, apps, scripts, launchers, capture, lanShare, remoteHost, transcode, shortcuts, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .menuItems: return "右键菜单"
        case .templates: return "新建文件"
        case .folders: return "常用目录"
        case .apps: return "常用 APP"
        case .scripts: return "常用脚本"
        case .launchers: return "编辑器与终端"
        case .capture: return "截图与贴图"
        case .lanShare: return "局域网传输"
        case .remoteHost: return "远程控制"
        case .transcode: return "转码服务"
        case .shortcuts: return "快捷键"
        case .about: return "关于"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .menuItems: return "contextualmenu.and.cursorarrow"
        case .templates: return "doc.badge.plus"
        case .folders: return "folder"
        case .apps: return "square.grid.2x2"
        case .scripts: return "chevron.left.forwardslash.chevron.right"
        case .launchers: return "terminal"
        case .capture: return "camera.viewfinder"
        case .lanShare: return "antenna.radiowaves.left.and.right"
        case .remoteHost: return "computermouse"
        case .transcode: return "film"
        case .shortcuts: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    private override init() { super.init() }

    var isVisible: Bool { window?.isVisible ?? false }

    func show(tab: SettingsTab? = nil) {
        if let tab { SettingsNavigation.shared.tab = tab }
        if window == nil {
            let root = SettingsRootView().environmentObject(ConfigModel.shared)
            let controller = NSHostingController(rootView: root)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "ZaiHelper 偏好设置"
            w.contentViewController = controller
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 840, height: 560)
            w.delegate = self
            w.setFrameAutosaveName("SnipRightSettingsWindow")
            w.center()
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        Dialogs.activateApp()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        AppDelegate.shared?.applyActivationPolicy()
    }
}

final class SettingsNavigation: ObservableObject {
    static let shared = SettingsNavigation()
    @Published var tab: SettingsTab = .general
    private init() {}
}

struct SettingsRootView: View {
    @EnvironmentObject var model: ConfigModel
    @ObservedObject private var nav = SettingsNavigation.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                Group {
                    switch nav.tab {
                    case .general: GeneralSettingsView()
                    case .menuItems: MenuItemsSettingsView()
                    case .templates: TemplatesSettingsView()
                    case .folders: FoldersSettingsView()
                    case .apps: AppsSettingsView()
                    case .scripts: ScriptsSettingsView()
                    case .launchers: LaunchersSettingsView()
                    case .capture: CaptureSettingsView()
                    case .lanShare: LanShareSettingsView()
                    case .remoteHost: RemoteHostSettingsView()
                    case .transcode: TranscodeSettingsView()
                    case .shortcuts: ShortcutsSettingsView()
                    case .about: AboutSettingsView()
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 840, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: .configDidChange)) { _ in }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsTab.allCases) { item in
                Button {
                    nav.tab = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18)
                        Text(item.title)
                            .font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 9)
                    .background(RoundedRectangle(cornerRadius: 7)
                        .fill(nav.tab == item ? Color.accentColor.opacity(0.18) : Color.clear))
                    .foregroundStyle(nav.tab == item ? Color.accentColor : Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: "camera.viewfinder")
                    .foregroundStyle(Color.accentColor)
                Text("ZaiHelper 1.0.0")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .padding(.top, 14)
        .padding(.horizontal, 9)
        .frame(width: 188)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}