import SwiftUI
import AppKit

struct FoldersSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "常用目录", subtitle: "把常用文件夹放进右键菜单，一键打开、在终端 / 编辑器中打开，或把文件复制 / 移动到该目录")

            SettingsSection(title: "目录列表", footer: "开启「子菜单」后，右键菜单中会展开该目录下最多 20 个子文件夹。常用目录也会出现在「更多工具 → 复制到 / 移动到」中。") {
                if model.config.commonFolders.isEmpty {
                    Text("暂无常用目录").foregroundStyle(.secondary)
                }
                ForEach($model.config.commonFolders) { $folder in
                    HStack(spacing: 8) {
                        Image(nsImage: NSImage.appIcon(at: SharedUtils.expandPath(folder.path), size: 18))
                            .frame(width: 22)
                        TextField("名称", text: $folder.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                        TextField("路径", text: $folder.path)
                            .textFieldStyle(.roundedBorder)
                        Toggle("子菜单", isOn: $folder.showSubfolders)
                            .controlSize(.small)
                        IconButton(symbol: "folder", help: "在访达中打开") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: SharedUtils.expandPath(folder.path)))
                        }
                        IconButton(symbol: "trash", help: "删除") {
                            model.config.commonFolders.removeAll { $0.id == folder.id }
                        }
                    }
                }
                Divider()
                Button {
                    if let url = Dialogs.chooseDirectory(title: "添加常用目录") { model.addFolder(url) }
                } label: {
                    Label("添加目录…", systemImage: "plus")
                }
            }
        }
    }
}

struct AppsSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "常用 APP", subtitle: "把常用应用放进右键菜单，像程序坞一样随手可用")

            SettingsSection(title: "应用列表",
                            footer: "右键选中文件 / 文件夹后点击常用 APP，会用该应用打开选中项；在空白处点击则直接启动应用。") {
                if model.config.commonApps.isEmpty {
                    Text("暂无常用 APP").foregroundStyle(.secondary)
                }
                ForEach($model.config.commonApps) { $app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSImage.appIcon(at: app.path, size: 18))
                            .frame(width: 22)
                        TextField("名称", text: $app.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                        TextField("应用路径", text: $app.path)
                            .textFieldStyle(.roundedBorder)
                        IconButton(symbol: "folder", help: "重新选择应用") {
                            if let url = Dialogs.chooseApp() {
                                app.path = url.path
                                app.name = url.deletingPathExtension().lastPathComponent
                            }
                        }
                        IconButton(symbol: "trash", help: "删除") {
                            model.config.commonApps.removeAll { $0.id == app.id }
                        }
                    }
                }
                Divider()
                Button {
                    if let url = Dialogs.chooseApp(title: "添加常用应用") { model.addApp(url) }
                } label: {
                    Label("添加应用…", systemImage: "plus")
                }
            }
        }
    }
}

struct ScriptsSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "常用脚本", subtitle: "把 Shell 或 AppleScript 脚本放进右键菜单，支持选中文件路径占位符")

            SettingsSection(title: "脚本列表",
                            footer: """
                            占位符：@rfpath 选中项完整路径（Shell 自动加引号）· @rfpos 选中项所在目录 · @rfname 名称（含扩展名）· @rfnam 名称（不含扩展名）· @rfext 扩展名 · @rftocommonpath 第一个常用目录。
                            还可以读取环境变量 SNIPRIGHT_PATHS 与 SNIPRIGHT_NAMES（换行分隔）。
                            """) {
                ForEach($model.config.scripts) { $script in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $script.enabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .frame(width: 34)
                            TextField("脚本名称", text: $script.name)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 190)
                            Picker("", selection: $script.kind) {
                                ForEach(ScriptKind.allCases, id: \.self) { kind in
                                    Text(kind.title).tag(kind)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                            Spacer()
                            if script.builtin {
                                Text("内置")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            } else {
                                IconButton(symbol: "trash", help: "删除脚本") {
                                    model.config.scripts.removeAll { $0.id == script.id }
                                }
                            }
                        }
                        TextEditor(text: $script.content)
                            .font(.system(size: 12, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(height: 82)
                            .padding(5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1)))
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
                }
                Divider()
                Button {
                    model.addScript()
                } label: {
                    Label("添加脚本", systemImage: "plus")
                }
            }
        }
    }
}

struct LaunchersSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "编辑器与终端", subtitle: "配置「进入 Visual Studio Code」「进入终端」这类菜单项")

            launcherSection(title: "编辑器", entries: $model.config.editors, kind: .editor,
                            footer: "点击菜单项会用对应编辑器打开选中的文件夹；选中文件时打开其所在目录。")
            launcherSection(title: "终端", entries: $model.config.terminals, kind: .terminal,
                            footer: "点击菜单项会在对应终端中打开当前目录。若应用未安装，点击时会给出提示。")
        }
    }

    private func launcherSection(title: String, entries: Binding<[LauncherEntry]>, kind: EditorTerminalKind, footer: String) -> some View {
        SettingsSection(title: title, footer: footer) {
            if entries.wrappedValue.isEmpty {
                Text("暂未配置").foregroundStyle(.secondary)
            }
            ForEach(entries) { $entry in
                HStack(spacing: 8) {
                    Image(nsImage: NSImage.appIcon(at: entry.appPath, size: 18))
                        .frame(width: 22)
                    TextField("菜单标题", text: $entry.menuTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    TextField("应用名称", text: $entry.name)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                    TextField("应用路径", text: $entry.appPath)
                        .textFieldStyle(.roundedBorder)
                    IconButton(symbol: "folder", help: "重新选择应用") {
                        if let url = Dialogs.chooseApp() {
                            entry.appPath = url.path
                            entry.name = url.deletingPathExtension().lastPathComponent
                        }
                    }
                    Toggle("", isOn: $entry.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    IconButton(symbol: "trash", help: "删除") {
                        model.removeLauncher(kind: kind, id: entry.id)
                    }
                }
            }
            Divider()
            Button {
                model.addLauncher(kind: kind)
            } label: {
                Label(kind == .editor ? "添加编辑器…" : "添加终端…", systemImage: "plus")
            }
        }
    }
}