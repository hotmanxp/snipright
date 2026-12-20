# CuaNative（Computer Use 原生 helper）

这里 vendored 了 DeepSeek Harness（DSH）0.3.0-rc.4 的 Computer Use macOS 原生 helper 源码，用于让 SnipRight 内置并分发 `dsh-cua-native`。

- 来源：`https://github.com/hotmanxp/deepseek-harness`（同步自 DSH 上游）`packages/computer-use/cua-macos/native`
- 同步提交：`a5a11142e4becdee612a14409f6f8311713d632d`（`dsh-v0.3.0-rc.4-264-ga5a11142e4`）
- Swift 源码：`Sources/CuaNative/*.swift`（未修改）
- 归属与许可证：`upstream.json`、`LICENSE.cua-driver`、`LICENSE.computer-use-icon`、`protocol.schema.json`、`generate-protocol.ts`、`UPSTREAM-README.zh.md`

## 同步步骤

```bash
DSH=~/code/deepseek-harness/packages/computer-use/cua-macos/native
cp "$DSH"/Sources/CuaNative/*.swift Sources/CuaNative/
cp "$DSH"/{upstream.json,LICENSE.*,protocol.schema.json,generate-protocol.ts,README.zh.md} ThirdParty/CuaNative/
```

如果 `NativeProtocol.generated.swift` 或协议有变化，同时更新 `ThirdParty/CuaNative/protocol.schema.json` 与 `upstream.json`。

## 构建后的结构

`scripts/build.sh` 会把 CuaNative 编译为 `dsh-cua-native`，组装成嵌套 helper App：

```
build/SnipRight.app/Contents/Helpers/SnipHelper.app/
  Contents/Info.plist                      # bundle id: com.snipright.app.sniphelper
  Contents/MacOS/dsh-cua-native            # 主程序
  Contents/Resources/AppIcon.icns
  Contents/Resources/LICENSE.*
```

DSH 的 `cua-macos` provider 通过 `helperPath` 指向：

```
/Applications/SnipRight.app/Contents/Helpers/SnipHelper.app/Contents/MacOS/dsh-cua-native
```

helper 首次被 DSH 启动时会把该嵌套 App 复制到
`~/Library/Application Support/DeepSeek Harness/Computer Use/<runtimeKey>/SnipHelper.app`
并以独立 App 身份运行（`StandaloneApplication` 的既有行为），因此需要在系统设置里给「SnipHelper」授予辅助功能与屏幕录制权限。