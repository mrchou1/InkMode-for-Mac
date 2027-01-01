# InkMode — macOS 全屏墨水屏 / 阅读模式

一个纯 **Swift + AppKit** 的菜单栏常驻小工具，一键把**所有显示器**切换成阅读模式（暖色 + 调暗）或墨水屏模式（系统级灰度，可选纸质感）。
无第三方依赖、无 Xcode 工程，`swiftc` 一条命令编译，产物约 240 KB。无需任何系统权限（辅助功能、屏幕录制都不要）。

![设置面板](docs/panel.png)

## 下载安装

1. 到 [`release/`](release/) 目录下载 **`InkMode-v0.1.0.zip`**（点开文件 → 右上角「Download raw file」），或在 [Releases](https://github.com/mrchou1/InkMode-for-Mac/releases) 页面下载。
2. 解压后把 `InkMode.app` 拖到「应用程序」文件夹，双击启动，菜单栏出现图标（关闭 ○ / 阅读 📖 / 墨水屏 ◐ / 自定义 ⚙）。
3. **首次打开**：本应用未经 Apple 公证（ad-hoc 签名），macOS 会提示"无法验证开发者"。先双击尝试打开一次，然后到 **系统设置 › 隐私与安全性**，拉到底部点「**仍要打开**」。
   也可以在终端执行：`xattr -dr com.apple.quarantine /Applications/InkMode.app`。

## 使用

- **模式**：关闭 / 阅读模式 / 墨水屏·纯灰 / 墨水屏·纸感 / 自定义。调整任何参数会进入「自定义」。
- **参数**：色温 2000–10000K、亮度（白电平 30–100%，可低于硬件最低亮度）、对比度、灰度强度（关 / 25–100%）。
- **按显示器配置**：每块屏幕可单独「参与」开关、亮度微调、色温偏移；可选同时调节硬件亮度（内置屏）。
  灰度是系统级滤镜，对所有屏幕生效，无法单独排除。
- **快捷键**：⌃⌥⌘E 墨水屏（纯灰）· ⌃⌥⌘R 阅读模式 · ⌃⌥⌘0 关闭。
- **选项**：开机自动启动、启动时恢复上次模式、切换时平滑过渡（0.4 s 渐变）。
- 退出（含 `kill`/SIGTERM）时恢复原始显示状态。

命令行：`InkMode --selftest`（16 项自检）· `--probe`（环境诊断）· `--mode einkPaper`（启动即进入某模式）· `--show`（启动即打开面板）· `--render-ui <png>`（离屏渲染面板）。

## 从源码构建

```bash
./build.sh            # 编译 → InkMode.app（自动运行自检 + 离屏渲染 QC 截图 build/ui.png）
open InkMode.app
```

前置条件：Xcode 命令行工具（`xcode-select --install`），Apple Silicon，macOS 14+。

## 技术方案

| 层 | 实现 | 说明 |
|---|---|---|
| 色温 / 亮度 / 对比度 | `CGGet/SetDisplayTransferByTable`（公开 CoreGraphics API） | 在 ColorSync 基线表上逐通道缩放，按显示器独立；进程退出即恢复（崩溃安全）；每 10 秒及显示器变化/唤醒时重申，对抗 Night Shift 等覆盖 |
| 灰度 / 部分灰度 | `MADisplayFilterPrefSetCategoryEnabled / SetType / SetGrayscaleCorrectionIntensity`（私有，`MediaAccessibility.framework`，dlsym 运行时解析） | 系统级"色彩滤镜"，合成器层生效，HDR 内容同样生效；强度 0.25–1.0；偏好是持久化的，所以退出时恢复到修改前状态 |
| 硬件亮度 | `DisplayServicesGet/SetBrightness`（私有） | 仅内置屏，按需启用 |
| 快捷键 | Carbon `RegisterEventHotKey` | 无需辅助功能权限 |
| 开机启动 | `SMAppService.mainApp` | 需以 .app 包运行 |

目录：`Sources/main.swift`（入口）· `Settings.swift`（模式/预设/按显示器配置，UserDefaults 持久化）· `DisplayManager.swift`（枚举 + 变化通知）· `GammaEngine.swift` · `FilterEngine.swift` · `BrightnessEngine.swift` · `ModeController.swift`（把模式落到各引擎）· `HotKeys.swift` · `PanelUI.swift`（面板）· `AppDelegate.swift`（状态栏、生命周期）· `Diagnostics.swift`（自检/诊断）。

`PoC/` 是立项时的技术验证工具（单文件命令行，可直接读写伽马表、切换系统色彩滤镜、逐个演示效果），方案调研结论见 [PoC/README.md](PoC/README.md)。

## 已知限制

- 私有 API 未公开，macOS 大版本更新后可能需要调整；`InkMode --probe` 可快速检查符号是否仍可解析。
- 外接屏若开启 HDR、或经 DisplayLink 连接，伽马表可能不生效（灰度滤镜仍生效）。
- 模式开启期间会覆盖 Night Shift 的色温；关闭模式后 Night Shift 会自行恢复。
- 被强杀（SIGKILL）时伽马自动恢复，但灰度会保留：重新打开 InkMode 切到「关闭」，或在 系统设置 › 辅助功能 › 显示 › 色彩滤镜 关闭即可。
- 目前只在 macOS 26 / Apple Silicon / 内置屏上实测过；多屏的"按显示器配置"逻辑已实现但待验证。
