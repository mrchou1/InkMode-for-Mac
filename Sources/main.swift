import AppKit

// InkMode — macOS 全屏墨水屏 / 阅读模式（菜单栏常驻）
//
// 用法：
//   InkMode                     正常启动（菜单栏）
//   InkMode --show              启动并直接打开设置面板
//   InkMode --selftest          无 UI 自检
//   InkMode --probe             环境诊断
//   InkMode --render-ui <png>   离屏渲染设置面板（QC 用）

let arguments = CommandLine.arguments

if arguments.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
if arguments.contains("--probe") { Probe.run(); exit(0) }

// --mode <off|reading|einkGray|einkPaper|custom>：启动时切换到指定模式（脚本/自动化用）
if let i = arguments.firstIndex(of: "--mode"), i + 1 < arguments.count,
   let kind = DisplayModeKind(rawValue: arguments[i + 1]) {
    SettingsStore.shared.update { $0.activeMode = kind }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)

// 收到终止信号时先恢复显示再退出（SIGKILL 无法处理；伽马本身会随进程退出恢复）
signal(SIGTERM) { _ in ModeController.shared.restoreAll(); exit(0) }
signal(SIGINT) { _ in ModeController.shared.restoreAll(); exit(0) }

app.run()
