import Foundation
import AppKit
import Network

enum LanTransferKind: String {
    /// 本机发送给其他设备
    case send
    /// 收到其他设备发来的文件
    case receive
    /// 局域网设备通过网页下载了本机共享的文件
    case served
}

enum LanTransferStatus: Equatable {
    case waiting
    case transferring
    case completed
    case failed
    case rejected

    var isActive: Bool { self == .waiting || self == .transferring }
}

struct LanTransfer: Identifiable, Equatable {
    let id: UUID
    let kind: LanTransferKind
    let fileName: String
    let peerName: String
    var totalBytes: Int64
    var transferredBytes: Int64
    var status: LanTransferStatus
    var savedPath: String?
    var startedAt: Date
    var message: String?
}

struct LanPeer: Identifiable, Equatable {
    let id: String
    var name: String
    var host: String?
    var port: UInt16?
    var lastSeen: Date

    var isResolved: Bool { host != nil && port != nil }

    var addressText: String {
        guard let host, let port else { return "正在解析地址…" }
        return "\(host):\(port)"
    }
}

/// 局域网文件共享与传输的总控：
/// - 根据配置启停 HTTP 服务（网页共享 / 接收）与 Bonjour 发现
/// - 管理共享列表、附近设备、传输记录
/// - 发送文件（URLSession 流式上传，文件夹自动压缩为 ZIP）
final class LanShareManager: NSObject, ObservableObject {
    static let shared = LanShareManager()

    @Published private(set) var state: LanShareServer.State = .stopped
    @Published private(set) var sharedItems: [LanSharedItem] = []
    @Published private(set) var peers: [LanPeer] = []
    @Published private(set) var transfers: [LanTransfer] = []
    @Published private(set) var localAddresses: [LanLocalAddress] = []
    @Published var pendingSend: [URL] = []
    @Published private(set) var discoveryError: String?

    private let server = LanShareServer()
    private let browser = LanShareBrowser()
    private let deviceID: String
    private var config = LanShareConfig()
    private var appliedServiceKey = ""
    private var didRestoreShared = false

    private static let sharedPathsKey = "SnipRightLanSharedPaths"
    private static let receiveImportKey = "SnipRightLanReceiveImportDone"

    /// 手动加入共享列表的文件/文件夹路径（持久化到 UserDefaults）
    private var manualPaths: [String] = []
    /// 文件系统监听（目录/文件变更 → 防抖刷新共享列表）
    private let watchQueue = DispatchQueue(label: "com.snipright.lanshare.watch", qos: .utility)
    private var watchSources: [String: DispatchSourceFileSystemObject] = [:]
    private var refreshTimer: Timer?
    private var refreshScheduled = false
    private var activationObserver: NSObjectProtocol?
    private static let itemResourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey, .isDirectoryKey]

    private var urlSession: URLSession!
    private let sessionLock = NSLock()
    private var uploadTasks: [Int: UploadTaskInfo] = [:]
    private var responseBuffers: [Int: Data] = [:]

    private var approvalQueue: [PendingApproval] = []
    private var isShowingApproval = false

    private struct UploadTaskInfo {
        let transferID: UUID
        let cleanupDir: URL?
    }

    private struct PendingApproval {
        let id: UUID
        let tempURL: URL
        let fileName: String
        let from: String
        let reply: (Bool, String) -> Void
    }

    private override init() {
        let key = "SnipRightLanDeviceID"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            deviceID = existing
        } else {
            let generated = UUID().uuidString
            UserDefaults.standard.set(generated, forKey: key)
            deviceID = generated
        }
        super.init()
        server.delegate = self
        browser.onResults = { [weak self] results in
            DispatchQueue.main.async { self?.handleBrowserResults(results) }
        }
        browser.onError = { [weak self] message in
            DispatchQueue.main.async { self?.discoveryError = message }
        }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 60 * 60 * 12
        configuration.waitsForConnectivity = false
        urlSession = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        updateServerMetadata()
        // App 回到前台时顺手重扫一次共享列表（防止监听漏事件 / 外部磁盘重新挂载）
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.refreshSharedFromDisk()
            }
    }

    // MARK: - 配置

    func applyConfig(_ newConfig: LanShareConfig) {
        if Thread.isMainThread {
            _applyConfig(newConfig)
        } else {
            DispatchQueue.main.async { [weak self] in self?._applyConfig(newConfig) }
        }
    }

    /// 手动重试启动（端口被占用 / 权限恢复后）
    func retry() {
        appliedServiceKey = ""
        applyConfig(config)
    }

    private func _applyConfig(_ newConfig: LanShareConfig) {
        let foldersChanged = newConfig.autoSyncFolders != config.autoSyncFolders
        config = newConfig
        if !didRestoreShared {
            didRestoreShared = true
            restoreSharedItems()
        }
        updateServerMetadata()
        if foldersChanged { refreshSharedFromDisk() }
        let port = LanShareUtils.clampedPort(newConfig.port)
        let name = LanShareUtils.displayDeviceName(configured: newConfig.deviceName)
        let key = newConfig.enabled ? "on|\(name)|\(port)" : "off"
        guard key != appliedServiceKey else { return }
        appliedServiceKey = key
        if newConfig.enabled {
            refreshLocalAddresses()
            server.start(port: port, serviceName: LanShareUtils.bonjourName(name),
                         txtRecord: ["id": deviceID, "v": "1"])
            browser.start()
            startRefreshTimer()
            refreshSharedFromDisk()
        } else {
            server.stop()
            browser.stop()
            state = .stopped
            peers = []
            discoveryError = nil
        }
    }

    private func updateServerMetadata() {
        let name = LanShareUtils.displayDeviceName(configured: config.deviceName)
        server.updateInfo([
            "name": name,
            "id": deviceID,
            "version": "1.0.0",
        ], allowUpload: config.allowUpload)
        server.updateItems(sharedItems)
    }

    func shutdown() {
        stopRefreshTimer()
        removeAllWatchers()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        server.stop()
        browser.stop()
        urlSession.invalidateAndCancel()
    }

    // MARK: - 状态 / 地址

    var activePort: UInt16 {
        if case let .running(port, _) = state { return port }
        return LanShareUtils.clampedPort(config.port)
    }

    var webURLs: [String] {
        localAddresses.map { "http://\($0.ip):\(activePort)/" }
    }

    var primaryWebURL: String? { webURLs.first }

    func refreshLocalAddresses() {
        localAddresses = LanShareUtils.localIPv4Addresses()
    }

    // MARK: - 共享列表

    /// 共享列表统一按「最近修改时间」倒序排列（最新修改/创建的在最前面）
    func share(_ urls: [URL]) {
        if addManualShared(urls) {
            Toast.show("已共享 \(sharedItems.count) 项，局域网设备可在网页中下载")
        }
    }

    /// 把文件 / 文件夹加入共享列表（去重，不弹提示），返回是否有新增
    @discardableResult
    private func addManualShared(_ urls: [URL]) -> Bool {
        var changed = false
        for url in urls {
            let fileURL = url.standardizedFileURL
            let path = fileURL.path
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if isInsideAutoFolder(path) { continue } // 已由自动同步文件夹收录
            if manualPaths.contains(path) { continue }
            manualPaths.append(path)
            changed = true
        }
        if changed {
            persistSharedPaths()
            refreshSharedFromDisk()
        }
        return changed
    }

    func removeShared(id: String) {
        guard let item = sharedItems.first(where: { $0.id == id }) else { return }
        guard !isAutoSynced(item) else { return } // 自动同步文件夹里的文件由文件夹统一管理
        let path = item.url.path
        manualPaths.removeAll { $0 == path }
        persistSharedPaths()
        refreshSharedFromDisk()
    }

    /// 清空手动共享的条目，并停止所有自动同步文件夹
    func clearShared() {
        manualPaths.removeAll()
        persistSharedPaths()
        if !config.autoSyncFolders.isEmpty {
            ConfigModel.shared.mutate { $0.lanShare.autoSyncFolders = [] }
        }
        refreshSharedFromDisk()
    }

    /// 把手动共享的路径写入 UserDefaults，重启 App 后仍保留（自动同步文件夹来自配置，不写入这里）
    private func persistSharedPaths() {
        UserDefaults.standard.set(manualPaths, forKey: Self.sharedPathsKey)
    }

    /// App 启动时恢复上次的共享列表；首次升级时把接收目录里已收到的文件补进共享列表
    private func restoreSharedItems() {
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: Self.sharedPathsKey) ?? []
        var seen = Set<String>()
        manualPaths = saved.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .filter { seen.insert($0).inserted }

        if !defaults.bool(forKey: Self.receiveImportKey) {
            defaults.set(true, forKey: Self.receiveImportKey)
            let dir = URL(fileURLWithPath: SharedUtils.expandPath(config.receiveFolder), isDirectory: true)
            if let entries = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                let sorted = entries.sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da > db
                }
                for url in sorted.prefix(50) {
                    let path = url.standardizedFileURL.path
                    if !isInsideAutoFolder(path) && !manualPaths.contains(path) { manualPaths.append(path) }
                }
            }
        }
        refreshSharedFromDisk()
        persistSharedPaths()
        startRefreshTimer()
    }

    // MARK: - 动态同步（文件系统监听 + 定时兜底）

    /// 立即按磁盘现状重扫共享列表（窗口出现 / App 激活 / 监听事件触发时调用）
    func refreshNow() {
        if Thread.isMainThread {
            refreshSharedFromDisk()
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshSharedFromDisk() }
        }
    }

    /// 是否来自「自动同步文件夹」（自动收录的条目不能单独取消，由文件夹统一管理）
    func isAutoSynced(_ item: LanSharedItem) -> Bool {
        isInsideAutoFolder(item.url.path)
    }

    /// 某个自动同步文件夹当前收录了多少项
    func autoSyncedCount(in folder: String) -> Int {
        let resolved = URL(fileURLWithPath: SharedUtils.expandPath(folder)).standardizedFileURL.path
        let prefix = resolved.hasSuffix("/") ? resolved : resolved + "/"
        return sharedItems.filter { $0.url.path.hasPrefix(prefix) }.count
    }

    /// 添加一个自动同步文件夹（写入配置，立即生效）
    func addAutoSyncFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        ConfigModel.shared.mutate { cfg in
            if !cfg.lanShare.autoSyncFolders.contains(path) { cfg.lanShare.autoSyncFolders.append(path) }
        }
    }

    /// 停止同步某个文件夹（里面的文件随之从共享列表消失）
    func removeAutoSyncFolder(_ folder: String) {
        let resolved = URL(fileURLWithPath: SharedUtils.expandPath(folder)).standardizedFileURL.path
        ConfigModel.shared.mutate { cfg in
            cfg.lanShare.autoSyncFolders.removeAll {
                URL(fileURLWithPath: SharedUtils.expandPath($0)).standardizedFileURL.path == resolved
            }
        }
    }

    /// 配置里自动同步文件夹的绝对路径（展开 ~、去重）
    private func resolvedAutoFolders() -> [String] {
        var seen = Set<String>()
        return config.autoSyncFolders.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let path = URL(fileURLWithPath: SharedUtils.expandPath(trimmed)).standardizedFileURL.path
            return seen.insert(path).inserted ? path : nil
        }
    }

    private func isInsideAutoFolder(_ path: String) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        for folder in resolvedAutoFolders() {
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            if target.hasPrefix(prefix) { return true }
        }
        return false
    }

    private func makeSharedItem(_ url: URL) -> LanSharedItem? {
        let path = url.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
        let values = try? url.resourceValues(forKeys: Self.itemResourceKeys)
        let modified = values?.contentModificationDate ?? values?.creationDate
        let size = isDir.boolValue ? 0 : LanShareUtils.fileSize(url)
        return LanSharedItem(id: LanShareUtils.stableItemID(for: path), url: url, name: url.lastPathComponent,
                             isDirectory: isDir.boolValue, size: size, modified: modified)
    }

    /// 按磁盘现状重建共享列表：
    /// - 自动同步文件夹里的文件（顶层、不含隐藏文件）全部列入
    /// - 手动共享的文件/文件夹刷新大小与修改时间；已不存在的自动移出
    /// - 整体按修改时间倒序（最新在前）；只有内容变化时才发布和持久化
    func refreshSharedFromDisk() {
        guard didRestoreShared else { return }
        let fm = FileManager.default
        let folders = resolvedAutoFolders()
        var items: [LanSharedItem] = []
        var seen = Set<String>()

        for folder in folders {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else { continue }
            let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
            let entries = (try? fm.contentsOfDirectory(at: folderURL,
                                                       includingPropertiesForKeys: Array(Self.itemResourceKeys),
                                                       options: [.skipsHiddenFiles])) ?? []
            for entry in entries {
                let url = entry.standardizedFileURL
                guard let item = makeSharedItem(url), !seen.contains(item.id) else { continue }
                seen.insert(item.id)
                items.append(item)
            }
        }

        let folderPrefixes = folders.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var keptManual: [String] = []
        for path in manualPaths {
            // 已经由自动同步文件夹覆盖的条目不再重复保留
            if folderPrefixes.contains(where: { path.hasPrefix($0) }) { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard let item = makeSharedItem(url) else { continue } // 磁盘上已删除 → 自动移出
            if keptManual.last != path { keptManual.append(path) }
            if seen.insert(item.id).inserted { items.append(item) }
        }

        items.sort { a, b in
            let da = a.modified ?? .distantPast
            let db = b.modified ?? .distantPast
            if da != db { return da > db }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        if keptManual != manualPaths {
            manualPaths = keptManual
            persistSharedPaths()
        }
        if items != sharedItems {
            sharedItems = items
            server.updateItems(items)
        }
        updateWatchers(for: items, folders: folders)
    }

    // MARK: - 文件系统监听

    private func startRefreshTimer() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            self?.refreshSharedFromDisk()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// 监听自动同步文件夹与每个共享项本身：新增/删除/重命名/修改都会收到事件，防抖合并后刷新
    private func updateWatchers(for items: [LanSharedItem], folders: [String]) {
        let fm = FileManager.default
        var wanted = Set<String>()
        for folder in folders where fm.fileExists(atPath: folder) { wanted.insert(folder) }
        for item in items { wanted.insert(item.url.path) }

        let stale = watchSources.keys.filter { !wanted.contains($0) }
        for path in stale { watchSources.removeValue(forKey: path)?.cancel() }

        for path in wanted where watchSources[path] == nil {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .attrib, .link, .rename, .delete, .revoke],
                queue: watchQueue)
            source.setEventHandler { [weak self] in
                self?.scheduleRefresh()
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            watchSources[path] = source
        }
    }

    private func removeAllWatchers() {
        for (_, source) in watchSources { source.cancel() }
        watchSources.removeAll()
    }

    /// 把同一时刻涌来的多个文件事件合并成一次刷新
    private func scheduleRefresh() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.refreshScheduled else { return }
            self.refreshScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.refreshSharedFromDisk()
            }
        }
    }

    func revealShared(_ item: LanSharedItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    // MARK: - 发送

    func prepareSend(paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        pendingSend = urls
    }

    func clearPendingSend() { pendingSend = [] }

    func sendPending(to peer: LanPeer) {
        let urls = pendingSend
        guard !urls.isEmpty else { return }
        send(urls, to: peer)
        pendingSend = []
    }

    func chooseAndSend(to peer: LanPeer) {
        let urls = Dialogs.chooseFiles(title: "选择要发送到「\(peer.name)」的文件或文件夹",
                                       allowsMultiple: true, directories: true)
        guard !urls.isEmpty else { return }
        send(urls, to: peer)
    }

    func send(_ urls: [URL], to peer: LanPeer) {
        guard let host = peer.host, let port = peer.port else {
            Dialogs.alert("暂时无法发送", "还没有解析到「\(peer.name)」的局域网地址，请稍等片刻后重试。")
            return
        }
        guard !urls.isEmpty else { return }
        let myName = LanShareUtils.displayDeviceName(configured: config.deviceName)
        let base = "http://\(LanShareUtils.hostForURL(host)):\(port)/api/upload"
        for url in urls {
            sendOne(url, to: base, peerName: peer.name, myName: myName)
        }
    }

    private func sendOne(_ url: URL, to base: String, peerName: String, myName: String) {
        let id = UUID()
        let isDir = SharedUtils.isDirectory(url)
        let displayName = isDir ? url.lastPathComponent + ".zip" : url.lastPathComponent
        let initialSize = isDir ? 0 : LanShareUtils.fileSize(url)
        appendTransfer(LanTransfer(id: id, kind: .send, fileName: displayName, peerName: peerName,
                                   totalBytes: initialSize, transferredBytes: 0, status: .waiting,
                                   savedPath: nil, startedAt: Date(), message: nil))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var uploadURL = url
            var tempDir: URL?
            if isDir {
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("snipright-lan-send-\(id.uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let zipURL = dir.appendingPathComponent(LanShareUtils.tempZipName(for: url.lastPathComponent))
                guard LanShareUtils.zipDirectory(url, to: zipURL) else {
                    try? FileManager.default.removeItem(at: dir)
                    DispatchQueue.main.async {
                        self?.updateTransfer(id) {
                            $0.status = .failed
                            $0.message = "压缩文件夹失败"
                        }
                    }
                    return
                }
                uploadURL = zipURL
                tempDir = dir
            }
            let size = LanShareUtils.fileSize(uploadURL)
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateTransfer(id) { $0.totalBytes = size }
                self.startUpload(transferID: id, fileURL: uploadURL, base: base,
                                 fileName: displayName, myName: myName, cleanupDir: tempDir)
            }
        }
    }

    private func startUpload(transferID: UUID, fileURL: URL, base: String, fileName: String,
                             myName: String, cleanupDir: URL?) {
        guard var comps = URLComponents(string: base) else {
            updateTransfer(transferID) { $0.status = .failed; $0.message = "地址无效" }
            if let cleanupDir { try? FileManager.default.removeItem(at: cleanupDir) }
            return
        }
        comps.queryItems = [URLQueryItem(name: "name", value: fileName), URLQueryItem(name: "from", value: myName)]
        guard let url = comps.url else {
            updateTransfer(transferID) { $0.status = .failed; $0.message = "地址无效" }
            if let cleanupDir { try? FileManager.default.removeItem(at: cleanupDir) }
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 600
        let task = urlSession.uploadTask(with: request, fromFile: fileURL)
        sessionLock.lock()
        uploadTasks[task.taskIdentifier] = UploadTaskInfo(transferID: transferID, cleanupDir: cleanupDir)
        sessionLock.unlock()
        updateTransfer(transferID) { $0.status = .transferring }
        task.resume()
    }

    // MARK: - 传输记录

    private func appendTransfer(_ transfer: LanTransfer) {
        transfers.insert(transfer, at: 0)
        trimTransfers()
    }

    private func updateTransfer(_ id: UUID, _ body: (inout LanTransfer) -> Void) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        var copy = transfers[index]
        body(&copy)
        transfers[index] = copy
    }

    private func trimTransfers() {
        guard transfers.count > 200 else { return }
        var finishedToKeep = 150
        var kept: [LanTransfer] = []
        for transfer in transfers {
            if transfer.status.isActive {
                kept.append(transfer)
            } else if finishedToKeep > 0 {
                kept.append(transfer)
                finishedToKeep -= 1
            }
        }
        transfers = kept
    }

    func clearFinishedTransfers() {
        transfers.removeAll { !$0.status.isActive }
    }

    func revealTransfer(_ transfer: LanTransfer) {
        guard transfer.kind == .receive,
              let path = transfer.savedPath,
              FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openReceiveFolder() {
        let url = URL(fileURLWithPath: SharedUtils.expandPath(config.receiveFolder), isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    // MARK: - 附近设备

    private func handleBrowserResults(_ results: [LanShareBrowserResult]) {
        let existing = Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) })
        let ownServiceName = LanShareUtils.bonjourName(
            LanShareUtils.displayDeviceName(configured: config.deviceName))
        var seen = Set<String>()
        var updated: [LanPeer] = []
        for result in results {
            if !result.deviceID.isEmpty && result.deviceID == deviceID { continue }
            if result.deviceID.isEmpty && result.serviceName == ownServiceName { continue }
            let id = result.deviceID.isEmpty ? "name:\(result.serviceName)" : result.deviceID
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            let previous = existing[id]
            updated.append(LanPeer(id: id, name: result.serviceName,
                                   host: result.host ?? previous?.host,
                                   port: result.port ?? previous?.port,
                                   lastSeen: Date()))
        }
        updated.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        peers = updated
    }

    // MARK: - 接收

    private func processApprovals() {
        guard !isShowingApproval, !approvalQueue.isEmpty else { return }
        isShowingApproval = true
        let approval = approvalQueue.removeFirst()
        let size = LanShareUtils.fileSize(approval.tempURL)
        let approved = Dialogs.confirm(
            "收到局域网文件",
            "「\(approval.from)」想发送「\(approval.fileName)」（\(LanShareUtils.humanSize(size))）到这台 Mac，是否接收？",
            confirmTitle: "接收")
        finalizeApproval(approval, approved: approved)
        isShowingApproval = false
        processApprovals()
    }

    private func finalizeApproval(_ approval: PendingApproval, approved: Bool) {
        guard approved else {
            if FileManager.default.fileExists(atPath: approval.tempURL.path) {
                try? FileManager.default.removeItem(at: approval.tempURL)
            }
            updateTransfer(approval.id) { $0.status = .rejected; $0.message = "已拒绝接收" }
            approval.reply(false, "接收方拒绝接收该文件")
            return
        }
        do {
            let destDir = URL(fileURLWithPath: SharedUtils.expandPath(config.receiveFolder), isDirectory: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let ext = (approval.fileName as NSString).pathExtension
            let base = (approval.fileName as NSString).deletingPathExtension
            let dest = SharedUtils.uniqueURL(in: destDir, baseName: base, ext: ext)
            try FileManager.default.moveItem(at: approval.tempURL, to: dest)
            updateTransfer(approval.id) {
                $0.status = .completed
                $0.transferredBytes = $0.totalBytes
                $0.savedPath = dest.path
                $0.message = "来自 \(approval.from)"
            }
            // 收到的文件自动加入共享列表，显示在传输窗口「共享的文件」中，手机网页也能看到并下载
            addManualShared([dest])
            Toast.show("已接收「\(approval.fileName)」并加入共享列表")
            approval.reply(true, dest.lastPathComponent)
        } catch {
            if FileManager.default.fileExists(atPath: approval.tempURL.path) {
                try? FileManager.default.removeItem(at: approval.tempURL)
            }
            updateTransfer(approval.id) { $0.status = .failed; $0.message = "保存失败：\(error.localizedDescription)" }
            approval.reply(false, "接收方保存文件失败")
        }
    }
}

// MARK: - LanShareServerDelegate

extension LanShareManager: LanShareServerDelegate {
    func serverStateDidChange(_ newState: LanShareServer.State) {
        DispatchQueue.main.async {
            self.state = newState
            switch newState {
            case .running:
                self.refreshLocalAddresses()
            case .failed(let message):
                Toast.show("局域网服务未启动：\(message)")
            default:
                break
            }
        }
    }

    func serverUploadDidStart(id: UUID, fileName: String, from: String, totalBytes: Int64) {
        appendTransfer(LanTransfer(id: id, kind: .receive, fileName: fileName, peerName: from,
                                   totalBytes: totalBytes, transferredBytes: 0, status: .transferring,
                                   savedPath: nil, startedAt: Date(), message: nil))
    }

    func serverUpload(id: UUID, didProgress received: Int64, totalBytes: Int64) {
        updateTransfer(id) { transfer in
            transfer.transferredBytes = received
            if totalBytes > 0 { transfer.totalBytes = totalBytes }
        }
    }

    func serverUploadDidFinish(id: UUID, tempURL: URL, fileName: String, from: String,
                               reply: @escaping (Bool, String) -> Void) {
        let approval = PendingApproval(id: id, tempURL: tempURL, fileName: fileName, from: from, reply: reply)
        if config.autoAccept {
            finalizeApproval(approval, approved: true)
        } else {
            approvalQueue.append(approval)
            processApprovals()
        }
    }

    func serverDidServe(itemName: String, from: String, bytes: Int64) {
        appendTransfer(LanTransfer(id: UUID(), kind: .served, fileName: itemName, peerName: from,
                                   totalBytes: bytes, transferredBytes: bytes, status: .completed,
                                   savedPath: nil, startedAt: Date(), message: "对方已下载完成"))
    }
}

// MARK: - URLSession（发送进度与结果）

extension LanShareManager: URLSessionTaskDelegate, URLSessionDataDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sessionLock.lock()
        let info = uploadTasks[task.taskIdentifier]
        sessionLock.unlock()
        guard let info else { return }
        DispatchQueue.main.async {
            self.updateTransfer(info.transferID) { transfer in
                transfer.transferredBytes = totalBytesSent
                if totalBytesExpectedToSend > 0 { transfer.totalBytes = totalBytesExpectedToSend }
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        sessionLock.lock()
        responseBuffers[dataTask.taskIdentifier, default: Data()].append(data)
        sessionLock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let key = task.taskIdentifier
        sessionLock.lock()
        let info = uploadTasks.removeValue(forKey: key)
        let responseData = responseBuffers.removeValue(forKey: key) ?? Data()
        sessionLock.unlock()
        let statusCode = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        DispatchQueue.main.async {
            guard let info else { return }
            var payload: [String: Any] = [:]
            if let obj = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any] {
                payload = obj
            }
            if let error {
                let ns = error as NSError
                var message = error.localizedDescription
                if ns.domain == NSURLErrorDomain,
                   ns.code == NSURLErrorCannotConnectToHost || ns.code == NSURLErrorTimedOut
                    || ns.code == NSURLErrorNetworkConnectionLost {
                    message = "无法连接到对方设备（\(error.localizedDescription)）"
                }
                self.updateTransfer(info.transferID) { $0.status = .failed; $0.message = message }
            } else if statusCode == 200 {
                let saved = payload["saved"] as? String
                self.updateTransfer(info.transferID) {
                    $0.status = .completed
                    $0.transferredBytes = $0.totalBytes
                    $0.savedPath = saved
                    $0.message = saved.map { "对方已保存为「\($0)」" }
                }
            } else if statusCode == 403 {
                let msg = (payload["error"] as? String) ?? "对方拒绝接收"
                self.updateTransfer(info.transferID) { $0.status = .rejected; $0.message = msg }
                Toast.show("对方拒绝接收：\(msg)")
            } else {
                let msg = (payload["error"] as? String) ?? "对方返回错误（\(statusCode)）"
                self.updateTransfer(info.transferID) { $0.status = .failed; $0.message = msg }
            }
            if let cleanupDir = info.cleanupDir {
                try? FileManager.default.removeItem(at: cleanupDir)
            }
        }
    }
}