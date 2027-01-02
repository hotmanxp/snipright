import SwiftUI
import AppKit

struct TranscodeSettingsView: View {
    @EnvironmentObject var model: ConfigModel
    @ObservedObject private var service = TranscodeServiceManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(
                title: "转码服务（视频插帧）",
                subtitle: "由 ZaiHelper 启动并托管 VT-FRC 硬件补帧控制台（vt-ui），手机或浏览器打开即可提交补帧 / 转码任务"
            )

            statusSection
            configSection
            usageSection
        }
    }

    // MARK: - 服务状态

    private var statusSection: some View {
        SettingsSection(
            title: "服务状态",
            footer: "默认开启：ZaiHelper 启动时自动拉起 \(scriptPath)（端口 \(model.config.transcode.port)），退出时一并停止；修改端口或目录会自动重启服务。"
        ) {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("随 ZaiHelper 启动", isOn: Binding(
                    get: { model.config.transcode.enabled },
                    set: { value in model.mutate { $0.transcode.enabled = value } }
                ))
                .toggleStyle(.switch)
            }

            if service.isRunning {
                VStack(alignment: .leading, spacing: 4) {
                    urlRow(label: "本机", url: "http://127.0.0.1:\(service.activePort)/")
                    ForEach(Array(service.localURLs.enumerated()), id: \.offset) { _, url in
                        urlRow(label: "局域网", url: url)
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    if let url = service.localConsoleURL ?? URL(string: "http://127.0.0.1:\(model.config.transcode.port)/") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("打开控制台", systemImage: "play.rectangle")
                }
                .disabled(!service.isRunning)

                Button {
                    service.retry()
                } label: {
                    Label("重启服务", systemImage: "arrow.clockwise")
                }

                Button {
                    let url = service.logFileURL
                    if FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        NSWorkspace.shared.open(url.deletingLastPathComponent())
                    }
                } label: {
                    Label("查看日志", systemImage: "doc.text.magnifyingglass")
                }

                Spacer()
            }
        }
    }

    private func urlRow(label: String, url: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(url)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private var statusColor: Color {
        switch service.state {
        case .running: return .green
        case .starting: return .orange
        case .failed: return .red
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }

    private var statusTitle: String {
        switch service.state {
        case .running(let port, _, let external):
            return external ? "运行中（端口 \(port)，外部已启动）" : "运行中（端口 \(port)）"
        case .starting:
            return "正在启动…"
        case .failed:
            return "未能启动"
        case .stopped:
            return model.config.transcode.enabled ? "正在停止…" : "服务未开启"
        }
    }

    private var statusDetail: String {
        switch service.state {
        case .running(let port, let pid, let external):
            var parts = ["VT-FRC 视频插帧控制台正在端口 \(port) 上监听"]
            if let pid { parts.append("PID \(pid)") }
            if external { parts.append("当前实例不是由 ZaiHelper 拉起，退出时不会停止它") }
            return parts.joined(separator: " · ")
        case .starting:
            return "正在拉起 serve.py…"
        case .failed(let message):
            return message
        case .stopped:
            return "打开开关后，ZaiHelper 启动时会自动拉起转码服务"
        }
    }

    // MARK: - 服务配置

    private var configSection: some View {
        SettingsSection(
            title: "服务配置",
            footer: "服务脚本为目录下的 serve.py，默认目录 ~/soft/vt-ui，默认端口 8780；保存后自动生效。"
        ) {
            HStack(spacing: 8) {
                Text("服务端口")
                    .frame(width: 92, alignment: .leading)
                TextField("端口", value: Binding(
                    get: { model.config.transcode.port },
                    set: { value in model.mutate { $0.transcode.port = min(65535, max(1024, value)) } }),
                    format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 84)
                Text("1024–65535，默认 8780（局域网 PIN 码即端口号）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("服务目录")
                    .frame(width: 92, alignment: .leading)
                TextField("~/soft/vt-ui", text: $model.config.transcode.directory)
                    .textFieldStyle(.roundedBorder)
                Button("选择…") {
                    if let url = Dialogs.chooseDirectory(title: "选择 vt-ui 所在目录（内含 serve.py）") {
                        model.mutate { $0.transcode.directory = url.path }
                    }
                }
                Button("打开") {
                    let expanded = (model.config.transcode.directory as NSString).expandingTildeInPath
                    NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                }
            }
            Text("脚本路径：\(scriptPath)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var scriptPath: String {
        let expanded = (model.config.transcode.directory as NSString).expandingTildeInPath
        let dir = expanded.isEmpty ? (NSHomeDirectory() as NSString).appendingPathComponent("soft/vt-ui") : expanded
        return (dir as NSString).appendingPathComponent("serve.py")
    }

    // MARK: - 使用说明

    private var usageSection: some View {
        SettingsSection(title: "如何在手机上打开") {
            tip("lan-agent：在「远程服务」页把视频插帧控制台的地址改为本机局域网 IP + 端口（例如 http://192.168.x.x:8780/）；本机 IP 可在上方「局域网」地址里查看。")
            tip("浏览器 / 其他设备：直接访问上方局域网地址；手机首次访问需输入 PIN 码（即端口号，默认 8780），本机 127.0.0.1 访问免校验。")
            tip("服务输出日志保存在 \(service.logFileURL.path)，异常退出会自动重启（最多 3 次）。")
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.green)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
