import SwiftUI
import AppKit

struct CaptureSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "截图与贴图", subtitle: "Snipaste 风格的截图、标注、贴图、历史与取色设置")

            SettingsSection(title: "保存") {
                HStack(spacing: 8) {
                    Text("保存目录")
                        .frame(width: 92, alignment: .leading)
                    TextField("保存目录", text: $model.config.capture.saveFolder)
                        .textFieldStyle(.roundedBorder)
                    Button("选择…") {
                        if let url = Dialogs.chooseDirectory(title: "选择截图保存目录") {
                            model.config.capture.saveFolder = url.path
                        }
                    }
                    Button("打开") {
                        let url = URL(fileURLWithPath: SharedUtils.expandPath(model.config.capture.saveFolder), isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                }
                HStack(spacing: 8) {
                    Text("文件名前缀")
                        .frame(width: 92, alignment: .leading)
                    TextField("前缀", text: $model.config.capture.filePrefix)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    Spacer()
                    Text("图片格式")
                        .foregroundStyle(.secondary)
                    Picker("", selection: $model.config.capture.format) {
                        ForEach(ImageFormat.allCases, id: \.self) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                Toggle("按 Enter / 双击确认时复制到剪贴板（关闭则保存到文件）", isOn: $model.config.capture.autoCopyOnConfirm)
                Stepper(value: $model.config.capture.maxHistory, in: 5...500, step: 5) {
                    Text("最多保留 \(model.config.capture.maxHistory) 条截图历史")
                }
            }

            SettingsSection(title: "截图辅助") {
                Toggle("框选时显示放大镜与像素颜色", isOn: $model.config.capture.showMagnifier)
                HStack(spacing: 10) {
                    Text("放大镜倍数")
                        .frame(width: 150, alignment: .leading)
                    Slider(value: $model.config.capture.magnifierZoom, in: 2...16, step: 1)
                        .frame(width: 190)
                    Text("\(Int(model.config.capture.magnifierZoom))x")
                        .frame(width: 36, alignment: .leading)
                }
                Toggle("鼠标悬停时高亮窗口边界（单击选择窗口）", isOn: $model.config.capture.showHoverWindow)
                HStack(spacing: 10) {
                    Text("马赛克块大小")
                        .frame(width: 150, alignment: .leading)
                    Stepper(value: $model.config.capture.mosaicBlock, in: 4...40, step: 2) {
                        Text("\(Int(model.config.capture.mosaicBlock)) pt")
                    }
                }
                HStack(spacing: 10) {
                    Text("模糊半径")
                        .frame(width: 150, alignment: .leading)
                    Stepper(value: $model.config.capture.blurRadius, in: 4...40, step: 2) {
                        Text("\(Int(model.config.capture.blurRadius)) pt")
                    }
                }
            }

            SettingsSection(title: "贴图") {
                Toggle("贴图默认置顶", isOn: $model.config.capture.pinAlwaysOnTop)
                Toggle("双击贴图关闭", isOn: $model.config.capture.closePinOnDoubleClick)
                Text("贴图操作：拖动移动 · 滚轮 / 触控板捏合缩放 · ⌥ + 滚轮调整透明度 · 右键菜单（旋转、翻转、穿透、关闭）· Esc 关闭 · 方向键微调位置")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SettingsSection(title: "颜色拾取") {
                HStack {
                    Text("单击复制格式")
                        .frame(width: 110, alignment: .leading)
                    Picker("", selection: $model.config.capture.colorFormat) {
                        ForEach(ColorFormat.allCases, id: \.self) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            }

            SettingsSection(title: "历史记录") {
                HStack(spacing: 8) {
                    Button {
                        HistoryWindowController.shared.show()
                    } label: {
                        Label("打开截图历史", systemImage: "photo.on.rectangle.angled")
                    }
                    Button(role: .destructive) {
                        if Dialogs.confirm("清空历史记录", "将删除全部历史截图，此操作不可恢复。", confirmTitle: "清空", destructive: true) {
                            HistoryStore.shared.clear()
                            Toast.show("已清空截图历史")
                        }
                    } label: {
                        Label("清空历史", systemImage: "trash")
                    }
                }
            }
        }
    }
}

struct ShortcutsSettingsView: View {
    @EnvironmentObject var model: ConfigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "快捷键", subtitle: "全局快捷键在任意应用中生效（点击录制框后按下新的快捷键，Esc 取消）")

            SettingsSection(title: "全局快捷键",
                            footer: "默认：F1 截图（与 Snipaste 一致）、F3 贴图剪贴板图片。部分 Mac 键盘的 F1 / F3 需要配合 fn 键使用。") {
                hotkeyRow("截图", "开始框选截图（F1）", hotkey: $model.config.hotkeys.snip)
                Divider()
                hotkeyRow("贴图", "把剪贴板里的图片贴到屏幕上（F3）", hotkey: $model.config.hotkeys.pin)
                Divider()
                hotkeyRow("颜色拾取", "全屏取色并复制颜色值", hotkey: $model.config.hotkeys.colorPicker)
                Divider()
                hotkeyRow("快速右键菜单", "在鼠标位置弹出当前选中项（或桌面）的右键菜单", hotkey: $model.config.hotkeys.quickMenu)
            }

            Button {
                var defaults = HotkeyConfig()
                defaults.snip = Hotkey(keyCode: 122)
                defaults.pin = Hotkey(keyCode: 99)
                defaults.colorPicker = Hotkey(keyCode: 8, modifiers: CarbonModifiers.command | CarbonModifiers.option)
                defaults.quickMenu = Hotkey(keyCode: 46, modifiers: CarbonModifiers.command | CarbonModifiers.option)
                model.config.hotkeys = defaults
                Toast.show("已恢复默认快捷键")
            } label: {
                Label("恢复默认快捷键", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private func hotkeyRow(_ title: String, _ subtitle: String, hotkey: Binding<Hotkey>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ShortcutRecorder(hotkey: hotkey)
                .frame(width: 130, height: 26)
        }
    }
}

struct AboutSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "关于 SnipRight", subtitle: "一款融合 Snipaste 截图贴图与右键助手（MouseBoost Pro）的 macOS 效率应用")

            HStack(alignment: .center, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 5) {
                    Text("SnipRight").font(.system(size: 22, weight: .bold))
                    Text("版本 1.0.0 · macOS 14.0+ · 原生 Swift / AppKit / SwiftUI")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Text("截图 · 标注 · 贴图 · 取色 · 右键新建文件 / 常用目录 / 常用APP / 脚本 / 终端 / 编辑器")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.07)))

            HStack(alignment: .top, spacing: 14) {
                featureCard(title: "Snipaste 能力", icon: "camera.viewfinder", items: [
                    "F1 区域截图 / 单击窗口截图，多屏支持",
                    "放大镜 + 像素颜色 + 尺寸实时提示",
                    "矩形 / 椭圆 / 箭头 / 直线 / 画笔 / 荧光笔",
                    "文字 / 马赛克 / 高斯模糊 / 撤销重做",
                    "复制、保存（PNG/JPG）、贴图、历史记录",
                    "贴图：移动 / 缩放 / 透明度 / 旋转 / 翻转 / 穿透",
                    "F3 剪贴板图片贴图，全屏颜色拾取",
                ])
                featureCard(title: "右键助手能力", icon: "contextualmenu.and.cursorarrow", items: [
                    "访达右键扩展 + 菜单栏菜单 + 快速菜单",
                    "新建文件（14 种模板，支持自定义模板）",
                    "常用目录（含子文件夹）、常用 APP",
                    "常用脚本（Shell / AppleScript + 占位符）",
                    "进入 VS Code / Sublime Text / 终端 / iTerm2",
                    "拷贝路径、复制文件名、隐藏 / 取消隐藏",
                    "文件图标、颜色拾取、复制到 / 移动到、嵌入文件夹",
                    "ZIP 压缩 / 解压、文件哈希、简介、转图片、壁纸",
                ])
            }

            SettingsSection(title: "配置文件与数据目录") {
                Text("~/Library/Application Support/SnipRight/")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("config.json 保存全部设置；History/ 保存截图历史；PendingCommands/ 为主 App 与访达扩展之间的指令队列。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func featureCard(title: String, icon: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(Color.accentColor)
                Text(title).font(.system(size: 13.5, weight: .semibold))
            }
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.green)
                        .padding(.top, 2)
                    Text(item).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07)))
    }
}