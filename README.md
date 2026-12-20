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
- 带 `--serve` / `--ensure-shared` 参数启动：运行 CUA helper（`CuaNativeMain.run()`）。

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
│   │       ├── SettingsWindow.swift         偏好设置窗口（10 个分页）
│   │       ├── SettingsViewsBasic.swift     通用 / 右键菜单 / 新建文件
│   │       ├── SettingsViewsLists.swift     常用目录 / 常用 APP / 脚本 / 编辑器与终端
│   │       └── SettingsViewsCapture.swift   截图与贴图 / 快捷键 / 关于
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

## 配置与数据

- 配置：`~/Library/Application Support/SnipRight/config.json`（通用、菜单顺序与开关、模板、常用目录、APP、脚本、编辑器、终端、截图与热键）
- 截图历史：`~/Library/Application Support/SnipRight/History/`
- 截图保存目录：默认 `~/Desktop/snapshot/`

## URL Scheme（自动化 / 快捷指令）

注册了 `snipright://`，可用于脚本与快捷指令唤醒功能：

| URL | 作用 |
| --- | --- |
| `snipright://snip` | 开始截图 |
| `snipright://pin` | 贴图剪贴板中的图片 |
| `snipright://color` | 开始取色 |
| `snipright://history` | 打开截图历史 |
| `snipright://settings`（可加 `?tab=capture` / `shortcuts` / `menuItems` / `templates` / `folders` / `apps` / `scripts` / `launchers` / `general` / `about`） | 打开偏好设置并定位分页 |
| `snipright://menu` | 在鼠标位置弹出快速右键菜单 |
| `snipright://fullscreen?action=save\|copy\|pin` | 全屏截图并保存 / 复制 / 贴图 |
| `snipright://cancel` | 取消当前截图 / 取色会话 |
| `snipright://close-pins` | 关闭全部贴图 |
| `snipright://selftest` | 运行标注渲染自检，输出 `/tmp/snipright_selftest.png` |

## 已知说明

- 为保证访达扩展可被系统加载，扩展必须启用 App Sandbox（`pluginkit` 要求）；主 App 不启用沙盒以便直接操作用户文件（新建、压缩、改图标、改壁纸等）。应用采用 ad-hoc 签名，适合本机自用；如需分发请配置开发者证书并对主 App 与扩展统一签名。
- 修改屏幕录制授权后如不生效，请退出并重新打开 SnipRight（或重启访达）。
- 应用为本机 ad-hoc 签名，系统录屏权限绑定二进制哈希：重新编译安装后需执行 `tccutil reset ScreenCapture com.snipright.app` 并重新授权录屏。
- 首次打开「快速菜单」或状态栏右键菜单时，macOS 可能弹出“访问桌面 / 文稿 / 下载文件夹”的授权提示，点“允许”即可（用于列出常用目录内容）。
- 「进入 Sublime Text」等默认项即使本机未安装该应用也会保留（与右键助手一致），可在偏好设置中禁用或替换。