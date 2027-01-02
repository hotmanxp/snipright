import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CuaNative

enum FinderExtHelper {
    static var extensionPath: String {
        Bundle.main.builtInPlugInsURL?.appendingPathComponent("SnipRightFinderExt.appex").path ?? ""
    }

    static func pluginOutput() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-m", "-i", SnipRightConstants.finderExtensionBundleID]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static var isRegistered: Bool {
        !pluginOutput().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static var isEnabled: Bool {
        pluginOutput().split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("+") }
    }

    @discardableResult
    static func enable() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-e", "use", "-i", SnipRightConstants.finderExtensionBundleID]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
            NSWorkspace.shared.open(url)
        }
    }

    static func restartFinder() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Finder"]
        try? process.run()
        process.waitUntilExit()
    }
}

struct GeneralSettingsView: View {
    @EnvironmentObject var model: ConfigModel
    @State private var extRegistered = FinderExtHelper.isRegistered
    @State private var extEnabled = FinderExtHelper.isEnabled
    @State private var unlockPassword = ""
    @State private var hasUnlockPassword = CuaUnlockStore.hasPassword

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "通用", subtitle: "应用行为、访达右键扩展与配置管理")

            SettingsSection(title: "基本") {
                Toggle("开机时自动启动", isOn: Binding(
                    get: { model.config.general.launchAtLogin },
                    set: { newValue in
                        if LaunchAtLogin.set(newValue) {
                            model.config.general.launchAtLogin = newValue
                        } else {
                            Toast.show("设置开机启动失败（请将应用放入「应用程序」文件夹后重试）")
                        }
                    }))
                Toggle("在菜单栏显示图标", isOn: $model.config.general.showMenuBarIcon)
                Toggle("在 Dock 中显示图标", isOn: $model.config.general.showDockIcon)
                Toggle("操作完成后显示顶部提示", isOn: $model.config.general.showToasts)
                Toggle("新建文件后自动打开", isOn: $model.config.general.openAfterCreate)
                Toggle("启用快速右键菜单快捷键", isOn: $model.config.general.enableQuickMenu)
            }

            SettingsSection(
                title: "Agent 电脑操控（Computer Use）",
                footer: "Agent 遇到锁屏时可通过 cua.unlockScreen() 调用 ZaiHelper 自动输入这里的 macOS 登录密码并解锁。密码仅保存在本机 ~/Library/Application Support/ZaiHelper/ComputerUse/unlock-password（权限 600），不会写入导出的配置、日志或工具上下文。留空 / 清除后 Agent 遇到锁屏只会提示你手动解锁。"
            ) {
                HStack(spacing: 8) {
                    SecureField("macOS 登录密码", text: $unlockPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    Button("保存") {
                        if unlockPassword.isEmpty {
                            CuaUnlockStore.clearPassword()
                            hasUnlockPassword = false
                            Toast.show("已清除 Agent 屏幕解锁密码")
                        } else {
                            CuaUnlockStore.savePassword(unlockPassword)
                            hasUnlockPassword = CuaUnlockStore.hasPassword
                            Toast.show(hasUnlockPassword ? "已保存 Agent 屏幕解锁密码" : "保存失败")
                        }
                    }
                    if hasUnlockPassword {
                        Button("清除", role: .destructive) {
                            CuaUnlockStore.clearPassword()
                            unlockPassword = ""
                            hasUnlockPassword = false
                            Toast.show("已清除 Agent 屏幕解锁密码")
                        }
                    }
                    Spacer()
                }
                HStack(spacing: 6) {
                    Image(systemName: hasUnlockPassword ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(hasUnlockPassword ? Color.green : Color.secondary)
                    Text(hasUnlockPassword ? "已设置屏幕解锁密码" : "未设置屏幕解锁密码")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }

            SettingsSection(title: "访达右键扩展", footer: """
                启用后，在访达任意文件、文件夹或空白处右键即可看到 SnipRight 菜单。
                如菜单未出现：点击「启用 Finder 扩展」→ 打开系统设置 → 通用 → 登录项与扩展 → 文件提供程序 / 访达扩展，勾选 SnipRight，然后重启访达。
                """) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(extEnabled ? Color.green : (extRegistered ? Color.orange : Color.red))
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(extEnabled ? "访达扩展已启用" : (extRegistered ? "访达扩展已注册但未启用" : "未检测到访达扩展"))
                            .font(.system(size: 13, weight: .medium))
                        Text(extEnabled ? "在访达中右键即可使用 SnipRight 菜单" : "点击右侧按钮启用，或到系统设置中手动开启")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("刷新状态") {
                        extRegistered = FinderExtHelper.isRegistered
                        extEnabled = FinderExtHelper.isEnabled
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        let ok = FinderExtHelper.enable()
                        extRegistered = FinderExtHelper.isRegistered
                        extEnabled = FinderExtHelper.isEnabled
                        Toast.show(ok && extEnabled ? "已启用访达扩展" : "请到系统设置中手动开启扩展")
                    } label: {
                        Label("启用 Finder 扩展", systemImage: "puzzlepiece.extension")
                    }
                    Button {
                        FinderExtHelper.openSystemSettings()
                    } label: {
                        Label("打开系统设置", systemImage: "gearshape")
                    }
                    Button {
                        FinderExtHelper.restartFinder()
                        Toast.show("已重启访达")
                    } label: {
                        Label("重启访达", systemImage: "arrow.clockwise")
                    }
                }
            }

            SettingsSection(title: "配置管理", footer: "配置文件位置：~/Library/Application Support/SnipRight/config.json") {
                HStack(spacing: 8) {
                    Button {
                        exportConfig()
                    } label: {
                        Label("导出配置…", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        importConfig()
                    } label: {
                        Label("导入配置…", systemImage: "square.and.arrow.down")
                    }
                    Button(role: .destructive) {
                        if Dialogs.confirm("恢复默认配置", "将重置所有右键菜单、模板、常用目录、脚本与截图设置，确定继续吗？",
                                           confirmTitle: "恢复默认", destructive: true) {
                            model.resetToDefaults()
                            Toast.show("已恢复默认配置")
                        }
                    } label: {
                        Label("恢复默认配置", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
        .onAppear {
            extRegistered = FinderExtHelper.isRegistered
            extEnabled = FinderExtHelper.isEnabled
            hasUnlockPassword = CuaUnlockStore.hasPassword
            if let saved = CuaUnlockStore.loadPassword() { unlockPassword = saved }
        }
    }

    private func exportConfig() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SnipRight-Config.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(model.config).write(to: url, options: .atomic)
            Toast.show("配置已导出到 \(url.path)")
        } catch {
            Dialogs.error("导出失败：\(error.localizedDescription)")
        }
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            var config = try JSONDecoder().decode(AppConfig.self, from: data)
            config.normalize()
            model.config = config
            Toast.show("配置已导入")
        } catch {
            Dialogs.error("导入失败：不是有效的 SnipRight 配置文件。\n\(error.localizedDescription)")
        }
    }
}

struct MenuItemsSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "右键菜单", subtitle: "控制访达右键菜单、菜单栏菜单与快速菜单中显示哪些项目，以及它们的顺序")

            SettingsSection(title: "菜单项目与顺序",
                            footer: "开关控制显示 / 隐藏，⌃⌄ 调整顺序。修改即时生效。编辑器与终端的具体应用在「编辑器与终端」页管理。") {
                let order = model.config.menu.order
                ForEach(Array(order.enumerated()), id: \.element) { index, key in
                    row(key: key, index: index, total: order.count)
                    if index < order.count - 1 { Divider() }
                }
            }

            SettingsSection(title: "预览说明") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前菜单顺序：").font(.system(size: 12.5, weight: .medium))
                    Text(orderPreview())
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func orderPreview() -> String {
        model.config.menu.order.compactMap { key -> String? in
            guard model.config.menu.isEnabled(key) else { return nil }
            if key.hasPrefix("editor:") {
                let id = String(key.dropFirst("editor:".count))
                guard let entry = model.config.editors.first(where: { $0.id == id }), entry.enabled else { return nil }
            }
            if key.hasPrefix("terminal:") {
                let id = String(key.dropFirst("terminal:".count))
                guard let entry = model.config.terminals.first(where: { $0.id == id }), entry.enabled else { return nil }
            }
            return MenuConfig.title(for: key, config: model.config)
        }.joined(separator: "  ›  ")
    }

    private func row(key: String, index: Int, total: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol(for: key))
                .font(.system(size: 13))
                .frame(width: 20)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(MenuConfig.title(for: key, config: model.config))
                    .font(.system(size: 13))
                Text(hint(for: key))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            IconButton(symbol: "chevron.up", help: "上移", disabled: index == 0) {
                model.moveMenuItem(key, offset: -1)
            }
            IconButton(symbol: "chevron.down", help: "下移", disabled: index >= total - 1) {
                model.moveMenuItem(key, offset: 1)
            }
            Toggle("", isOn: Binding(
                get: { model.config.menu.isEnabled(key) },
                set: { model.config.menu.enabled[key] = $0 }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func symbol(for key: String) -> String {
        switch key {
        case "newFile": return "doc.badge.plus"
        case "commonFolders": return "folder"
        case "commonApps": return "square.grid.2x2"
        case "commonScripts": return "chevron.left.forwardslash.chevron.right"
        case "iconTools": return "photo.on.rectangle.angled"
        case "colorPicker": return "eyedropper"
        case "lanShare": return "antenna.radiowaves.left.and.right"
        case "copyPath": return "doc.on.doc"
        case "copyName": return "textformat.abc"
        case "hideFiles": return "eye.slash"
        case "unhideFiles": return "eye"
        case "moreTools": return "wrench.and.screwdriver"
        default:
            if key.hasPrefix("editor:") {
                let id = String(key.dropFirst("editor:".count))
                return model.config.editors.first(where: { $0.id == id })?.appPath.contains("Zed") == true ? "z.square" : "chevron.left.forwardslash.chevron.right"
            }
            return "terminal"
        }
    }

    private func hint(for key: String) -> String {
        switch key {
        case "newFile": return "子菜单：按模板新建文件"
        case "commonFolders": return "子菜单：常用目录及其子文件夹"
        case "commonApps": return "子菜单：常用应用；选中文件时用该应用打开"
        case "commonScripts": return "子菜单：Shell / AppleScript 脚本"
        case "iconTools": return "子菜单：为文件或文件夹设置自定义图标"
        case "colorPicker": return "屏幕取色并复制颜色值"
        case "lanShare": return "子菜单：共享所选文件、发送到附近设备、打开局域网传输窗口"
        case "copyPath": return "复制选中项的 POSIX 路径"
        case "copyName": return "复制选中项的名称"
        case "hideFiles": return "用隐藏标记隐藏选中项（chflags hidden）"
        case "unhideFiles": return "取消选中项的隐藏标记"
        case "moreTools": return "子菜单：复制/移动、嵌入、压缩、哈希、转换图片等"
        default:
            if key.hasPrefix("editor:") {
                let id = String(key.dropFirst("editor:".count))
                if let entry = model.config.editors.first(where: { $0.id == id }) {
                    return entry.enabled ? "用 \(entry.name) 打开所在目录" : "已在「编辑器与终端」中停用"
                }
            }
            if key.hasPrefix("terminal:") {
                let id = String(key.dropFirst("terminal:".count))
                if let entry = model.config.terminals.first(where: { $0.id == id }) {
                    return entry.enabled ? "在 \(entry.name) 中打开当前目录" : "已在「编辑器与终端」中停用"
                }
            }
            return ""
        }
    }
}

struct TemplatesSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "新建文件", subtitle: "管理右键「新建文件」子菜单中的文件模板")

            SettingsSection(title: "文件模板",
                            footer: "开启的模板会出现在「新建文件」子菜单中。内置模板可修改名称与默认文件名；自定义模板会复制所选文件作为内容。目标位置已有同名文件时自动追加序号，不会覆盖。") {
                HStack(spacing: 8) {
                    Text("启用").frame(width: 38, alignment: .leading)
                    Text("名称").frame(width: 110, alignment: .leading)
                    Text("扩展名").frame(width: 62, alignment: .leading)
                    Text("默认文件名").frame(width: 88, alignment: .leading)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                ForEach($model.config.templates) { $template in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $template.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .frame(width: 38)
                        TextField("名称", text: $template.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                        TextField("扩展名", text: $template.ext)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 62)
                            .disabled(template.builtin)
                        TextField("文件名", text: $template.baseName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 88)
                            .disabled(template.fileName != nil)
                        if let fileName = template.fileName {
                            Text(fileName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !template.builtin {
                            Text(template.templatePath ?? "内联")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else if let resource = template.resource {
                            Text(resource)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                        if !template.builtin {
                            IconButton(symbol: "trash", help: "删除模板") {
                                model.removeTemplate(id: template.id)
                            }
                        } else {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .frame(width: 24)
                        }
                    }
                }
                Divider()
                HStack {
                    Button {
                        model.addTemplate()
                    } label: {
                        Label("添加自定义模板…", systemImage: "plus")
                    }
                    Spacer()
                    Text("共 \(model.config.templates.filter { $0.enabled }.count) 个已启用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}