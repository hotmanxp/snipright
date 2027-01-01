# SnipRight

一款融合 **Snipaste**（截图 / 标注 / 贴图 / 取色）与 **右键助手 / MouseBoost Pro**（访达右键菜单增强）的原生 macOS 效率应用。

- 原生 Swift（AppKit + SwiftUI），无第三方依赖
- 主 App（菜单栏常驻）+ 访达扩展（Finder Sync）双 target
- 版本 1.0.0 · Bundle ID `com.snipright.app` · 最低 macOS 14.0

## 功能一览

### 一、SnipRight 截图与贴图（对标 Snipaste 2.10.8）

| 功能 | 说明 |
| --- | --- |
| 区域截图 | 全局快捷键默认 `F1`，多显示器支持，拖动框选任意区域 |
| 窗口截图 | 鼠标悬停高亮窗口边界，单击直接选中窗口 |
| 放大镜 | 框选时显示放大镜、像素颜色（HEX / RGB）与像素坐标，可调倍数 2–16x |
| 尺寸提示 | 选区旁实时显示尺寸，方向键 1px 微调（Shift 10px） |
| 标注工具 | 矩形、椭圆、箭头、直线、画笔、荧光笔、文字、马赛克、高斯模糊 |
| 标注样式 | 10 种颜色、3 档线宽、撤销 / 重做（⌘Z / ⇧⌘Z）、工具快捷键 `v r o a l p h t m b` |
| 输出 | 确认（Enter / 双击）：复制到剪贴板或保存文件；`⌘C` 复制、`⌘S` 保存、`⌘T` 直接贴图 |
| 贴图窗口 | 置顶浮动窗口：拖动移动、滚轮 / 捏合缩放、⌥+滚轮调透明度、右键菜单（旋转 / 翻转 / 鼠标穿透 / 关闭）、双击关闭、Esc 关闭、方向键微调 |
| 剪贴板贴图 | 默认快捷键 `F3`，把剪贴板中的图片贴到屏幕上 |
| 截图历史 | 最近 50 条（可调），支持预览、复制、保存、贴图、删除、清空 |
| 颜色拾取 | 默认快捷键 `⌥⌘C`，全屏放大镜取色，单击复制、`Tab` 切换 HEX / RGB / HSL、Esc / 右键取消 |
| 保存规则 | 默认保存目录 `~/Desktop/snapshot`，文件名 `Snip_yyyy-MM-dd_HH-mm-ss.png`，支持 PNG / JPG |

### 二、右键助手（对标 MouseBoost Pro 3.8.5）

**入口**：访达右键菜单（Finder 扩展）、菜单栏图标菜单、全局快速菜单（默认 `⌥⌘M`，在鼠标位置弹出）。

- **偏好设置…**（访达右键菜单首项，与鼠标右键助手一致）
- **新建文件**：txt / md / rtf / html / xml / json / js / py / sh / css / docx / xlsx / pptx / .gitignore 共 14 种模板（支持自定义模板，重名自动追加序号）
- **常用目录**：桌面、文稿、下载、代码（`~/code`）、应用程序，支持展开子文件夹与自定义
- **常用 APP**：用指定应用打开选中项（自动探测本机已安装的 VS Code、Zed、终端、iTerm、Ghostty、Safari、Chrome、文本编辑、计算器等）
- **常用脚本**：Shell / AppleScript，占位符 `@rfpath`（路径）`@rfpos`（所在目录）`@rfname`（去扩展名文件名）`@rfnam`（文件名）`@rfext`（扩展名）`@rftocommonpath`（相对常用目录路径），内置 4 个示例脚本
- **进入编辑器**：进入 Sublime Text / 进入 Zed / 进入 Visual Studio Code（打开所选目录或文件所在目录）
- **文件(夹)图标**：为文件 / 文件夹设置图标（自动转 icns）、还原图标
- **颜色拾取**
- **进入终端 / 进入 iTerm2 / 进入 Ghostty**
- **拷贝路径**：复制 POSIX 路径到剪贴板
- **复制文件(夹)名**：复制文件 / 文件夹名称
- **隐藏全部文件 / 取消隐藏文件**：在访达中隐藏或显示选中项
- **更多工具**（子菜单）：复制到… / 移动到…、嵌入文件夹 / 取消嵌入文件夹、压缩为 ZIP、解压、文件哈希（MD5 / SHA1 / SHA256 / SHA512）、显示简介（自绘信息面板）、图片转格式（PNG / JPG / HEIC / TIFF / BMP / GIF / WebP）、设为桌面壁纸、彻底删除（移到废纸篓 / 直接删除）、锁定 / 解锁、显示 / 隐藏系统隐藏文件、在访达中显示
- **选择文件(夹)…**：弹出文件选择框后对其执行后续右键操作（菜单栏与快速菜单入口）
- **退出**

所有菜单项均可在「偏好设置 → 右键菜单」中开关与调整顺序。

### 三、局域网文件共享与传输（手机扫码互传）

**入口**：访达右键菜单 / 菜单栏菜单 →「局域网传输」子菜单（共享所选文件、发送所选文件到设备、打开局域网传输…）、`snipright://lanshare`，或偏好设置 →「局域网传输」。

| 功能 | 说明 |
| --- | --- |
| 网页共享 | 开启后在本机启动 HTTP 服务，同一 Wi-Fi 下的手机 / 电脑用浏览器即可访问共享页面，在线下载共享的文件与文件夹（文件夹自动打包为 ZIP） |
| 手机扫码打开 | 传输窗口的「共享服务」卡片显示二维码，手机相机 / 微信扫一扫即打开共享网页（无需输入网址） |
| 手机上传到 Mac | 网页支持选择文件或直接拖拽上传，可设置「自动接收」或每次弹窗确认，文件保存到接收目录（默认 `~/Downloads/SnipRight 接收`，重名自动加序号），并自动加入「共享的文件」列表（网页同步可见、可再下载） |
| 共享文件列表 | 拖放文件 / 文件夹到窗口，或在访达右键「共享所选文件」；支持移除、清空、在访达中显示；列表持久化，重启 App 后仍保留。**统一按修改时间倒序排列（最近修改 / 创建的在最上面）**，每项显示大小与修改时间 |
| 自动同步文件夹 | 在传输窗口点「自动同步文件夹…」选一个目录（配置项 `lanShare.autoSyncFolders`），里面的顶层文件会逐个列入共享列表并持续同步：新增、修改、删除由文件系统监听（kqueue vnode，250ms 防抖）+ 4 秒定时兜底自动刷新，不用重启 App 或重新添加；列表、`/api/items` 与手机网页实时一致 |
| 附近设备互传 | 通过 Bonjour（`_snipshare._tcp`）自动发现同网段运行 SnipRight 的 Mac，可把文件 / 文件夹（自动压缩为 ZIP）点对点发送给对方，对方自动接收或确认 |
| 传输记录 | 显示发送 / 接收 / 分享下载记录、进度与结果，可打开接收文件夹、清空已结束记录 |
| 安全提示 | 仅在局域网内提供 HTTP 访问，无公网暴露；关闭开关即停止服务与广播 |

相关设置（偏好设置 →「局域网传输」）：开启开关、设备名称（显示给其他设备）、端口（默认 `39271`，1024–65535）、接收文件夹、允许局域网设备发送文件、自动接收文件。

### 四、远程控制被控端（对标 TailRemote）

**入口**：偏好设置 → 远程控制（状态栏菜单「远程控制：已开启 / 已关闭」「远程控制二维码与地址…」），或命令行 `SnipHelper host <start|stop|status|url|open|authorize|authorize-screen>`。

- **原生被控端**：ScreenCaptureKit 采集屏幕 + VideoToolbox 硬件编码（H.264 High 默认 / HEVC 可选），不依赖 WebRTC、Electron 或中转服务器
- **浏览器免装控制端**：`https://<主机>:7443/?t=<令牌>`，内嵌单文件页面（WebSocket + WebCodecs `VideoDecoder` 硬件解码、指针 / 触控 / 滚轮 / 键盘 / 中文输入法、全屏、画质与码率模式切换）
- **扫码 / 令牌配对**：每次启动随机生成 24 字节配对令牌（32 字符 base64url），设置页显示二维码与局域网 / 回环 / Tailscale 地址，一键复制或刷新令牌（刷新后旧客户端立即失效）；**后门令牌**：允许直接用端口号字符串作为令牌（如 `https://<主机>:7443/?t=7443`），重启换令牌后仍可免扫码连接（仍受私有网络访问限制）
- **键鼠控制**：CGEvent 注入鼠标移动 / 点击 / 拖拽 / 滚轮、US 键位与 Unicode 文本、修饰键组合，可在设置中关闭注入（仅观看）；被控端未授予「辅助功能」权限时，控制端页面会显示未授权提示与「在 Mac 上授权」按钮
- **手机竖屏适配**：控制端页面按 `visualViewport` 显式计算画布尺寸，竖屏 / 横屏、旋转屏幕和浏览器工具栏变化都会自动等比缩放，画面始终居中完整显示
- **剪贴板与文件**：控制端可写入被控端剪贴板；拖拽文件到页面即可上传到被控端的「下载」或「桌面」（重名自动追加序号，分片二进制协议）
- **锁屏状态与远程解锁**：`hello` 与 `pong` 携带 `locked`（`CGSessionCopyCurrentDictionary()[CGSSessionScreenIsLocked]`）；控制端可发 `{"type":"unlock","password":"…"}`：被控端仅在真实锁屏 + 已授权辅助功能时，必要时先用用户活动断言唤醒休眠显示器并等待锁屏认证 UI 就绪 → 清空锁屏密码框（退格 40 次）→ Unicode 注入密码 → 仅 keyDown 携带 Unicode `"\r"` 提交（锁屏忽略虚拟键码 36 回车；避免 keyUp 二次提交导致空密码失败）→ 6 秒内轮询锁屏状态后回 `{"type":"unlock-result","ok":…,"locked":…,"reason":"unlocked|failed|already-unlocked|permission|empty-password|throttled"}`，单会话 6 秒冷却
- **多显示器与自适应**：设置页或控制端选择显示器；无客户端 2.5 秒后自动停止采集，新客户端连接时恢复并强制关键帧；队列积压时丢帧并请求关键帧。监听显示器参数变化 / 唤醒通知重新枚举显示器：SCDisplay ID 变化（如休眠重连后 25 → 28）时自动切到当前主显示器并重启采集，注入坐标也按实际采集显示器换算（失效 ID 回退主显示器）；坐标映射四周内缩 5pt，避免远程滑块落到屏幕角落误触「触发角 → 使显示器睡眠」（否则会黑屏断流并重新锁屏）。有控制端在线期间持有 PreventUserIdleDisplaySleep 断言并每 15 秒声明用户活动（锁屏状态下 loginwindow 的空闲计时不受普通断言约束，实测会被 requestDisplayIdle 关显示器；定期声明既重置计时也能唤醒休眠显示器）；采集被系统停止时自动重试恢复
- **安全边界**：默认只接受回环 / 局域网 / Tailscale（100.64.0.0/10）等私有地址，非私有 IP 返回 403 / 关闭码 4403；必须携带配对令牌（无效令牌返回 4401）；TLS 使用自签证书（`~/Library/Application Support/SnipRight/RemoteHost/`，SAN 自动包含本机主机名 / IP / Tailscale 地址），证书私钥仅保存在进程内存，不写钥匙串；`allowPublicAccess` 默认关闭
- **权限要求**：屏幕录制（采集画面）+ 辅助功能（键鼠注入）。设置页点「去授权」会触发系统授权提示并打开系统设置；若辅助功能列表里没有 SnipHelper，点列表下方「+」添加 `/Applications/SnipHelper.app` 并打开开关。ad-hoc 签名绑定二进制哈希，每次重新编译安装后都需要重新授权；授权后无需重启，设置页与控制端会自动刷新状态
- **设置项**：监听端口（默认 7443）、编码器（H.264 / HEVC）、帧率上限（30 / 60 / 120）、分辨率上限（1280 / 1920 / 2560 / 3840）、是否绘制指针、默认码率模式（Maxxing / Data Saver）、是否允许键鼠注入、是否允许写剪贴板、是否允许公网访问；运行中修改端口 / 编码 / 帧率等会自动重启服务或采集
- **命令行**（`SnipHelper host …`）：
  - `start`：启动被控端（App 未运行时以 `--remote-start` 拉起源于后台）
  - `status`：查看运行状态、权限、实时码率与连接地址
  - `url`：逐行输出可用于浏览器打开的地址
  - `stop`：停止被控端服务（App 继续常驻菜单栏）
  - `open`：打开偏好设置的「远程控制」分页
  - `authorize` / `authorize-screen`：弹出辅助功能 / 屏幕录制的授权提示并打开对应系统设置页
  - 与运行中的 App 通过 DistributedNotificationCenter（`com.snipright.app.remoteHost.control`）通信，状态写入 `~/Library/Application Support/SnipRight/RemoteHost/state.json`

Tailscale 场景：本机运行 Tailscale 后，把对端加入同一 tailnet 并放行 `tcp:7443` 即可用 `https://<设备 DNS 名>:7443/?t=<令牌>` 访问；连接地址会自动出现在二维码旁的「Tailscale」一行（不依赖 `tailscale serve`，也无需打开 Funnel）。首次访问自签证书需在浏览器选择「高级 → 继续访问」，流量仍由 TLS 加密。

## 安装与首次使用

1. 构建（见下文）后执行 `./scripts/install.sh`，或手动：
   ```bash
   cp -R build/SnipHelper.app /Applications/
   /usr/bin/pluginkit -a "/Applications/SnipHelper.app/Contents/PlugIns/SnipRightFinder.appex"
   /usr/bin/pluginkit -e use -i com.snipright.app.finder
   open /Applications/SnipHelper.app
   ```
2. **启用访达扩展**：应用启动后状态栏出现取景框图标。打开「偏好设置 → 通用」，确认「访达右键扩展」显示“已启用”（否则点击「启用 Finder 扩展」/「重启访达」）。也可在「系统设置 → 通用 → 登录项与扩展 → 文件提供程序 / 访达扩展」中勾选 SnipHelper。
3. **屏幕录制权限**：首次按 `F1` 截图或取色时，按系统提示在「系统设置 → 隐私与安全性 → 录屏与系统录音」中打开 SnipHelper 的开关（需触控 ID / 密码确认），然后重新启动 SnipHelper。未授权前应用不会打开空白的截图遮罩。
4. 在访达中右键任意文件、文件夹或空白处即可看到 SnipRight 菜单；按 `⌥⌘M` 可在鼠标位置弹出当前选中项的快捷右键菜单。
5. **本地网络权限**：首次开启「局域网传输」时，macOS 会请求「本地网络」访问权限（用于 Bonjour 广播与接受局域网连接），请点「允许」；若误点拒绝，可在「系统设置 → 隐私与安全性 → 本地网络」中重新打开 SnipHelper 的开关。

## 构建

环境要求：macOS 14.0+，命令行工具（Swift 6），可选 Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

- **推荐：`./scripts/build.sh`**
  直接调用 `swiftc` 编译单一主程序（SnipRight 功能 + CUA helper）与访达扩展、组装 `build/SnipHelper.app` 并 ad-hoc 签名（不需要同意 Xcode 许可协议，也不需要打开 Xcode）。若 `/Applications/Xcode.app` 存在则优先使用其工具链与 SDK，否则回退到 CommandLineTools。
- **Xcode 工程（可选）**：
  ```bash
  xcodegen generate --spec project.yml   # 生成 SnipRight.xcodeproj
  open SnipRight.xcodeproj               # 选择 SnipRight scheme 运行
  ```
  工程配置见 `project.yml`：`SnipRight`（应用，非沙盒）嵌入 `SnipRightFinder`（访达扩展，启用 App Sandbox，`Resources/FinderExt.entitlements`）。

## 单一 App：SnipHelper（SnipRight 功能 + CUA helper）

构建产物是单一 App `build/SnipHelper.app`（`./scripts/install.sh` 安装到 `/Applications/SnipHelper.app`，并移除旧 `/Applications/SnipRight.app`）。它同时包含：

- 原 SnipRight 的截图 / 贴图 / 取色 / 右键助手功能（原 `Sources/App`、`Sources/Shared`），以及内嵌的访达扩展 `Contents/PlugIns/SnipRightFinder.appex`；
- DeepSeek Harness 0.3.0-rc.4 的 Computer Use 原生 helper 源码（`Sources/CuaNative/`，归属与许可证见 `ThirdParty/CuaNative/`），以 `CuaNative` 静态模块并入同一个可执行文件。

入口分发（`Sources/App/SnipHelperMain.swift`）：

- 普通启动：运行 SnipRight 原有菜单栏应用；
- 带 `--serve` / `--ensure-shared` 参数启动：运行 CUA helper（`CuaNativeMain.run()`）；
- 带 `host <start|stop|status|url|open>` 参数：远程控制被控端命令行（`RemoteHostCLI.run`）；
- 带 `--remote-start` 启动：运行菜单栏应用并自动开启远程控制被控端服务。

DSH `cua-macos` provider 的 `helperPath` 指向主可执行文件即可：

```
/Applications/SnipHelper.app/Contents/MacOS/SnipHelper
```

（知伴 / opencc-web 的 `computer-use` 内置 mod 已默认探测该路径，见其 `packages/mods/computer-use/server.cjs`。）

Bundle ID 保持 `com.snipright.app`（访达扩展为 `com.snipright.app.finder`）。`SnipHelper.app` 是独立顶层 `.app`，DSH 直接启动它，不会复制副本到 `~/Library/Application Support/DeepSeek Harness/Computer Use/`。首次使用需在「系统设置 → 隐私与安全性」中为 **SnipHelper** 授予「辅助功能」与「屏幕录制」权限。

## 项目结构

```
snipright/
├── Sources/
│   ├── Shared/                     主 App 与访达扩展共用
│   │   ├── Models.swift            配置模型（AppConfig / MenuConfig / HotkeyConfig …）与默认值
│   │   ├── ConfigStore.swift       配置读写（~/Library/Application Support/SnipRight/config.json）与扩展容器镜像
│   │   ├── Commands.swift          MainCommand 指令枚举与跨进程 CommandTransport
│   │   ├── Utilities.swift         路径 / 脚本占位符 / 图片与颜色工具
│   │   └── MenuBuilder.swift       右键菜单构建器（扩展、状态栏菜单、快速菜单共用）
│   ├── FinderExt/
│   │   └── FinderSync.swift        Finder Sync 扩展：构建访达右键菜单并发送指令
│   ├── App/
│   │   ├── main.swift / AppDelegate.swift   入口、状态栏菜单、热键、URL scheme、指令执行
│   │   ├── HotKeyManager.swift     Carbon 全局热键
│   │   ├── CommandExecutor.swift   所有右键指令的具体实现（含哈希、压缩、图标、壁纸、锁定等）
│   │   ├── Dialogs.swift / Toast.swift     弹窗、输入框、顶部提示
│   │   ├── LanShare/               局域网文件共享与传输
│   │   │   ├── LanShareServer.swift        NWListener 微型 HTTP 服务 + Bonjour 广播（网页、下载、上传接口）
│   │   │   ├── LanShareWebPage.swift       手机 / 桌面浏览器自适应网页（内嵌 HTML / CSS / JS）
│   │   │   ├── LanShareBrowser.swift       NWBrowser 发现附近设备并解析主机与端口
│   │   │   ├── LanShareManager.swift       总控：服务启停、共享列表、接收审批、发送队列、传输记录
│   │   │   ├── LanShareWindow.swift        传输窗口（共享服务、二维码、共享文件、附近设备、传输记录）
│   │   │   └── LanShareUtils.swift         二维码、网络地址、文件名清洗、ZIP 压缩与 UTF-8 标志位修复等
│   │   ├── Capture/
│   │   │   ├── ScreenCapture.swift          ScreenCaptureKit 截图 + 像素 / 窗口采样 + 放大镜绘制
│   │   │   ├── CaptureModels.swift          标注模型与离屏合成（CaptureRenderer / AnnotationRenderer）
│   │   │   ├── CaptureOverlayView.swift     截图遮罩层（选区、标注、工具栏、放大镜）
│   │   │   ├── CaptureSession.swift         截图会话、复制 / 保存
│   │   │   ├── CaptureSelfTest.swift        标注渲染自检（snipright://selftest）
│   │   │   ├── PinWindow.swift              贴图浮动窗口与 PinManager
│   │   │   ├── ColorPickerSession.swift     全屏取色
│   │   │   ├── HistoryStore.swift / HistoryWindow.swift  截图历史
│   │   └── UI/
│   │       ├── ConfigModel.swift            ObservableObject 配置模型
│   │       ├── SettingsWindow.swift         偏好设置窗口（12 个分页）
│   │       ├── SettingsViewsBasic.swift     通用 / 右键菜单 / 新建文件
│   │       ├── SettingsViewsLists.swift     常用目录 / 常用 APP / 脚本 / 编辑器与终端
│   │       ├── SettingsViewsLan.swift       局域网传输设置
│   │       ├── SettingsViewsRemoteHost.swift 远程控制（被控端）设置页
│   │       └── SettingsViewsCapture.swift   截图与贴图 / 快捷键 / 关于
│   │   ├── RemoteHost/
│   │   │   ├── RemoteHostController.swift   被控端状态机、HTTP/WS 路由、会话管理、二维码、state.json
│   │   │   ├── RemoteHTTPServer.swift       NWListener + TLS 自签证书、HTTP 解析、WebSocket 收发队列
│   │   │   ├── RemoteWebSocket.swift        RFC6455 帧解析 / 编码（握手、文本、二进制、ping/pong、close）
│   │   │   ├── RemoteTLSIdentity.swift      自签证书生成（openssl）、SAN 校验、内存导入 SecIdentity
│   │   │   ├── RemoteCaptureEngine.swift    ScreenCaptureKit 采集 + VideoToolbox 编码管线
│   │   │   ├── RemoteVideoEncoder.swift     VTCompressionSession 封装、avcC / hvcC 生成、码率策略
│   │   │   ├── RemoteInputInjector.swift    CGEvent 键鼠注入、剪贴板写入、辅助功能检查
│   │   │   ├── RemoteHostSession.swift      WS 控制消息分发、文件上传状态机
│   │   │   ├── RemoteHostSupport.swift      路径 / 网络接口 / Tailscale IP / 私有地址判定 / 令牌生成
│   │   │   ├── RemoteViewerPage.swift       内嵌浏览器控制端（HTML/CSS/JS，WebCodecs 解码）
│   │   │   └── RemoteHostCLI.swift          `host` 子命令
├── Resources/
│   ├── App-Info.plist / FinderExt-Info.plist
│   ├── FinderExt.entitlements
│   ├── AppIcon.icns
│   └── Templates/                  docx / xlsx / pptx 模板
├── scripts/
│   ├── build.sh / install.sh
│   ├── gen_templates.py            生成 Office 模板
│   └── make_icon.swift             绘制应用图标
├── project.yml                     XcodeGen 工程定义
└── build/SnipHelper.app            构建产物（SnipRight 功能 + CUA helper）
```

## 实现要点

- **扩展 → 主 App 通信**：访达扩展运行在沙盒内，点击菜单时把 `MainCommand` 编码为 JSON 写入扩展容器 `PendingCommands/`，再发送 `DistributedNotificationCenter` 通知 `com.snipright.app.command`；主 App 收到通知或启动时排空队列（同时检查自身数据目录与扩展容器目录）逐条执行。若主 App 未运行，扩展通过 `NSWorkspace.openApplication` 以不激活方式启动它。
- **配置同步**：主 App 每次保存配置都会镜像一份 `config.json` 到访达扩展容器（`~/Library/Containers/com.snipright.app.finder/Data/Library/Application Support/SnipRight/config.json`），扩展每次构建菜单时读取最新配置。
- **截图流程**：有屏幕录制权限时用 `ScreenCaptureKit`（`SCScreenshotManager.captureImage`）逐屏抓取；遮罩窗口为每屏一个无边框 `screenSaverWindow` 级窗口，全部界面（选区、手柄、工具栏、放大镜）在单个 `CaptureOverlayView` 中绘制；确认后 `CaptureRenderer` 按屏幕像素分辨率离屏合成选区与标注。
- **贴图窗口**：`PinWindow`（无边框、置顶、可成为 key window）；鼠标穿透用 `ignoresMouseEvents`；≥3 张贴图时自动降低非活跃贴图透明度。
- **全局热键**：Carbon `RegisterEventHotKey`，默认 F1 截图、F3 贴图剪贴板、⌥⌘C 取色、⌥⌘M 快速右键菜单，可在偏好设置中重新录制。
- **右键菜单顺序**：`MenuConfig.normalize()` 自动把编辑器项插入「常用脚本」后、终端项插入「颜色拾取」后，与右键助手默认顺序一致；用户可上下移动或禁用任意项。
- **局域网 HTTP 服务**：`LanShareServer` 用 Network.framework 的 `NWListener` 实现极简 HTTP/1.1（每连接独立队列，支持并发与 `Expect: 100-continue`）。路由：`GET /` 网页、`/api/info`、`/api/items`、`/download/<id>`（流式下载，文件夹用 `ditto` 打包为临时 ZIP 后下载）、`POST /api/upload` 与 `/api/receive`（裸 body + `Content-Length`，流式写入临时文件，上限 100GB，超限 413、未允许上传 403）。下载响应带 `Content-Disposition` 的 ASCII 回退名与 RFC 5987 `filename*`，中文文件名不乱码。
- **手机网页与二维码**：网页内嵌在 `LanShareWebPage.html`（移动端 viewport、深色模式自适应、下载列表、每项显示大小与修改时间、XHR 上传进度、上传完成后立即刷新列表，另有 4 秒轮询兜底）；二维码用 CoreImage `CIQRCodeGenerator` 现场生成，内容为 `http://<局域网IP>:<端口>/`，扫码即打开网页。`LanShareUtils.localIPv4Addresses` 通过 `getifaddrs` 过滤虚拟网卡并优先 `en*` 地址。
- **附近设备发现**：服务端用 `NWListener.Service(name:type:domain:txtRecord:)` 广播 `_snipshare._tcp`（TXT 含设备 `id` 与版本）；`LanShareBrowser` 用 `NWBrowser(.bonjourWithTXTRecord:)` 发现设备，再对目标发起临时 `NWConnection` 探测，从 `currentPath?.remoteEndpoint` 取主机与端口（去掉 `%en0` 等 zone 后缀），失败 6 秒重试。
- **发送与接收**：发送用 `URLSession.uploadTask(with:fromFile:)` 向对方 `/api/upload` POST（请求超时 600 秒，进度节流 0.12 秒）；文件夹先由 `ditto` 压缩，随后 `LanShareUtils.markZipUTF8` 补写 ZIP 通用标志位 bit 11（ditto 不设置该位，Windows / Android 解压中文名会乱码）。接收端把 body 流式写入临时文件，完成后由 `LanShareManager` 按「自动接收 / 弹窗确认」移动到接收目录（`SharedUtils.uniqueURL` 重名加序号）、自动加入共享列表并返回 `{"ok":true,"saved":"文件名"}`；拒绝返回 403。
- **局域网配置与共享列表持久化**：`LanShareConfig` 存于 `config.json` 的 `lanShare` 字段（`enabled`、`deviceName`、`port`、`receiveFolder`、`allowUpload`、`autoAccept`、`autoSyncFolders`），`LanShareConfig` 使用容错解码（旧配置缺字段回退默认值），`Models.normalize()` 将端口钳制在 1024–65535 并展开 / 去重 `autoSyncFolders`；`AppDelegate.applyConfig` 每次配置变化时按 `on|name|port` 键防抖启停服务。手动共享的路径存于 `UserDefaults` 键 `SnipRightLanSharedPaths`（启动时恢复，磁盘上已删除的自动移出）；首次运行新版时会把接收目录中已收到的文件补入共享列表（仅执行一次，标记 `SnipRightLanReceiveImportDone`）。
- **共享列表动态刷新**：`LanShareManager.refreshSharedFromDisk()` 按磁盘现状重建列表：自动同步文件夹（顶层、忽略隐藏文件）+ 手动条目，刷新 `size` / `modified`，按修改时间倒序（同时间按文件名）排序，被自动同步文件夹覆盖的手动条目自动去重，只在有变化时发布并 `server.updateItems`。监听方式：kqueue `DispatchSource.makeFileSystemObjectSource` 监听每个自动同步文件夹与每个共享项本身（write/extend/attrib/link/rename/delete/revoke，250ms 防抖合并），外加 4 秒 `Timer` 兜底，以及窗口出现 / App 激活时重扫。`LanSharedItem.id` 为路径的 SHA-256 前 8 字节（稳定、刷新不变）；`/api/items` 返回 `id / name / size / dir / mod`（`mod` 为修改时间 Unix 秒）。

## 配置与数据

- 配置：`~/Library/Application Support/SnipRight/config.json`（通用、菜单顺序与开关、模板、常用目录、APP、脚本、编辑器、终端、截图与热键、局域网传输、远程控制）
- 截图历史：`~/Library/Application Support/SnipRight/History/`
- 截图保存目录：默认 `~/Desktop/snapshot/`
- 局域网接收目录：默认 `~/Downloads/SnipRight 接收/`（可在偏好设置中修改）；设备 ID 存于 `UserDefaults` 键 `SnipRightLanDeviceID`
- 远程控制被控端：`~/Library/Application Support/SnipRight/RemoteHost/`（`identity.p12` / `cert.pem` / `key.pem` / `identity.san` / `state.json`，权限 600）

## URL Scheme（自动化 / 快捷指令）

注册了 `snipright://`，可用于脚本与快捷指令唤醒功能：

| URL | 作用 |
| --- | --- |
| `snipright://snip` | 开始截图 |
| `snipright://pin` | 贴图剪贴板中的图片 |
| `snipright://color` | 开始取色 |
| `snipright://history` | 打开截图历史 |
| `snipright://lanshare` | 打开「局域网传输」窗口（含手机扫码地址） |
| `snipright://settings`（可加 `?tab=capture` / `lanShare` / `shortcuts` / `menuItems` / `templates` / `folders` / `apps` / `scripts` / `launchers` / `general` / `about`） | 打开偏好设置并定位分页 |
| `snipright://menu` | 在鼠标位置弹出快速右键菜单 |
| `snipright://fullscreen?action=save\|copy\|pin` | 全屏截图并保存 / 复制 / 贴图 |
| `snipright://cancel` | 取消当前截图 / 取色会话 |
| `snipright://close-pins` | 关闭全部贴图 |
| `snipright://remote?action=start\|stop\|toggle\|refresh-token` | 控制远程控制被控端并打开「远程控制」设置页 |
| `snipright://selftest` | 运行标注渲染自检，输出 `/tmp/snipright_selftest.png` |

## 已知说明

- 为保证访达扩展可被系统加载，扩展必须启用 App Sandbox（`pluginkit` 要求）；主 App 不启用沙盒以便直接操作用户文件（新建、压缩、改图标、改壁纸等）。应用采用 ad-hoc 签名，适合本机自用；如需分发请配置开发者证书并对主 App 与扩展统一签名。
- 修改屏幕录制授权后如不生效，请退出并重新打开 SnipRight（或重启访达）。
- 应用为本机 ad-hoc 签名，系统录屏权限绑定二进制哈希：重新编译安装后需执行 `tccutil reset ScreenCapture com.snipright.app` 并重新授权录屏。
- 首次打开「快速菜单」或状态栏右键菜单时，macOS 可能弹出“访问桌面 / 文稿 / 下载文件夹”的授权提示，点“允许”即可（用于列出常用目录内容）。
- 「进入 Sublime Text」等默认项即使本机未安装该应用也会保留（与右键助手一致），可在偏好设置中禁用或替换。
- 局域网传输仅使用 HTTP（无加密），适用于家庭 / 办公信任局域网；请勿在公共 Wi-Fi 下长期开启。手机与 Mac 需处于同一网段（部分路由器的「AP 隔离 / 访客网络」会阻止互相访问；macOS 防火墙若设置为阻止所有传入连接，也会导致手机打不开页面）。手机扫码后若打不开页面，请确认 Mac 当前 IP 与传输窗口中显示的地址一致（切换 Wi-Fi 后会自动刷新）。
