# CuaNative（Computer Use 原生 helper）

这里 vendored 了 DeepSeek Harness（DSH）0.4.0-rc.1 的 Computer Use macOS 原生 helper 源码，用于让 SnipHelper 内置并分发 `dsh-cua-native`。

- 来源：`https://github.com/hotmanxp/deepseek-harness`（同步自 DSH 上游）`packages/computer-use/cua-macos/native`
- 同步提交：`a27af8b2726eccfcbdbffc1c79b5100248bb81bc`（`dsh-v0.4.0-rc.1`）
- Swift 源码：`Sources/CuaNative/*.swift`（仅 `Main.swift` 适配：去掉 `@main`，改为 `public enum CuaNativeMain { @MainActor public static func run() }`，由 `Sources/App/SnipHelperMain.swift` 按参数调用）
- 归属与许可证：`upstream.json`、`LICENSE.cua-driver`、`LICENSE.computer-use-icon`、`protocol.schema.json`、`generate-protocol.ts`、`UPSTREAM-README.zh.md`

## 同步步骤

```bash
DSH=~/code/deepseek-harness/packages/computer-use/cua-macos/native
cp "$DSH"/Sources/CuaNative/*.swift Sources/CuaNative/
cp "$DSH"/{upstream.json,LICENSE.*,protocol.schema.json,generate-protocol.ts} ThirdParty/CuaNative/
cp "$DSH"/README.zh.md ThirdParty/CuaNative/UPSTREAM-README.zh.md
```

同步后需重新应用 `Sources/CuaNative/Main.swift` 的适配（去掉 `@main`，导出 `CuaNativeMain.run()`）。如果 `NativeProtocol.generated.swift` 或协议有变化，同时更新 `ThirdParty/CuaNative/protocol.schema.json` 与 `upstream.json`。

## 构建后的结构

`scripts/build.sh` 把 CuaNative 编译成 Swift 6 静态模块 `CuaNative`（`build/obj/libCuaNative.a` + `CuaNative.swiftmodule`），与 SnipRight 的 `Sources/Shared`、`Sources/App` 一起链接进单一可执行文件，组装成单一 App：

```
build/SnipHelper.app/
  Contents/Info.plist                      # bundle id: com.snipright.app，显示名 SnipHelper
  Contents/MacOS/SnipHelper                # 主程序（SnipRight 功能 + CUA helper 入口分发）
  Contents/PlugIns/SnipRightFinder.appex   # 原访达扩展
  Contents/Resources/...
```

`scripts/install.sh` 把它安装到 `/Applications/SnipHelper.app`（并移除旧 `/Applications/SnipRight.app`）。DSH 的 `cua-macos` provider 通过 `helperPath` 指向：

```
/Applications/SnipHelper.app/Contents/MacOS/SnipHelper
```

`SnipHelper.app` 是独立顶层 `.app`，DSH 的 `StandaloneApplication` 会直接启动它（普通启动是 GUI，`--serve` / `--ensure-shared` 是 helper），不会复制副本到 `~/Library/Application Support/DeepSeek Harness/Computer Use/`。首次使用需在系统设置里给「SnipHelper」授予辅助功能与屏幕录制权限。
