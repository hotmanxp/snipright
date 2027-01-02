import SwiftUI
import AppKit
import ApplicationServices

struct RemoteHostSettingsView: View {
    @EnvironmentObject var model: ConfigModel
    @State private var snap = RemoteHostController.shared.snapshot()
    @State private var qrImage: NSImage?
    @State private var qrSourceURL: String?
    @State private var updateTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(
                title: "远程控制（被控端）",
                subtitle: "原生被控端服务：浏览器打开链接或扫码直连，WebCodecs 硬件解码，支持 H.264 / HEVC 串流与键鼠控制"
            )

            statusSection
            if snap.running { accessSection }
            streamSection
            controlSection
            terminalSection
            updateSection

            Text("参考 TailRemote 的设计思路：零框架原生被控端 + 浏览器控制端，无需安装客户端、不依赖厂商中转服务器。本实现使用 HTTPS + WebSocket（tcp:7443）承载加密画面与控制通道，所有数据只在你自己的设备之间传输。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .remoteHostStateDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .configDidChange)) { _ in refresh() }
    }

    // MARK: - 状态

    private var statusSection: some View {
        SettingsSection(title: "服务状态") {
            HStack(spacing: 10) {
                Circle()
                    .fill(snap.running ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 10, height: 10)
                Text(snap.running ? "运行中" : "已停止")
                    .font(.system(size: 13.5, weight: .semibold))
                if snap.running {
                    Text("· 已连接 \(snap.clientCount) 台控制端 · 端口 \(snap.port)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("开启被控端服务", isOn: enabledBinding)
                    .toggleStyle(.switch)
            }

            if let error = snap.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 16) {
                permissionRow(title: "屏幕录制", granted: snap.screenRecordingGranted, symbol: "display") {
                    NSApp.activate(ignoringOtherApps: true)
                    _ = CGRequestScreenCaptureAccess()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                    }
                }
                permissionRow(title: "辅助功能（键鼠控制）", granted: snap.accessibilityGranted, symbol: "keyboard") {
                    RemoteInputInjector.requestAccessibilityPrompt()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                    }
                }
                Spacer()
            }
            Text("点「去授权」后系统会弹出授权提示并打开系统设置；若列表里没有 ZaiHelper，点「+」添加 /Applications/ZaiHelper.app 并打开开关。授权成功后这里会自动刷新（ad-hoc 签名重新编译后需要重新授权）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func permissionRow(title: String, granted: Bool, symbol: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Color.green : Color.orange)
            Text("\(title)：\(granted ? "已授权" : "未授权")")
                .font(.system(size: 12.5))
            if !granted {
                Button("去授权", action: action)
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { model.config.remote.enabled },
            set: { value in
                QRCodeLogger.log("remote enabled -> \(value)")
                model.mutate { $0.remote.enabled = value }
            }
        )
    }

    // MARK: - 扫码 / 地址

    private var accessSection: some View {
        SettingsSection(
            title: "扫码或链接连接",
            footer: "控制端无需安装客户端：手机 / iPad / 另一台电脑用浏览器打开地址，或直接扫描二维码。首次访问自签证书时浏览器会提示不安全，点「高级 → 继续访问」即可（流量仍为 TLS 加密，仅信任自签证书）。修改端口或刷新令牌后请重新扫码。"
        ) {
            HStack(alignment: .top, spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white)
                    if let qrImage {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 172, height: 172)
                            .padding(6)
                    } else {
                        Text("二维码生成中…").font(.caption).foregroundStyle(.black.opacity(0.6))
                    }
                }
                .frame(width: 184, height: 184)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(snap.urls.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            Text(item.label)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 96, alignment: .leading)
                                .foregroundStyle(.secondary)
                            Text(item.url)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 300, alignment: .leading)
                            Button("复制") { copyToPasteboard(item.url) }
                                .controlSize(.small)
                        }
                    }
                    HStack(spacing: 8) {
                        Text("配对令牌")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 96, alignment: .leading)
                            .foregroundStyle(.secondary)
                        Text(snap.token)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                        Button("复制") { copyToPasteboard(snap.token) }
                            .controlSize(.small)
                        Button("刷新令牌") { RemoteHostController.shared.refreshToken() }
                            .controlSize(.small)
                    }
                    if snap.clientCount > 0 {
                        Text("实时画面：\(snap.width)×\(snap.height) · \(Int(snap.fps)) fps · \(formatBitrate(snap.kbps)) · \(snap.codec.uppercased())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("等待控制端接入…可在任意浏览器打开上面的地址或扫描左侧二维码。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if snap.screenRecordingGranted == false {
                        Text("提示：未授予「屏幕录制」权限时，控制端连接后会看到授权错误提示。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func formatBitrate(_ kbps: Double) -> String {
        if kbps >= 1000 { return String(format: "%.1f Mbps", kbps / 1000) }
        return "\(Int(kbps)) kbps"
    }

    // MARK: - 画面与编码

    private var streamSection: some View {
        SettingsSection(
            title: "画面与编码",
            footer: "服务运行中修改端口、编码器、帧率、分辨率或光标显示会自动重启服务 / 采集（已连接的控制端会断开并自动重连）。HEVC 更省带宽，但需要控制端浏览器支持 HEVC 解码（Safari 或带硬件解码的 Chrome）；遇到无法解码时请切回 H.264。"
        ) {
            HStack(spacing: 8) {
                Text("监听端口")
                    .frame(width: 120, alignment: .leading)
                TextField("7443", value: $model.config.remote.port, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 88)
                Text("默认 7443（HTTPS + WebSocket）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("视频编码器")
                    .frame(width: 120, alignment: .leading)
                Picker("", selection: $model.config.remote.codec) {
                    ForEach(RemoteVideoCodec.allCases, id: \.self) { codec in
                        Text(codec.title).tag(codec)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("帧率上限")
                    .frame(width: 120, alignment: .leading)
                Picker("", selection: $model.config.remote.maxFrameRate) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                    Text("90 fps").tag(90)
                    Text("120 fps").tag(120)
                    Text("144 fps").tag(144)
                }
                .labelsHidden()
                .frame(width: 120)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("分辨率上限（长边）")
                    .frame(width: 120, alignment: .leading)
                Picker("", selection: $model.config.remote.maxDimension) {
                    Text("1280（省流）").tag(1280)
                    Text("1920（1080p）").tag(1920)
                    Text("2560（2K · 推荐）").tag(2560)
                    Text("3840（4K）").tag(3840)
                }
                .labelsHidden()
                .frame(width: 190)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("默认码率模式")
                    .frame(width: 120, alignment: .leading)
                Picker("", selection: $model.config.remote.streamMode) {
                    ForEach(RemoteStreamMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                Text("控制端页面上也可随时切换")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            Toggle("把鼠标指针画进画面（showsCursor）", isOn: $model.config.remote.showCursor)
        }
    }

    // MARK: - 控制与安全

    private var controlSection: some View {
        SettingsSection(
            title: "控制与安全",
            footer: "安全边界：默认只接受回环 / 局域网 / Tailscale（100.64.0.0/10）等私有地址的连接，且必须携带本次开启时随机生成的配对令牌；不要把端口映射到公网。Tailscale 模式下还需在 Tailscale ACL 中放行 tcp:7443。"
        ) {
            Toggle("允许控制端注入键鼠与文本（关闭后仅可观看画面）", isOn: $model.config.remote.allowInput)
            Toggle("允许控制端写入被控端剪贴板", isOn: $model.config.remote.allowClipboard)
            Toggle("允许公网 IP 访问（不推荐，仅在你已自建安全隧道时开启）", isOn: $model.config.remote.allowPublicAccess)
            if snap.selectedDisplayID != nil, snap.displays.count > 1 {
                HStack(spacing: 8) {
                    Text("采集的显示器")
                        .frame(width: 120, alignment: .leading)
                    Picker("", selection: displayBinding) {
                        ForEach(snap.displays) { display in
                            Text("\(display.name)\(display.isMain ? "（主）" : "") · \(display.width)×\(display.height)").tag(display.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 300)
                }
            }
        }
    }

    private var displayBinding: Binding<CGDirectDisplayID> {
        Binding(
            get: { snap.selectedDisplayID ?? CGMainDisplayID() },
            set: { newValue in RemoteHostController.shared.selectDisplay(newValue) }
        )
    }

    // MARK: - 远程终端

    private var terminalSection: some View {
        SettingsSection(
            title: "远程终端",
            footer: "对齐 UU 远程「终端」：被控端在内置 PTY 会话里直接运行 shell（不经 sshd）。手机控制端进入「远程控制 → 更多 → 终端」即可接入；本机 Terminal 执行 ZaiHelper term attach <会话名> 可接入同一个会话，两处看到的是同一份输出。会话随被控端停止一起结束；锁屏时控制端需先验证系统账户密码才能新建 / 接入（只验证不解锁）。"
        ) {
            Toggle("允许控制端使用远程终端", isOn: $model.config.remote.allowTerminal)
            if snap.terminalSessions.isEmpty {
                Text("暂无终端会话")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snap.terminalSessions) { s in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(s.alive ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 8, height: 8)
                        Text("#\(s.sid) \(s.name)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("\(s.alive ? "运行中" : "已结束") · \(s.cols)×\(s.rows) · \(s.shell) · 接入 \(s.attached)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("终止") {
                            _ = RemoteHostController.shared.terminals.kill(sid: UInt32(s.sid))
                            RemoteHostController.shared.terminalSessionsDidChange()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                    }
                }
            }
        }
    }

    // MARK: - 手机端更新

    private var updateSection: some View {
        let _ = updateTick
        let pkg = AppUpdateStore.currentPackage()
        return SettingsSection(
            title: "手机端应用更新（lan-agent）",
            footer: "手机端 lan-agent 启动时及「设置 → 关于 → 检查更新」会通过本服务（HTTPS \(snap.port)）检测并下载安装。发布新包：在 lan-agent 仓库执行 scripts/publish-update.sh，文件写入 ~/Library/Application Support/ZaiHelper/Update/。"
        ) {
            HStack(spacing: 8) {
                Image(systemName: pkg == nil ? "shippingbox" : "checkmark.seal.fill")
                    .foregroundStyle(pkg == nil ? Color.secondary : Color.green)
                if let pkg {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已发布 lan-agent \(pkg.manifest.versionName) (versionCode \(pkg.manifest.versionCode))")
                            .font(.system(size: 13, weight: .medium))
                        Text("\(pkg.manifest.file) · \(formatBytes(pkg.sizeBytes))" + (pkg.sha256.isEmpty ? "" : " · sha256 \(pkg.sha256.prefix(12))…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未发布更新包")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新") { updateTick += 1; refresh() }
                    .controlSize(.small)
                Button("打开更新目录") {
                    AppUpdateStore.ensureDirectory()
                    NSWorkspace.shared.open(AppUpdateStore.directory)
                }
                .controlSize(.small)
            }
        }
    }

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    // MARK: - 刷新与工具

    private func refresh() {
        let latest = RemoteHostController.shared.snapshot()
        snap = latest
        if latest.running, let url = RemoteHostController.shared.primaryURL() {
            if qrSourceURL != url || qrImage == nil {
                qrSourceURL = url
                qrImage = RemoteHostController.shared.qrImage(for: url, side: 300)
            }
        } else {
            qrSourceURL = nil
            qrImage = nil
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}

private enum QRCodeLogger {
    static func log(_ message: String) {
        NSLog("SnipRight RemoteHost: \(message)")
    }
}