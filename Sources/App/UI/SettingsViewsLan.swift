import SwiftUI
import AppKit

struct LanShareSettingsView: View {
    @EnvironmentObject var model: ConfigModel
    @ObservedObject private var lan = LanShareManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsPageTitle(title: "局域网传输",
                              subtitle: "在局域网内共享文件、手机扫码用浏览器互传，或在多台 Mac 之间直接发送文件")

            SettingsSection(title: "共享服务",
                            footer: "开启后，同一 Wi-Fi 下的手机或电脑可以在浏览器打开服务地址下载共享文件、上传文件；首次开启时 macOS 可能询问是否允许 SnipHelper 接受传入网络连接，请点「允许」。") {
                Toggle("开启局域网文件共享与传输服务", isOn: $model.config.lanShare.enabled)
                HStack(spacing: 8) {
                    Text("设备名称")
                        .frame(width: 92, alignment: .leading)
                    TextField("留空使用电脑名称（\(LanShareUtils.defaultDeviceName())）",
                              text: $model.config.lanShare.deviceName)
                        .textFieldStyle(.roundedBorder)
                }
                HStack(spacing: 8) {
                    Text("服务端口")
                        .frame(width: 92, alignment: .leading)
                    TextField("端口", value: Binding(
                        get: { model.config.lanShare.port },
                        set: { model.config.lanShare.port = min(65535, max(1024, $0)) }),
                        format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                    Text("1024–65535，默认 39271")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        LanShareWindowController.shared.show()
                    } label: {
                        Label("打开传输窗口…", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                HStack(spacing: 9) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).font(.system(size: 13, weight: .medium))
                        Text(statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if case .running = lan.state, let url = lan.primaryWebURL {
                        Text(url)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            SettingsSection(title: "接收文件") {
                HStack(spacing: 8) {
                    Text("保存到")
                        .frame(width: 92, alignment: .leading)
                    TextField("接收文件夹", text: $model.config.lanShare.receiveFolder)
                        .textFieldStyle(.roundedBorder)
                    Button("选择…") {
                        if let url = Dialogs.chooseDirectory(title: "选择接收文件的保存文件夹") {
                            model.config.lanShare.receiveFolder = url.path
                        }
                    }
                    Button("打开") {
                        lan.openReceiveFolder()
                    }
                }
                Toggle("允许局域网设备向我发送文件（网页上传 / 其他 SnipRight 设备发送）",
                       isOn: $model.config.lanShare.allowUpload)
                Toggle("自动接收文件（关闭后每次接收前都会询问是否接收）",
                       isOn: $model.config.lanShare.autoAccept)
                    .disabled(!model.config.lanShare.allowUpload)
            }

            SettingsSection(title: "如何使用") {
                tip("手机扫码：开启服务后打开「局域网传输」窗口，用手机相机 / 微信扫描二维码（或手动输入窗口中的地址），即可在手机浏览器里下载共享文件、上传文件给这台 Mac。")
                tip("共享文件：在窗口中添加或拖入文件 / 文件夹；也可以在访达右键文件 →「局域网传输」→「共享所选文件」。列表按最近修改时间倒序（最新的在最上面），文件增删改实时刷新。")
                tip("自动同步：在窗口中点「自动同步文件夹…」选一个目录，里面的文件会逐个列入共享列表并持续同步（新增、修改、删除自动反映），不用重启或重新添加。")
                tip("设备互传：同一局域网内同样开启服务的 SnipRight 设备会自动出现在「附近设备」，可通过右键菜单「发送所选文件到设备…」或在窗口中一键发送，文件夹会自动压缩为 ZIP。")
                tip("仅建议在信任的局域网（家庭 / 个人 Wi-Fi）中使用；共享期间同一网络内的任何人都可以访问共享内容。")
            }
        }
    }

    private var statusColor: Color {
        switch lan.state {
        case .running: return .green
        case .starting: return .orange
        case .failed: return .red
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }

    private var statusTitle: String {
        switch lan.state {
        case .running: return "服务运行中，手机可扫码访问"
        case .starting: return "正在启动服务…"
        case .failed: return "服务未能启动"
        case .stopped: return model.config.lanShare.enabled ? "正在停止…" : "服务未开启"
        }
    }

    private var statusDetail: String {
        switch lan.state {
        case .running(let port, let name):
            return "设备「\(name)」正在端口 \(port) 上提供共享，并在局域网内广播"
        case .starting:
            return "正在监听端口并广播服务…"
        case .failed(let message):
            return message
        case .stopped:
            return "打开上方开关后，同一 Wi-Fi 下的设备即可通过浏览器或 SnipRight 访问这台 Mac"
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