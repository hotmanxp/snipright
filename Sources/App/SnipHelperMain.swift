import AppKit
import CuaNative

/// SnipHelper 单一可执行文件入口：
/// - `--serve` / `--ensure-shared`：作为 DSH Computer Use 原生 helper 运行（CuaNative）；
/// - `host <start|stop|status|url|open>`：远程控制被控端命令行（见 RemoteHostCLI）；
/// - `--remote-start`：以菜单栏 App 启动并自动开启远程控制被控端服务；
/// - 其他情况：运行 SnipRight 原有的菜单栏截图 / 右键助手应用。
@main enum SnipHelperMain {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "--serve" || arguments[1] == "--ensure-shared" {
            CuaNativeMain.run()
            exit(0)
        }
        if arguments.count > 1, arguments[1] == "host" || arguments[1] == "remote" {
            RemoteHostCLI.run(Array(arguments.dropFirst(2)))
            return
        }
        if arguments.count > 1, arguments[1] == "term" {
            RemoteTerminalCLI.run(Array(arguments.dropFirst(2)))
            return
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}
