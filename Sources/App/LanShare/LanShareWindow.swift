import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 窗口控制器

final class LanShareWindowController: NSObject, NSWindowDelegate {
    static let shared = LanShareWindowController()
    private var window: NSWindow?

    private override init() { super.init() }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let root = LanShareView()
                .environmentObject(ConfigModel.shared)
                .environmentObject(LanShareManager.shared)
            let controller = NSHostingController(rootView: root)
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let targetW = min(940, visible.width - 48)
            let targetH = min(780, visible.height - 48)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: targetW, height: targetH),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "局域网传输"
            w.contentViewController = controller
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 800, height: 620)
            w.setFrameAutosaveName("SnipRightLanShareWindow")
            // 之前保存的窗口较小时自动放大到舒适尺寸
            if w.frame.width < 880 || w.frame.height < 700 {
                w.setContentSize(NSSize(width: targetW, height: targetH))
                w.center()
            }
            w.delegate = self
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

// MARK: - 二维码

struct LanQRCodeView: View {
    let text: String
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.1))
                    .overlay(Image(systemName: "qrcode").font(.system(size: 34)).foregroundStyle(.secondary))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1)))
        .onAppear { image = LanShareUtils.qrImage(for: text) }
        .onChange(of: text) { _, newValue in image = LanShareUtils.qrImage(for: newValue) }
    }
}

// MARK: - 主界面

struct LanShareView: View {
    @EnvironmentObject var model: ConfigModel
    @EnvironmentObject var lan: LanShareManager
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageTitle(title: "局域网传输",
                                  subtitle: "同一 Wi-Fi / 局域网下的手机和电脑可扫码或用浏览器互传文件，多台 Mac 之间可直接发送")
                serviceCard
                sharedCard
                peersCard
                transfersCard
                footerNote
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 780, minHeight: 600)
        .onAppear { lan.refreshNow() }
    }

    private var footerNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield").font(.system(size: 11))
            Text("仅在可信局域网中使用；共享期间同一网络内的设备都可以访问。首次开启时如系统询问是否允许接受传入连接，请点「允许」。")
                .font(.caption2)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }

    // MARK: 共享服务

    private var serviceCard: some View {
        SettingsSection(title: "共享服务") {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusTitle).font(.system(size: 14, weight: .semibold))
                            Text(statusDetail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { model.config.lanShare.enabled },
                            set: { newValue in
                                model.config.lanShare.enabled = newValue
                                if newValue { lan.refreshLocalAddresses() }
                            }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.regular)
                    }
                    if case .running = lan.state {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(lan.webURLs, id: \.self) { url in
                                HStack(spacing: 8) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.accentColor)
                                    Text(url)
                                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                                        .textSelection(.enabled)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Button {
                                        copyToPasteboard(url)
                                    } label: {
                                        Image(systemName: "doc.on.doc").font(.system(size: 11.5))
                                    }
                                    .buttonStyle(.borderless)
                                    .help("复制地址")
                                    if url == lan.primaryWebURL {
                                        Button {
                                            if let target = URL(string: url) { NSWorkspace.shared.open(target) }
                                        } label: {
                                            Image(systemName: "safari").font(.system(size: 12))
                                        }
                                        .buttonStyle(.borderless)
                                        .help("在本机浏览器打开")
                                    }
                                }
                            }
                            if lan.localAddresses.isEmpty {
                                Text("未检测到局域网 IP，请确认已连接 Wi-Fi 或有线网络")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if lan.localAddresses.count > 1 {
                                Text("已列出全部网卡地址，手机与电脑需在同一网络")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.07)))
                    }
                    if case .failed(let message) = lan.state {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(message).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("重试") {
                                lan.retry()
                            }
                            .controlSize(.small)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.orange.opacity(0.1)))
                    }
                    Text("手机与电脑连接同一 Wi-Fi 后，扫描右侧二维码或访问上方地址，即可在浏览器中下载共享文件、上传文件给这台 Mac。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .running = lan.state, let primary = lan.primaryWebURL {
                    VStack(spacing: 6) {
                        LanQRCodeView(text: primary)
                            .frame(width: 136, height: 136)
                        Text("手机扫码打开网页")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private var statusColor: Color {
        switch lan.state {
        case .running: return .green
        case .starting: return .orange
        case .failed: return .red
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }

    private var statusTitle: String {
        switch lan.state {
        case .running: return "正在共享"
        case .starting: return "正在启动…"
        case .failed: return "服务未能启动"
        case .stopped: return "未开启"
        }
    }

    private var statusDetail: String {
        switch lan.state {
        case .running(let port, let name):
            return "设备「\(name)」已在端口 \(port) 上广播，附近设备会自动发现这台 Mac"
        case .starting:
            return "正在监听端口并广播服务…"
        case .failed:
            return "请根据下方提示处理后点击「重试」"
        case .stopped:
            return model.config.lanShare.enabled ? "正在停止服务…" : "打开右侧开关即可开启共享服务"
        }
    }

    // MARK: 共享的文件

    private var sharedCard: some View {
        SettingsSection(title: "共享的文件",
                        footer: "列表按最近修改时间排列，最新修改或创建的在最上面；文件增删改会实时同步，无需重启。「添加文件夹…」会把整个文件夹打包为一个 ZIP；「自动同步文件夹…」会把里面的文件逐个列出并持续同步（新增、修改、删除自动刷新）。局域网设备打开网页后即可下载这里的内容。") {
            if lan.sharedItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up.on.square")
                        .font(.system(size: 26))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.7))
                    Text(isDropTargeted ? "松开即可添加到共享列表" : "拖入文件或文件夹到这里共享")
                        .font(.system(size: 13))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 96)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.1) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(lan.sharedItems.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider() }
                        sharedRow(item)
                    }
                }
                .padding(.horizontal, 2)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear))
            }
            if !model.config.lanShare.autoSyncFolders.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("自动同步文件夹")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                        .padding(.bottom, 4)
                    ForEach(Array(model.config.lanShare.autoSyncFolders.enumerated()), id: \.element) { index, folder in
                        if index > 0 { Divider() }
                        autoSyncFolderRow(folder)
                    }
                }
                .padding(.horizontal, 2)
            }
            HStack(spacing: 8) {
                Button {
                    let urls = Dialogs.chooseFiles(title: "选择要共享的文件", allowsMultiple: true, directories: false)
                    if !urls.isEmpty { lan.share(urls) }
                } label: {
                    Label("添加文件…", systemImage: "plus")
                }
                Button {
                    let urls = Dialogs.chooseFiles(title: "选择要共享的文件夹", allowsMultiple: true, directories: true)
                    if !urls.isEmpty { lan.share(urls) }
                } label: {
                    Label("添加文件夹…", systemImage: "folder.badge.plus")
                }
                Button {
                    if let url = Dialogs.chooseDirectory(title: "选择要自动同步的文件夹") {
                        lan.addAutoSyncFolder(url)
                    }
                } label: {
                    Label("自动同步文件夹…", systemImage: "arrow.triangle.2.circlepath")
                }
                Spacer()
                if !lan.sharedItems.isEmpty {
                    Text("\(lan.sharedItems.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        lan.clearShared()
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                }
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private func sharedMetaText(_ item: LanSharedItem) -> String {
        var parts: [String] = [item.isDirectory ? "文件夹" : LanShareUtils.humanSize(item.size)]
        if let modified = item.modified { parts.append(LanShareUtils.shortDateText(modified)) }
        return parts.joined(separator: " · ")
    }

    private func sharedRow(_ item: LanSharedItem) -> some View {
        let auto = lan.isAutoSynced(item)
        return HStack(spacing: 10) {
            Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(sharedMetaText(item))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if auto {
                Text("自动同步")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }
            IconButton(symbol: "folder", help: "在访达中显示") { lan.revealShared(item) }
            if !auto {
                IconButton(symbol: "xmark.circle", help: "取消共享") { lan.removeShared(id: item.id) }
            }
        }
        .padding(.vertical, 6)
    }

    private func autoSyncFolderRow(_ folder: String) -> some View {
        let url = URL(fileURLWithPath: SharedUtils.expandPath(folder), isDirectory: true)
        let count = lan.autoSyncedCount(in: folder)
        return HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("自动同步 · \(count) 项 · 增删改实时刷新 · \(url.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            IconButton(symbol: "folder", help: "在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Button("停止同步") { lan.removeAutoSyncFolder(folder) }
                .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !urls.isEmpty { lan.share(urls) }
        }
        return true
    }

    // MARK: 附近设备

    private var peersCard: some View {
        SettingsSection(title: "附近设备",
                        footer: "自动发现同一局域网内同样开启「局域网传输」的 SnipRight 设备（Bonjour）。点击按钮选择文件即可发送，文件夹会自动压缩为 ZIP；也可以在访达右键文件 →「局域网传输」→「发送所选文件到设备…」。") {
            if !lan.pendingSend.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("待发送：\(pendingNamesText)")
                        .font(.system(size: 12.5))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("取消") { lan.clearPendingSend() }
                        .controlSize(.small)
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
            }
            if lan.peers.isEmpty {
                HStack(spacing: 8) {
                    if lan.discoveryError != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else if model.config.lanShare.enabled {
                        ProgressView().controlSize(.small)
                    }
                    Text(peersEmptyText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(lan.discoveryError != nil ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(lan.peers.enumerated()), id: \.element.id) { index, peer in
                        if index > 0 { Divider() }
                        peerRow(peer)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private var pendingNamesText: String {
        let names = lan.pendingSend.map { $0.lastPathComponent }
        if names.count <= 2 { return names.joined(separator: "、") }
        return names.prefix(2).joined(separator: "、") + " 等 \(names.count) 项"
    }

    private var peersEmptyText: String {
        if let error = lan.discoveryError, model.config.lanShare.enabled {
            return "无法发现附近设备：\(error)"
        }
        if !model.config.lanShare.enabled {
            return "开启上方共享服务后，会自动发现附近运行 SnipRight 的设备；手机 / 电脑浏览器互传请直接使用二维码或网址。"
        }
        return "正在搜索同一局域网内的其他 SnipRight 设备…（手机或电脑浏览器互传请直接使用上方二维码 / 网址）"
    }

    private func peerRow(_ peer: LanPeer) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(peer.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(peer.addressText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !lan.pendingSend.isEmpty {
                Button {
                    lan.sendPending(to: peer)
                } label: {
                    Label("发送待发送（\(lan.pendingSend.count)）", systemImage: "paperplane")
                }
                .disabled(!peer.isResolved)
            } else {
                Button {
                    lan.chooseAndSend(to: peer)
                } label: {
                    Label("发送文件…", systemImage: "paperplane")
                }
                .disabled(!peer.isResolved)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: 传输记录

    private var transfersCard: some View {
        SettingsSection(title: "传输记录") {
            HStack(spacing: 8) {
                Button {
                    lan.openReceiveFolder()
                } label: {
                    Label("打开接收文件夹", systemImage: "folder")
                }
                Spacer()
                Button {
                    lan.clearFinishedTransfers()
                } label: {
                    Label("清空已结束", systemImage: "trash")
                }
                .disabled(!lan.transfers.contains { !$0.status.isActive })
            }
            if lan.transfers.isEmpty {
                Text("暂无传输记录。收到的文件会保存在偏好设置中「局域网传输 → 接收文件」配置的文件夹里。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(lan.transfers.enumerated()), id: \.element.id) { index, transfer in
                        if index > 0 { Divider() }
                        transferRow(transfer)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func transferRow(_ transfer: LanTransfer) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: kindSymbol(transfer.kind))
                .font(.system(size: 15))
                .foregroundStyle(kindColor(transfer.kind))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(transfer.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(peerCaption(transfer))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if transfer.status.isActive {
                    ProgressView(value: progressValue(transfer))
                        .progressViewStyle(.linear)
                } else if let message = transfer.message, !message.isEmpty {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(transferTextColor(transfer.status))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(statusText(transfer))
                .font(.caption)
                .foregroundStyle(transferTextColor(transfer.status))
                .lineLimit(1)
            if transfer.kind == .receive, transfer.status == .completed, transfer.savedPath != nil {
                IconButton(symbol: "folder", help: "在访达中显示") { lan.revealTransfer(transfer) }
            }
        }
        .padding(.vertical, 6)
    }

    private func kindSymbol(_ kind: LanTransferKind) -> String {
        switch kind {
        case .send: return "arrow.up.circle.fill"
        case .receive: return "arrow.down.circle.fill"
        case .served: return "arrow.down.to.line.circle.fill"
        }
    }

    private func kindColor(_ kind: LanTransferKind) -> Color {
        switch kind {
        case .send: return .accentColor
        case .receive: return .green
        case .served: return .blue
        }
    }

    private func peerCaption(_ transfer: LanTransfer) -> String {
        switch transfer.kind {
        case .send: return "发给 \(transfer.peerName)"
        case .receive: return "来自 \(transfer.peerName)"
        case .served: return "\(transfer.peerName) 下载了共享文件"
        }
    }

    private func progressValue(_ transfer: LanTransfer) -> Double {
        guard transfer.totalBytes > 0 else { return transfer.status == .transferring ? 0 : 0 }
        return min(1, max(0, Double(transfer.transferredBytes) / Double(transfer.totalBytes)))
    }

    private func transferTextColor(_ status: LanTransferStatus) -> Color {
        switch status {
        case .completed: return .secondary
        case .failed, .rejected: return .red
        case .waiting, .transferring: return .secondary
        }
    }

    private func statusText(_ transfer: LanTransfer) -> String {
        switch transfer.status {
        case .waiting:
            return "等待中"
        case .transferring:
            let sent = LanShareUtils.humanSize(transfer.transferredBytes)
            if transfer.totalBytes > 0 {
                let percent = Int(progressValue(transfer) * 100)
                return "\(percent)% · \(sent) / \(LanShareUtils.humanSize(transfer.totalBytes))"
            }
            return sent
        case .completed:
            if transfer.totalBytes > 0 { return "已完成 · \(LanShareUtils.humanSize(transfer.totalBytes))" }
            return "已完成"
        case .failed:
            return "失败"
        case .rejected:
            return "已拒绝"
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show("已复制地址：\(text)")
    }
}