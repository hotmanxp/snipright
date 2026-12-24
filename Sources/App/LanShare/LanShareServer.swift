import Foundation
import Network

/// 局域网共享服务的代理回调（全部在主线程派发）
protocol LanShareServerDelegate: AnyObject {
    func serverStateDidChange(_ state: LanShareServer.State)
    func serverUploadDidStart(id: UUID, fileName: String, from: String, totalBytes: Int64)
    func serverUpload(id: UUID, didProgress received: Int64, totalBytes: Int64)
    /// 上传内容已完整写入临时文件，由代理决定接收或拒绝；reply 可在任意线程调用
    func serverUploadDidFinish(id: UUID, tempURL: URL, fileName: String, from: String,
                               reply: @escaping (Bool, String) -> Void)
    /// 局域网设备通过网页 / 接口下载了共享项
    func serverDidServe(itemName: String, from: String, bytes: Int64)
}

/// 基于 Network.framework（NWListener）的极简 HTTP/1.1 服务：
/// - 提供手机 / 电脑浏览器访问的网页（下载共享文件、上传文件）
/// - 通过 Bonjour（_snipshare._tcp）在局域网内广播自己，供其他 SnipRight 发现
final class LanShareServer {
    enum State: Equatable {
        case stopped
        case starting
        case running(port: UInt16, name: String)
        case failed(String)
    }

    weak var delegate: LanShareServerDelegate?

    private let queue = DispatchQueue(label: "com.snipright.lanshare.server", qos: .userInitiated)
    private let stateLock = NSLock()
    private var items: [LanSharedItem] = []
    private var info: [String: Any] = [:]
    private var uploadsAllowed = true

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: LanHTTPConnection] = [:]
    private var nextConnectionIndex = 0

    // MARK: - 线程安全的状态快照

    func updateItems(_ newItems: [LanSharedItem]) {
        stateLock.lock()
        items = newItems
        stateLock.unlock()
    }

    func updateInfo(_ newInfo: [String: Any], allowUpload: Bool) {
        stateLock.lock()
        info = newInfo
        uploadsAllowed = allowUpload
        stateLock.unlock()
    }

    func itemsSnapshot() -> [LanSharedItem] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return items
    }

    func item(withID id: String) -> LanSharedItem? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return items.first { $0.id == id }
    }

    func allowsUploads() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return uploadsAllowed
    }

    func infoPayload() -> [String: Any] {
        stateLock.lock()
        defer { stateLock.unlock() }
        var payload = info
        payload["allowUpload"] = uploadsAllowed
        payload["itemCount"] = items.count
        return payload
    }

    func webPageHTML() -> String { LanShareWebPage.html }

    // MARK: - 启停

    func start(port: UInt16, serviceName: String, txtRecord: [String: String]) {
        queue.async { [weak self] in
            self?._start(port: port, serviceName: serviceName, txtRecord: txtRecord)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?._stop(notify: true)
        }
    }

    private func _start(port: UInt16, serviceName: String, txtRecord: [String: String]) {
        _stop(notify: false)
        notifyState(.starting)
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let endpointPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(rawValue: LanShareUtils.defaultPort)!
            let newListener = try NWListener(using: params, on: endpointPort)
            newListener.service = NWListener.Service(name: serviceName, type: LanShareUtils.serviceType,
                                                     domain: nil, txtRecord: NWTXTRecord(txtRecord))
            newListener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    self.notifyState(.running(port: port, name: serviceName))
                case .waiting(let error):
                    self.notifyState(.failed(LanShareUtils.friendlyError(error, port: port)))
                case .failed(let error):
                    self.notifyState(.failed(LanShareUtils.friendlyError(error, port: port)))
                    self._stop(notify: false)
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            notifyState(.failed("无法开启局域网服务：\(error.localizedDescription)"))
        }
    }

    private func _stop(notify: Bool) {
        if let listener {
            listener.stateUpdateHandler = nil
            listener.newConnectionHandler = nil
            listener.cancel()
        }
        listener = nil
        let closing = connections.values
        connections.removeAll()
        for conn in closing { conn.forceClose() }
        if notify { notifyState(.stopped) }
    }

    private func accept(_ nwConnection: NWConnection) {
        nextConnectionIndex += 1
        let conn = LanHTTPConnection(connection: nwConnection, server: self, index: nextConnectionIndex)
        connections[ObjectIdentifier(conn)] = conn
        conn.start()
    }

    fileprivate func connectionDidClose(_ conn: LanHTTPConnection) {
        queue.async { [weak self] in
            self?.connections.removeValue(forKey: ObjectIdentifier(conn))
        }
    }

    // MARK: - 代理通知（主线程）

    private func notifyState(_ state: State) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.serverStateDidChange(state)
        }
    }

    func notifyUploadStart(id: UUID, fileName: String, from: String, totalBytes: Int64) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.serverUploadDidStart(id: id, fileName: fileName, from: from, totalBytes: totalBytes)
        }
    }

    func notifyUploadProgress(id: UUID, received: Int64, total: Int64) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.serverUpload(id: id, didProgress: received, totalBytes: total)
        }
    }

    func uploadDidFinish(id: UUID, tempURL: URL, fileName: String, from: String,
                         reply: @escaping (Bool, String) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let delegate = self.delegate else {
                reply(false, "接收方暂时不可用")
                return
            }
            delegate.serverUploadDidFinish(id: id, tempURL: tempURL, fileName: fileName, from: from, reply: reply)
        }
    }

    func notifyServed(itemName: String, from: String, bytes: Int64) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.serverDidServe(itemName: itemName, from: from, bytes: bytes)
        }
    }
}

// MARK: - 单个 HTTP 连接

fileprivate final class LanHTTPConnection {
    private static let headerTerminator = Data([13, 10, 13, 10])
    private static let chunkSize = 512 * 1024
    private static let maxHeaderBytes = 96 * 1024

    private let connection: NWConnection
    private let server: LanShareServer
    private let queue: DispatchQueue

    private var buffer = Data()
    private var isClosed = false
    private var headerParsed = false

    // 上传状态
    private var uploadID: UUID?
    private var uploadHandle: FileHandle?
    private var uploadTempURL: URL?
    private var uploadFileName = ""
    private var uploadFrom = ""
    private var uploadTotal: Int64 = 0
    private var uploadReceived: Int64 = 0
    private var lastProgressAt = Date.distantPast

    // 下载临时文件（文件夹压缩包）清理
    private var downloadCleanup: (() -> Void)?

    init(connection: NWConnection, server: LanShareServer, index: Int) {
        self.connection = connection
        self.server = server
        self.queue = DispatchQueue(label: "com.snipright.lanshare.conn.\(index)", qos: .userInitiated)
    }

    private var remoteAddress: String {
        if case let .hostPort(host, _) = connection.endpoint {
            return LanShareUtils.hostString(host)
        }
        return "局域网设备"
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveHeaders()
            case .failed, .cancelled:
                self.close()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func forceClose() {
        queue.async { [weak self] in self?.close() }
    }

    // MARK: - 读取请求头

    private func receiveHeaders() {
        guard !isClosed, !headerParsed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed, !self.headerParsed else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                if self.buffer.range(of: Self.headerTerminator) != nil {
                    self.parseRequest()
                    return
                }
                if self.buffer.count > Self.maxHeaderBytes {
                    self.sendError(status: 431, message: "请求头过大")
                    return
                }
            }
            if error != nil { self.close(); return }
            if isComplete { self.close(); return }
            self.receiveHeaders()
        }
    }

    private func parseRequest() {
        guard let terminatorRange = buffer.range(of: Self.headerTerminator) else {
            close()
            return
        }
        let headerData = buffer.subdata(in: 0..<terminatorRange.lowerBound)
        buffer.removeSubrange(0..<terminatorRange.upperBound)
        headerParsed = true

        let headerText = String(decoding: headerData, as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendError(status: 400, message: "请求格式错误")
            return
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else {
            sendError(status: 400, message: "请求格式错误")
            return
        }
        let method = parts[0].uppercased()
        let target = parts[1]

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        var path = target
        var query: [String: String] = [:]
        if let qIndex = path.firstIndex(of: "?") {
            let queryString = String(path[path.index(after: qIndex)...])
            path = String(path[..<qIndex])
            for pair in queryString.split(separator: "&", omittingEmptySubsequences: true) {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = LanShareUtils.decodeQueryComponent(String(kv[0]))
                let value = kv.count > 1 ? LanShareUtils.decodeQueryComponent(String(kv[1])) : ""
                query[key] = value
            }
        }
        path = path.removingPercentEncoding ?? path
        if path.hasPrefix("http://"), let url = URL(string: path) { path = url.path }

        route(method: method, path: path, query: query, headers: headers)
    }

    // MARK: - 路由

    private func route(method: String, path: String, query: [String: String], headers: [String: String]) {
        if method == "OPTIONS" {
            respond(status: 204, reason: "No Content", headers: [:], body: Data())
            return
        }
        switch (method, path) {
        case ("GET", "/"), ("GET", "/index.html"):
            respond(status: 200, reason: "OK",
                    headers: ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"],
                    body: Data(server.webPageHTML().utf8))
        case ("GET", "/api/info"):
            sendJSON(server.infoPayload())
        case ("GET", "/api/items"):
            // 列表已按修改时间倒序排好（最新在前）；mod 为修改时间（Unix 秒）
            let items = server.itemsSnapshot().map { item -> [String: Any] in
                ["id": item.id, "name": item.name, "size": item.size, "dir": item.isDirectory,
                 "mod": item.modified?.timeIntervalSince1970 ?? 0]
            }
            sendJSON(["ok": true, "items": items])
        case ("GET", let p) where p.hasPrefix("/download/"):
            handleDownload(id: String(p.dropFirst("/download/".count)))
        case ("POST", "/api/upload"), ("POST", "/api/receive"):
            handleUpload(query: query, headers: headers)
        case ("GET", "/favicon.ico"):
            respond(status: 204, reason: "No Content", headers: [:], body: Data())
        default:
            sendError(status: 404, message: "未找到该地址")
        }
    }

    private func reasonPhrase(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 409: return "Conflict"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 431: return "Request Header Fields Too Large"
        case 500: return "Internal Server Error"
        default: return status >= 500 ? "Server Error" : "Bad Request"
        }
    }

    private func respond(status: Int, reason: String, headers: [String: String], body: Data) {
        guard !isClosed else { return }
        var merged = headers
        merged["Content-Length"] = "\(body.count)"
        merged["Connection"] = "close"
        merged["X-Content-Type-Options"] = "nosniff"
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        for key in merged.keys.sorted() {
            head += "\(key): \(merged[key] ?? "")\r\n"
        }
        head += "\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            self?.close()
        })
    }

    private func sendJSON(_ object: Any, status: Int = 200) {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        respond(status: status, reason: reasonPhrase(for: status),
                headers: ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store"],
                body: data)
    }

    private func sendError(status: Int, message: String) {
        sendJSON(["ok": false, "error": message], status: status)
    }

    // MARK: - 下载

    private func handleDownload(id: String) {
        guard let item = server.item(withID: id) else {
            sendError(status: 404, message: "文件不存在或已取消共享")
            return
        }
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            sendError(status: 404, message: "文件已不在磁盘上")
            return
        }
        if item.isDirectory {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let tmpDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("snipright-lan-zip-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                let zipURL = tmpDir.appendingPathComponent(LanShareUtils.tempZipName(for: item.name))
                let ok = LanShareUtils.zipDirectory(item.url, to: zipURL)
                guard let self else {
                    try? FileManager.default.removeItem(at: tmpDir)
                    return
                }
                self.queue.async {
                    guard !self.isClosed else {
                        try? FileManager.default.removeItem(at: tmpDir)
                        return
                    }
                    guard ok else {
                        try? FileManager.default.removeItem(at: tmpDir)
                        self.sendError(status: 500, message: "文件夹压缩失败")
                        return
                    }
                    self.streamFile(url: zipURL, downloadName: item.name + ".zip") {
                        try? FileManager.default.removeItem(at: tmpDir)
                    }
                }
            }
        } else {
            streamFile(url: item.url, downloadName: item.name, cleanup: nil)
        }
    }

    private func streamFile(url: URL, downloadName: String, cleanup: (() -> Void)?) {
        downloadCleanup = cleanup
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attrs?[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: url) else {
            sendError(status: 500, message: "无法读取文件")
            return
        }
        let encoded = LanShareUtils.rfc5987Encode(downloadName)
        let fallback = LanShareUtils.asciiFallbackName(downloadName)
        let mime = LanShareUtils.mimeType(for: url)
        let head = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: \(mime)\r\n"
            + "Content-Length: \(size)\r\n"
            + "Content-Disposition: attachment; filename=\"\(fallback)\"; filename*=UTF-8''\(encoded)\r\n"
            + "Cache-Control: no-store\r\n"
            + "X-Content-Type-Options: nosniff\r\n"
            + "Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] error in
            guard let self else {
                try? handle.close()
                return
            }
            guard !self.isClosed, error == nil else {
                try? handle.close()
                self.close()
                return
            }
            self.pumpFile(handle: handle, remaining: size, downloadName: downloadName, total: size)
        })
    }

    private func pumpFile(handle: FileHandle, remaining: Int64, downloadName: String, total: Int64) {
        if isClosed {
            try? handle.close()
            return
        }
        if remaining <= 0 {
            try? handle.close()
            finishDownloadCleanup()
            server.notifyServed(itemName: downloadName, from: remoteAddress, bytes: total)
            close()
            return
        }
        let chunk: Data
        do {
            chunk = try handle.read(upToCount: Int(min(remaining, Int64(Self.chunkSize)))) ?? Data()
        } catch {
            try? handle.close()
            finishDownloadCleanup()
            close()
            return
        }
        if chunk.isEmpty {
            try? handle.close()
            finishDownloadCleanup()
            close()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil || self.isClosed {
                try? handle.close()
                self.close()
                return
            }
            self.pumpFile(handle: handle, remaining: remaining - Int64(chunk.count),
                          downloadName: downloadName, total: total)
        })
    }

    private func finishDownloadCleanup() {
        downloadCleanup?()
        downloadCleanup = nil
    }

    // MARK: - 上传

    private func handleUpload(query: [String: String], headers: [String: String]) {
        guard server.allowsUploads() else {
            sendError(status: 403, message: "接收方已关闭文件接收")
            return
        }
        guard let lengthText = headers["content-length"], let total = Int64(lengthText), total >= 0 else {
            sendError(status: 411, message: "缺少 Content-Length")
            return
        }
        guard total <= LanShareUtils.maxUploadBytes else {
            sendError(status: 413, message: "文件超过大小限制")
            return
        }
        let rawName = query["name"] ?? headers["x-file-name"] ?? "未命名文件"
        let fileName = LanShareUtils.sanitizeFileName(rawName)
        let rawFrom = query["from"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let from = rawFrom.isEmpty ? remoteAddress : LanShareUtils.sanitizeLabel(rawFrom)

        let id = UUID()
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snipright-lan-upload-\(id.uuidString).part")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: tempURL) else {
            sendError(status: 500, message: "无法创建临时文件")
            return
        }
        uploadID = id
        uploadHandle = handle
        uploadTempURL = tempURL
        uploadFileName = fileName
        uploadFrom = from
        uploadTotal = total
        uploadReceived = 0
        lastProgressAt = Date.distantPast

        if headers["expect"]?.lowercased() == "100-continue" {
            connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
        }
        server.notifyUploadStart(id: id, fileName: fileName, from: from, totalBytes: total)

        // 请求头之后已经随包到达的 body 部分
        if !buffer.isEmpty {
            let remaining = Int(max(0, uploadTotal - uploadReceived))
            let count = min(buffer.count, remaining)
            if count > 0 {
                let chunk = Data(buffer.prefix(count))
                buffer.removeAll(keepingCapacity: false)
                if !writeUploadChunk(chunk) {
                    failUpload("写入临时文件失败")
                    return
                }
            } else {
                buffer.removeAll(keepingCapacity: false)
            }
        }

        if uploadTotal == 0 || uploadReceived >= uploadTotal {
            finishUpload()
            return
        }
        receiveUploadBody()
    }

    private func writeUploadChunk(_ chunk: Data) -> Bool {
        guard !chunk.isEmpty else { return true }
        do {
            try uploadHandle?.write(contentsOf: chunk)
        } catch {
            return false
        }
        uploadReceived += Int64(chunk.count)
        let now = Date()
        if now.timeIntervalSince(lastProgressAt) >= 0.12 {
            lastProgressAt = now
            if let id = uploadID {
                server.notifyUploadProgress(id: id, received: uploadReceived, total: uploadTotal)
            }
        }
        return true
    }

    private func receiveUploadBody() {
        guard !isClosed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                let remaining = Int(max(0, self.uploadTotal - self.uploadReceived))
                let count = min(data.count, remaining)
                if count > 0 {
                    let chunk = Data(data.prefix(count))
                    if !self.writeUploadChunk(chunk) {
                        self.failUpload("写入临时文件失败")
                        return
                    }
                }
                if self.uploadReceived >= self.uploadTotal {
                    self.finishUpload()
                    return
                }
            }
            if error != nil { self.failUpload("传输中断"); return }
            if isComplete { self.failUpload("连接提前断开"); return }
            self.receiveUploadBody()
        }
    }

    private func finishUpload() {
        guard let id = uploadID, let tempURL = uploadTempURL else { return }
        try? uploadHandle?.close()
        uploadHandle = nil
        server.notifyUploadProgress(id: id, received: uploadTotal, total: uploadTotal)
        let fileName = uploadFileName
        let from = uploadFrom
        server.uploadDidFinish(id: id, tempURL: tempURL, fileName: fileName, from: from) { [weak self] accepted, message in
            self?.queue.async {
                guard let self, !self.isClosed else { return }
                if accepted {
                    self.sendJSON(["ok": true, "saved": message])
                } else {
                    self.sendJSON(["ok": false, "error": message], status: 403)
                }
            }
        }
    }

    private func failUpload(_ message: String) {
        try? uploadHandle?.close()
        uploadHandle = nil
        cleanupUploadTemp()
        sendError(status: 500, message: message)
    }

    private func cleanupUploadTemp() {
        if let temp = uploadTempURL {
            if FileManager.default.fileExists(atPath: temp.path) {
                try? FileManager.default.removeItem(at: temp)
            }
            uploadTempURL = nil
        }
    }

    // MARK: - 关闭

    func close() {
        guard !isClosed else { return }
        isClosed = true
        try? uploadHandle?.close()
        uploadHandle = nil
        cleanupUploadTemp()
        finishDownloadCleanup()
        connection.stateUpdateHandler = nil
        connection.cancel()
        server.connectionDidClose(self)
    }
}