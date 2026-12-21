import Foundation
import Network

struct LanShareBrowserResult {
    let serviceName: String
    let deviceID: String
    let host: String?
    let port: UInt16?
}

/// 通过 Bonjour（_snipshare._tcp）发现同一局域网内的其他 SnipRight 设备，
/// 并解析出可直连的 IP + 端口。
final class LanShareBrowser {
    private let queue = DispatchQueue(label: "com.snipright.lanshare.browser", qos: .userInitiated)
    private var browser: NWBrowser?
    private var latest: [String: (endpoint: NWEndpoint, deviceID: String)] = [:]
    private var resolved: [String: (host: String, port: UInt16)] = [:]
    private var probes: [String: NWConnection] = [:]
    private var failed: Set<String> = []

    /// 结果列表变化（主线程回调）
    var onResults: (([LanShareBrowserResult]) -> Void)?
    /// 浏览状态错误，nil 表示正常（主线程回调）
    var onError: ((String?) -> Void)?

    func start() {
        queue.async { [weak self] in self?._start() }
    }

    func stop() {
        queue.async { [weak self] in self?._stop() }
    }

    private func _start() {
        guard browser == nil else { return }
        let params = NWParameters.tcp
        let newBrowser = NWBrowser(for: .bonjourWithTXTRecord(type: LanShareUtils.serviceType, domain: nil),
                                   using: params)
        newBrowser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.emitError(nil)
            case .waiting(let error):
                self?.emitError(LanShareUtils.friendlyError(error))
            case .failed(let error):
                self?.emitError(LanShareUtils.friendlyError(error))
            default:
                break
            }
        }
        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleChanges(results)
        }
        browser = newBrowser
        newBrowser.start(queue: queue)
    }

    private func _stop() {
        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
        browser = nil
        for (_, conn) in probes {
            conn.stateUpdateHandler = nil
            conn.cancel()
        }
        probes.removeAll()
        latest.removeAll()
        resolved.removeAll()
        failed.removeAll()
        emitError(nil)
        emit()
    }

    private func handleChanges(_ results: Set<NWBrowser.Result>) {
        var updated: [String: (endpoint: NWEndpoint, deviceID: String)] = [:]
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            var deviceID = ""
            if case let .bonjour(txt) = result.metadata, let id = txt["id"] {
                deviceID = id
            }
            if let existing = updated[name], !existing.deviceID.isEmpty { continue }
            updated[name] = (result.endpoint, deviceID)
        }
        latest = updated
        for name in resolved.keys where updated[name] == nil { resolved.removeValue(forKey: name) }
        for name in failed where updated[name] == nil { failed.remove(name) }
        for (name, info) in updated where resolved[name] == nil && probes[name] == nil && !failed.contains(name) {
            probe(name: name, endpoint: info.endpoint)
        }
        emit()
    }

    /// 与对端服务建立一次探测连接，从当前路径拿到解析后的 hostPort 后立即断开
    private func probe(name: String, endpoint: NWEndpoint) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        probes[name] = conn
        var finished = false
        let finish: (String?, UInt16?) -> Void = { [weak self, weak conn] host, port in
            guard let self, let conn else { return }
            self.queue.async {
                guard !finished, self.probes[name] === conn else { return }
                finished = true
                self.probes.removeValue(forKey: name)
                conn.stateUpdateHandler = nil
                conn.cancel()
                if let host, let port {
                    self.resolved[name] = (host, port)
                    self.failed.remove(name)
                } else {
                    self.failed.insert(name)
                    self.scheduleRetry(name: name)
                }
                self.emit()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case let .hostPort(host, port)? = conn.currentPath?.remoteEndpoint {
                    finish(LanShareUtils.hostString(host), port.rawValue)
                } else {
                    finish(nil, nil)
                }
            case .failed:
                finish(nil, nil)
            default:
                break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 4) { finish(nil, nil) }
    }

    private func scheduleRetry(name: String) {
        queue.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            guard self.latest[name] != nil, self.resolved[name] == nil, self.probes[name] == nil else { return }
            self.failed.remove(name)
            if let endpoint = self.latest[name]?.endpoint {
                self.probe(name: name, endpoint: endpoint)
            }
        }
    }

    private func emit() {
        let list: [LanShareBrowserResult] = latest.map { name, info in
            let address = resolved[name]
            return LanShareBrowserResult(serviceName: name, deviceID: info.deviceID,
                                         host: address?.host, port: address?.port)
        }
        DispatchQueue.main.async { [weak self] in
            self?.onResults?(list)
        }
    }

    private func emitError(_ message: String?) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(message)
        }
    }
}