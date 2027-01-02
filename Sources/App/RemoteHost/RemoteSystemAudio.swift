import Foundation

/// 被控端系统输出静音控制：通过 osascript 读写 macOS 当前的输出静音状态。
/// 只做静音/取消静音，不涉及音量数值；用于控制端「被控端静音运行」策略与声音快捷开关。
enum RemoteSystemAudio {
    private static let queue = DispatchQueue(label: "com.snipright.remote.systemAudio")

    /// 读取当前输出是否静音；读取失败按未静音处理。
    static func isMuted() -> Bool {
        var result = false
        queue.sync {
            let value = runAppleScript("output muted of (get volume settings)")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            result = value == "true"
        }
        return result
    }

    /// 设置输出静音状态；成功返回 true。
    @discardableResult
    static func setMuted(_ muted: Bool) -> Bool {
        var ok = false
        queue.sync {
            ok = runAppleScript("set volume output muted \(muted ? "true" : "false")") != nil
        }
        return ok
    }

    private static func runAppleScript(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
