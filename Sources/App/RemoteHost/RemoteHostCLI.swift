import Foundation
import AppKit

/// `SnipHelper host <start|stop|status|url|open>` 命令行入口。
/// 与正在运行的 SnipHelper（菜单栏 App）通过 DistributedNotificationCenter 通信，状态来自
/// ~/Library/Application Support/SnipRight/RemoteHost/state.json。
enum RemoteHostCLI {
    static func run(_ args: [String]) {
        let command = (args.first ?? "status").lowercased()
        switch command {
        case "start":
            start()
        case "stop":
            stop()
        case "status":
            printStatus()
        case "url", "urls":
            printURLs()
        case "open":
            openSettings()
        case "authorize":
            postControl("authorize")
        case "authorize-screen":
            postControl("authorize-screen")
        case "help", "--help", "-h":
            printHelp()
        default:
            fputs("未知命令：\(command)\n", stderr)
            printHelp()
            exit(2)
        }
    }

    // MARK: - 命令

    private static func start() {
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.snipright.app")
        if runningApps.isEmpty {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.arguments = ["--remote-start"]
            let semaphore = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 4)
        } else {
            postControl("start")
        }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let state = readState(), (state["running"] as? Bool) == true {
                print("被控端已启动。")
                printState(state)
                return
            }
            usleep(200_000)
        }
        if let state = readState(), let error = state["lastError"] as? String, !error.isEmpty {
            fputs("启动失败：\(error)\n", stderr)
        } else {
            fputs("已发送启动请求，但被控端尚未就绪。请打开 SnipHelper「偏好设置 → 远程控制」查看状态。\n", stderr)
        }
        exit(1)
    }

    private static func stop() {
        postControl("stop")
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            if let state = readState() {
                if (state["running"] as? Bool) != true { break }
            } else {
                break
            }
            usleep(150_000)
        }
        print("已停止被控端服务。")
    }

    private static func printStatus() {
        guard let state = readState() else {
            print("被控端未运行（尚未启动过，或状态文件不存在）。")
            print("启动：SnipHelper host start")
            return
        }
        let updatedAt = (state["updatedAt"] as? Double) ?? 0
        let age = Date().timeIntervalSince1970 - updatedAt
        let running = (state["running"] as? Bool) == true
        if running && age > 15 {
            print("被控端状态：状态文件已过期（\(Int(age)) 秒未更新），App 可能已退出。")
            return
        }
        printState(state)
    }

    private static func printURLs() {
        guard let state = readState(), let urls = state["urls"] as? [[String: Any]], !urls.isEmpty else {
            print("被控端未运行或暂无可用地址。")
            exit(1)
        }
        for item in urls {
            if let url = item["url"] as? String { print(url) }
        }
    }

    private static func openSettings() {
        if let url = URL(string: "snipright://remote") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func printState(_ state: [String: Any]) {
        let running = (state["running"] as? Bool) == true
        let clients = (state["clientCount"] as? Int) ?? 0
        let port = (state["port"] as? Int) ?? 0
        let hostName = (state["hostName"] as? String) ?? ""
        print("状态：\(running ? "运行中" : "已停止")" + (running ? "（已连接 \(clients) 台控制端）" : ""))
        if !hostName.isEmpty { print("主机：\(hostName)") }
        print("端口：\(port)")
        let screen = (state["screenRecordingGranted"] as? Bool) == true
        let ax = (state["accessibilityGranted"] as? Bool) == true
        print("屏幕录制权限：\(screen ? "已授权" : "未授权")")
        print("辅助功能权限：\(ax ? "已授权" : "未授权")")
        if running {
            let width = (state["width"] as? Int) ?? 0
            let height = (state["height"] as? Int) ?? 0
            let fps = (state["fps"] as? Double) ?? 0
            let kbps = (state["kbps"] as? Double) ?? 0
            let codec = (state["codec"] as? String) ?? "-"
            print("视频：\(codec.uppercased()) \(width)×\(height) · \(Int(fps)) fps · \(Int(kbps / 1000)) Mbps")
            if let urls = state["urls"] as? [[String: Any]] {
                print("连接地址（浏览器打开 / 扫码）：")
                for item in urls {
                    if let label = item["label"] as? String, let url = item["url"] as? String {
                        print("  · \(label)：\(url)")
                    }
                }
            }
            let allowTerminal = (state["allowTerminal"] as? Bool) ?? true
            let termSessions = (state["terminalSessions"] as? [[String: Any]]) ?? []
            if allowTerminal {
                print("远程终端：已允许（会话 \(termSessions.count)/\(RemoteTerminalManager.maxSessions)）")
                for s in termSessions {
                    let sid = (s["sid"] as? Int) ?? 0
                    let name = (s["name"] as? String) ?? ""
                    let alive = (s["alive"] as? Bool) == true
                    let cols = (s["cols"] as? Int) ?? 0
                    let rows = (s["rows"] as? Int) ?? 0
                    print("  · #\(sid) \(name) \(alive ? "运行中" : "已结束") \(cols)×\(rows)")
                }
            } else {
                print("远程终端：已关闭")
            }
        }
        if let error = state["lastError"] as? String, !error.isEmpty {
            print("最近错误：\(error)")
        }
    }

    private static func printHelp() {
        print("""
        SnipHelper 远程控制被控端（SnipRight Remote Host）

        用法：
          SnipHelper host start      开启被控端服务（如 App 未运行会自动以 --remote-start 启动）
          SnipHelper host stop       关闭被控端服务
          SnipHelper host status     查看运行状态、权限、连接数与访问地址
          SnipHelper host url        仅输出访问地址
          SnipHelper host open       打开 SnipHelper「偏好设置 → 远程控制」页面（显示二维码）
          SnipHelper host authorize 弹出「辅助功能（键鼠控制）」授权提示并打开系统设置
          SnipHelper host authorize-screen 弹出「屏幕录制」授权提示并打开系统设置
          SnipHelper term list|new|attach|rename|kill  被控端远程终端会话管理（详见 SnipHelper term help）

        说明：
          · 默认监听 tcp:7443（HTTPS + WebSocket），浏览器打开地址或扫码即可控制；
          · 仅允许回环 / 局域网 / Tailscale 等私有地址访问（可在设置中关闭限制）；
          · 每次开启服务都会生成新的配对令牌，令牌包含在访问地址的 ?t= 参数中。
        """)
    }

    // MARK: - 通信与状态文件

    private static func postControl(_ action: String) {
        DistributedNotificationCenter.default().postNotificationName(
            .remoteHostControlRequest, object: nil, userInfo: ["action": action], deliverImmediately: true)
    }

    private static func readState() -> [String: Any]? {
        guard let data = try? Data(contentsOf: RemoteHostPaths.stateFile),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }
}