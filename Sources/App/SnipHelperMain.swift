import AppKit
import CuaNative

/// SnipHelper 单一可执行文件入口：
/// - `--serve` / `--ensure-shared`：作为 DSH Computer Use 原生 helper 运行（CuaNative）；
/// - 其他情况：运行 SnipRight 原有的菜单栏截图 / 右键助手应用。
@main enum SnipHelperMain {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "--serve" || arguments[1] == "--ensure-shared" {
            CuaNativeMain.run()
            exit(0)
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}
