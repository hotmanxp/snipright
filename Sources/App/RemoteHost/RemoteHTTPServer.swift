import Foundation
import Network
import Security

struct RemoteHTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let remoteIP: String?
}

struct RemoteHTTPResponse {
    let status: Int
    let headers: [String: String]
    let body: Data
    let fileURL: URL?
    let fileSize: Int64?

    init(status: Int, headers: [String: String], body: Data = Data(), fileURL: URL? = nil, fileSize: Int64? = nil) {
        self.status = status
        self.headers = headers
        self.body = body
        self.fileURL = fileURL
        self.fileSize = fileSize
    }

    static func json(_ object: Any, status: Int = 200) -> RemoteHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        return RemoteHTTPResponse(status: status, headers: [
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
        ], body: data)
    }

    static func html(_ string: String) -> RemoteHTTPResponse {
        RemoteHTTPResponse(status: 200, headers: [
            "Content-Type": "text/html; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Frame-Options": "DENY",
            "X-Content-Type-Options": "nosniff",
            "Referrer-Policy": "no-referrer",
        ], body: Data(string.utf8))
    }

    static func text(_ string: String, status: Int = 200) -> RemoteHTTPResponse {
        RemoteHTTPResponse(status: status, headers: [
            "Content-Type": "text/plain; charset=utf-8",
            "Cache-Control": "no-store",
        ], body: Data(string.utf8))
    }

    static func empty(status: Int = 204) -> RemoteHTTPResponse {
        RemoteHTTPResponse(status: status, headers: ["Cache-Control": "no-store"], body: Data())
    }

    /// 以流式发送磁盘文件（APK 更新包体积较大，不一次性读进内存）。
    static func file(url: URL, contentType: String, downloadName: String? = nil, extraHeaders: [String: String] = [:]) -> RemoteHTTPResponse? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0 else { return nil }
        var all = extraHeaders
        all["Content-Type"] = contentType
        all["Cache-Control"] = "no-store"
        all["X-Content-Type-Options"] = "nosniff"
        if let downloadName {
            let escaped = downloadName.replacingOccurrences(of: "\"", with: "")
            all["Content-Disposition"] = "attachment; filename=\"\(escaped)\""
        }
        return RemoteHTTPResponse(status: 200, headers: all, fileURL: url, fileSize: size)
    }

    func serializedHead() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(for: status))\r\n"
        var all = headers
        let length: Int64 = fileURL != nil ? (fileSize ?? 0) : Int64(body.count)
        all["Content-Length"] = "\(length)"
        all["Connection"] = "close"
        if all["Content-Type"] == nil { all["Content-Type"] = "application/octet-stream" }
        for (key, value) in all { head += "\(key): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8)
    }

    func serialized() -> Data {
        serializedHead() + body
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 426: return "Upgrade Required"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        default: return "Status"
        }
    }
}

/// 一条已完成 WebSocket 握手的连接：负责发送排队（视频帧最新帧优先、超限时触发关键帧重置）与接收帧分发。
final class RemoteWSConnection {
    let id = UUID()
    let remoteIP: String?
    private let connection: NWConnection
    private let queue: DispatchQueue

    /// 在连接队列上回调收到完整消息（text / binary）。
    var onMessage: ((RemoteWSMessage) -> Void)?
    /// 在连接队列上回调连接关闭（只回调一次）。
    var onClose: (() -> Void)?
    /// 在连接队列上回调视频发送队列溢出（需要请求关键帧并通知客户端重置解码器）。
    var onVideoOverflow: (() -> Void)?

    private var parser = RemoteWSFrameParser()
    private var closed = false
    private var closing = false
    private var closeNotified = false

    private var textQueue: [Data] = []
    private var textSending = false
    private var videoQueue: [Data] = []
    private var videoSending = false
    private let maxVideoQueueFrames = 150
    private(set) var droppedVideoFrames = 0

    init(connection: NWConnection, queue: DispatchQueue, remoteIP: String?) {
        self.connection = connection
        self.queue = queue
        self.remoteIP = remoteIP
    }

    var isClosed: Bool { closed }

    /// 供 HTTP 连接层在升级握手完成后把初始 / 后续收到的字节喂进来（在连接队列上调用）。
    func ingest(_ data: Data) {
        guard !closed else { return }
        let messages = parser.append(data)
        for message in messages {
            switch message.kind {
            case .text, .binary:
                onMessage?(message)
            case .ping(let payload):
                rawSend(RemoteWSEncoder.pong(payload))
            case .pong:
                break
            case .close(let code, let reason):
                close(code: code == 1005 ? 1000 : code, reason: reason)
                return
            }
        }
    }

    func sendText(_ string: String) {
        let frame = RemoteWSEncoder.text(string)
        queue.async { [weak self] in
            guard let self, !self.closed, !self.closing else { return }
            self.textQueue.append(frame)
            self.pumpText()
        }
    }

    /// 发送一帧二进制消息（与 sendText 共用同一条有序队列，保证终端「JSON 控制 + 二进制输出」顺序不乱）。
    func sendBinary(_ data: Data) {
        let frame = RemoteWSEncoder.binary(data)
        queue.async { [weak self] in
            guard let self, !self.closed, !self.closing else { return }
            self.textQueue.append(frame)
            self.pumpText()
        }
    }

    func sendJSON(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []) else { return }
        sendText(String(decoding: data, as: UTF8.self))
    }

    /// 发送一帧视频（已带二进制头的完整负载）。队列积压超过阈值时丢弃积压并请求关键帧。
    func sendVideo(_ packet: Data) {
        queue.async { [weak self] in
            guard let self, !self.closed, !self.closing else { return }
            if self.videoQueue.count >= self.maxVideoQueueFrames {
                self.droppedVideoFrames += self.videoQueue.count
                self.videoQueue.removeAll(keepingCapacity: true)
                self.onVideoOverflow?()
            }
            self.videoQueue.append(RemoteWSEncoder.binary(packet))
            self.pumpVideo()
        }
    }

    /// 立即发送控制帧（不排队）。
    private func rawSend(_ frame: Data) {
        guard !closed else { return }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func pumpText() {
        guard !textSending, !closed, !closing, !textQueue.isEmpty else { return }
        textSending = true
        let frame = textQueue.removeFirst()
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                self.textSending = false
                if error != nil { self.finish(); return }
                self.pumpText()
            }
        })
    }

    private func pumpVideo() {
        guard !videoSending, !closed, !closing, !videoQueue.isEmpty else { return }
        videoSending = true
        let frame = videoQueue.removeFirst()
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                self.videoSending = false
                if error != nil { self.finish(); return }
                self.pumpVideo()
            }
        })
    }

    /// 主动关闭连接（可跨线程调用）：先发 WebSocket Close 帧并等待写完成再断开，避免对端只看到 1006。
    func close(code: UInt16 = 1000, reason: String = "") {
        queue.async { [weak self] in
            guard let self, !self.closed, !self.closing else { return }
            self.closing = true
            let frame = RemoteWSEncoder.close(code: code, reason: reason)
            self.connection.send(content: frame, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] err in
                guard let self else { return }
                self.queue.async { self.finish() }
            })
            // 兜底：对端不读或网络异常时最多等 1 秒
            self.queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.finish()
            }
        }
    }

    /// 在连接队列上调用：标记关闭并取消底层连接。
    func finish() {
        guard !closed else { return }
        closed = true
        textQueue.removeAll()
        videoQueue.removeAll()
        connection.cancel()
        notifyCloseIfNeeded()
    }

    private func notifyCloseIfNeeded() {
        guard !closeNotified else { return }
        closeNotified = true
        onClose?()
    }

    /// 连接层取消 / 失败时调用（在连接队列上）。
    func transportClosed() {
        if !closed {
            closed = true
            textQueue.removeAll()
            videoQueue.removeAll()
        }
        notifyCloseIfNeeded()
    }
}

/// 极简 TLS HTTP/1.1 + WebSocket 服务器（Network.framework，原生无第三方依赖）。
final class RemoteHTTPServer {
    var router: ((RemoteHTTPRequest) -> RemoteHTTPResponse)?
    /// 返回非 nil 表示拒绝 WebSocket 升级并直接返回该 HTTP 响应；返回 nil 表示允许升级。
    var wsAuthorizer: ((RemoteHTTPRequest) -> RemoteHTTPResponse?)?
    var wsHandler: ((RemoteHTTPRequest, RemoteWSConnection) -> Void)?
    var onListenerState: ((NWListener.State) -> Void)?

    private let queue = DispatchQueue(label: "com.snipright.remote.server", qos: .userInitiated)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: RemoteHTTPConnection] = [:]
    private(set) var port: UInt16 = 0
    private(set) var isRunning = false

    func start(port: UInt16, identity: sec_identity_t) throws {
        stopSync()
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, identity)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let parameters = NWParameters(tls: tlsOptions, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw NSError(domain: "SnipRightRemote", code: 1) }
        let listener = try NWListener(using: parameters, on: nwPort)
        listener.stateUpdateHandler = { [weak self] state in
            self?.onListenerState?(state)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
        self.port = port
        self.isRunning = true
    }

    func stop() {
        queue.sync {
            self.isRunning = false
            self.listener?.cancel()
            self.listener = nil
            for (_, conn) in self.connections { conn.forceClose() }
            self.connections.removeAll()
        }
    }

    private func stopSync() {
        stop()
    }

    private func accept(_ connection: NWConnection) {
        let remoteIP = RemoteNetworkInfo.remoteIP(of: connection.endpoint)
        let handler = RemoteHTTPConnection(connection: connection, queue: queue, remoteIP: remoteIP, server: self)
        connections[ObjectIdentifier(handler)] = handler
        handler.start()
    }

    fileprivate func connectionDidClose(_ handler: RemoteHTTPConnection) {
        connections.removeValue(forKey: ObjectIdentifier(handler))
    }
}

final class RemoteHTTPConnection {
    private enum State { case http, upgraded, closed }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let remoteIP: String?
    private weak var server: RemoteHTTPServer?
    private var buffer = Data()
    private var state: State = .http
    private var ws: RemoteWSConnection?
    private var awaitingPeerClose = false
    private var peerClosed = false
    private var closeTimer: DispatchWorkItem?

    init(connection: NWConnection, queue: DispatchQueue, remoteIP: String?, server: RemoteHTTPServer) {
        self.connection = connection
        self.queue = queue
        self.remoteIP = remoteIP
        self.server = server
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] newState in
            guard let self else { return }
            switch newState {
            case .ready:
                self.receiveLoop()
            case .failed, .waiting, .cancelled:
                self.closeTransport()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func forceClose() {
        state = .closed
        ws?.transportClosed()
        connection.cancel()
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 131_072) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                switch self.state {
                case .http:
                    self.buffer.append(data)
                    self.processHTTPBuffer()
                case .upgraded:
                    self.ws?.ingest(data)
                case .closed:
                    break
                }
            }
            if error != nil || isComplete {
                self.closeTransport()
                return
            }
            if self.state == .closed { return }
            self.receiveLoop()
        }
    }

    private func processHTTPBuffer() {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 64 * 1024 { state = .closed; connection.cancel(); server?.connectionDidClose(self) }
            return
        }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound)
        buffer.removeSubrange(buffer.startIndex..<headerEnd.upperBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendAndClose(.text("Bad Request", status: 400)); return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { sendAndClose(.text("Bad Request", status: 400)); return }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { sendAndClose(.text("Bad Request", status: 400)); return }
        let method = parts[0].uppercased()
        let target = parts[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        var path = target
        var query: [String: String] = [:]
        if let comps = URLComponents(string: target) {
            path = comps.path
            for item in comps.queryItems ?? [] { query[item.name] = item.value ?? "" }
        }
        let request = RemoteHTTPRequest(method: method, path: path, query: query, headers: headers, remoteIP: remoteIP)

        if headers["upgrade"]?.lowercased() == "websocket", let key = headers["sec-websocket-key"] {
            handleUpgrade(request: request, key: key)
            return
        }
        let response = server?.router?(request) ?? RemoteHTTPResponse.text("Not Found", status: 404)
        sendAndClose(response)
    }

    private func handleUpgrade(request: RemoteHTTPRequest, key: String) {
        if let reject = server?.wsAuthorizer?(request) {
            sendAndClose(reject)
            return
        }
        let accept = RemoteWSHandshake.acceptKey(for: key)
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
        let ws = RemoteWSConnection(connection: connection, queue: queue, remoteIP: remoteIP)
        ws.onClose = { [weak self] in
            guard let self else { return }
            self.state = .closed
            self.server?.connectionDidClose(self)
        }
        self.ws = ws
        self.state = .upgraded
        server?.wsHandler?(request, ws)
        if !buffer.isEmpty {
            let leftover = buffer
            buffer.removeAll()
            ws.ingest(leftover)
        }
    }

    private func sendAndClose(_ response: RemoteHTTPResponse) {
        guard state != .closed else { return }
        state = .closed
        if let fileURL = response.fileURL {
            sendFileAndClose(response, fileURL: fileURL)
            return
        }
        let data = response.serialized()
        connection.send(
            content: data,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil {
                    self.abortAndClose()
                } else {
                    self.awaitPeerCloseThenCancel()
                }
            }
        )
    }

    private func sendFileAndClose(_ response: RemoteHTTPResponse, fileURL: URL) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            let fallback = RemoteHTTPResponse.text("Not Found", status: 404).serialized()
            connection.send(
                content: fallback,
                contentContext: .finalMessage,
                isComplete: true,
                completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if error != nil {
                        self.abortAndClose()
                    } else {
                        self.awaitPeerCloseThenCancel()
                    }
                }
            )
            return
        }
        let head = response.serializedHead()
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard let self else { try? handle.close(); return }
            if error != nil {
                try? handle.close()
                self.abortAndClose()
                return
            }
            self.pumpFile(handle: handle)
        })
    }

    private func pumpFile(handle: FileHandle) {
        let chunk: Data
        do {
            chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            server?.connectionDidClose(self)
            return
        }
        if chunk.isEmpty {
            try? handle.close()
            connection.send(
                content: nil,
                contentContext: .finalMessage,
                isComplete: true,
                completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if error != nil {
                        self.abortAndClose()
                    } else {
                        self.awaitPeerCloseThenCancel()
                    }
                }
            )
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { try? handle.close(); return }
            if error != nil {
                try? handle.close()
                self.abortAndClose()
                return
            }
            self.pumpFile(handle: handle)
        })
    }

    /// 写端已通过 `.finalMessage` 发出 FIN 后，等对端读完响应主动关连接再 cancel。
    ///
    /// 不能在 send 的 `.contentProcessed` 回调里立刻 `connection.cancel()`：
    /// `NWConnection.cancel()` 是 best-effort 的硬关闭，会丢掉内核/协议栈里还没
    /// 发出去的尾部数据。43MB 的 APK 在 Wi-Fi 限速下载时实测偶发缺 80KB 左右，
    /// 手机 OkHttp 侧报的就是 `unexpected end of stream`。
    /// 对端 5 秒内不关连接时用定时器兜底 cancel，避免连接泄漏。
    private func awaitPeerCloseThenCancel() {
        if peerClosed {
            abortAndClose()
            return
        }
        awaitingPeerClose = true
        let work = DispatchWorkItem { [weak self] in
            self?.abortAndClose()
        }
        closeTimer = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func abortAndClose() {
        closeTimer?.cancel()
        closeTimer = nil
        awaitingPeerClose = false
        connection.cancel()
        server?.connectionDidClose(self)
    }

    private func closeTransport() {
        if awaitingPeerClose {
            // 对端读完响应后关了连接，这时再 cancel 是安全的。
            abortAndClose()
            return
        }
        // state == .closed 表示响应还在发送中，交给 send 回调收尾（成功→等对端关闭，
        // 失败→abortAndClose），这里不能提前取消或把 handler 摘掉。
        guard state != .closed else {
            peerClosed = true
            return
        }
        state = .closed
        ws?.transportClosed()
        connection.cancel()
        server?.connectionDidClose(self)
    }
}