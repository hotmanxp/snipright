import AppKit
import CuaNative

/// ZaiHelper 单一可执行文件入口：
/// - `--serve` / `--ensure-shared`：作为 DSH Computer Use 原生 helper 运行（CuaNative）；
/// - `host <start|stop|status|url|open>`：远程控制被控端命令行（见 RemoteHostCLI）；
/// - `term <list|new|attach|rename|kill>`：被控端远程终端会话命令行（见 RemoteTerminalCLI）；
/// - `--help` / `-h` / `help`：打印命令行用法后立即退出（不得落入 AppKit 事件循环）；
/// - `--remote-start`：以菜单栏 App 启动并自动开启远程控制被控端服务；
/// - 其他情况：运行 SnipRight 原有的菜单栏截图 / 右键助手应用。
@main enum ZaiHelperMain {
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
        if arguments.count > 1 {
            let flag = arguments[1].lowercased()
            if flag == "--help" || flag == "-h" || flag == "help" {
                printUsage()
                return
            }
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    /// 顶层 `--help` 必须纯命令行输出并退出；否则会启动第二个菜单栏 App 进程，
    /// 让调用方（如 `ZaiHelper --help | head`）一直挂起不返回。
    private static func printUsage() {
        print("""
        ZaiHelper — 截图/右键助手 + 远程控制被控端 + DSH Computer Use 原生 helper

        用法：
          ZaiHelper [--remote-start]           启动菜单栏 App
          ZaiHelper --help | -h | help         显示本帮助并退出
          ZaiHelper host <子命令>              远程控制被控端（详见 ZaiHelper host --help）
              start | stop | status | url | open | authorize | authorize-screen
          ZaiHelper term <子命令>              远程终端会话（详见 ZaiHelper term --help）
              list | new | attach | rename | kill
          ZaiHelper --serve                    DSH Computer Use 原生 helper（stdio/socket 服务）
          ZaiHelper --ensure-shared            确保共享 helper 实例运行
        """)
    }
}
