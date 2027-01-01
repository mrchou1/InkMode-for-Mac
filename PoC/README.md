# DisplayModePoC — macOS 全屏「墨水屏 / 阅读模式」技术验证

单文件 Swift 命令行工具，验证在 macOS 上对**所有显示器**做系统级颜色变换的两条路径，
为正式 App 的技术选型提供实测依据。实测环境：**macOS 26.5.2 (arm64, Apple M4) / Xcode 26.6**。

```bash
./build.sh                      # 编译 → build/displaymode
./build/displaymode demo        # 依次演示 7 种模式（每步 6 秒，顶部显示标签，结束后恢复；Ctrl-C 随时恢复）
./build/displaymode probe       # 诊断：显示器 / 伽马表 / 私有符号解析 / 偏好域
```

## 一、验证结论

| 路径 | API | 结论 | 权限 |
|---|---|---|---|
| 伽马表 | `CGGet/SetDisplayTransferByTable`、`CGDisplayRestoreColorSyncSettings`（**公开**，Xcode 26 SDK 的 CGDirectDisplay.h 中有声明） | ✅ 生效（跨进程回读验证）。按显示器独立；逐通道缩放 → 色温、白电平、对比度。**绑定进程生命周期**：进程退出即恢复 ColorSync 基线（崩溃安全），效果必须由常驻进程持有并周期重申 | 无需任何权限 |
| 色彩滤镜（灰度） | `MADisplayFilterPrefSetCategoryEnabled / SetType / SetGrayscaleCorrectionIntensity`（私有，`/System/Library/Frameworks/MediaAccessibility.framework`，dlsym 运行时解析） | ✅ 生效：偏好写入后系统弹出「色彩滤镜已打开」HUD。灰度强度 **0.25–1.0**（部分灰度可用）。类型为**单选**（灰度/色调不能叠加，`type=17` 被拒绝）。系统级、所有显示器、HDR 内容同样生效；截图不包含滤镜效果 | 无需任何权限 |
| 其他滤镜类别 | 同上，`--category N` | 5 个类别全部接受开关（是否可见以 `demo` ⑥⑦ 肉眼为准）：1 色彩滤镜 `__Color__`、2 亮度 `__Light__`、3 降低白点 `__ReduceWhite__`、4 暖色 `__Warmth__`、5 反色 `__Inverted__`。系统内部会把所有已开启类别**按位或组合**成一个滤镜（多类别可叠加） | 无需任何权限 |
| 硬件亮度 | `DisplayServicesGet/SetBrightness`（私有 DisplayServices） | ✅ 内置屏可读写（0.25 → 0.363 恢复验证） | 无需任何权限 |

关键数据：

- 伽马表容量 1024，基线为线性恒等表；4000K 对应通道系数 R×1.000 G×0.810 B×0.664（按 6500K 归一化）。
- 偏好域 `com.apple.mediaaccessibility`：类别键带前缀，如 `__Color__-MADisplayFilterCategoryEnabled`、`__Color__-MADisplayFilterType`；强度键无前缀，如 `MADisplayFilterGrayscaleCorrectionIntensity`。强度常量 `kMADisplayFilterPref*IntensityMin/Max` 为 Double 的 0.25 / 1.0。
- `screencapture` 截图**不包含**伽马和色彩滤镜效果，只能用回读或肉眼验证。

## 二、对正式 App 的推论

1. **阅读模式 = 伽马表**（色温 2000K–10000K、白电平、对比度，按显示器独立配置）+ 可选硬件亮度。
2. **墨水屏模式 = 色彩滤镜灰度（系统级）+ 伽马表暖色/对比度（按显示器）**。纸质感不能靠"色调"类型叠加，只能走伽马。
3. 伽马随进程消失，滤镜是持久偏好：App 退出时需要**显式关闭自己开启的滤镜**，伽马则无需处理；Night Shift / f.lux 会和伽马互相覆盖，需要周期重申 + 协调。
4. 全部路径无需辅助功能权限；私有 API 决定了不能上 Mac App Store（Developer ID + 公证分发）。
5. 「降低白点」「暖色」两个系统类别可作为 HDR 内容、DisplayLink 等伽马失效场景的系统级兜底（待肉眼确认效果）。

## 三、命令参考

```
displays                                   显示器列表（id / 名称 / 内置 / 伽马表容量 / 亮度）
gamma get|set|reset                        伽马表：读取 / 叠加色温·白电平·对比度（--hold 秒后恢复）/ 恢复
filter status [--category N] [--verbose]   私有符号解析、当前状态、偏好键与强度常量
filter set [--category N] [--gray F] [--tint-hue F] [--tint-intensity F] [--warmth F] [--rwp F] [--type N] [--enabled 0|1] [--hold 秒]
filter off [--category N]                  关闭类别
filter categories / filter discover        平台类别列表 / 通过写入关闭态暴露类别键前缀
brightness get|set --value 0..1            内置屏硬件亮度
demo [--hold 秒] [--quick]                 依次演示：①暖 ②暗 ③纯灰 ④半灰 ⑤纸感 ⑥系统暖色 ⑦降低白点
```

## 四、注意

- 这是 PoC，私有 API 未公开，macOS 版本更新后可能需要调整（`filter status` 可快速检查符号是否仍可解析）。
- 所有带 `--hold` 的命令会在指定秒数后恢复；`demo` 支持 Ctrl-C 恢复退出。
- 相关参考：[WhitePointBar](https://github.com/gptty/WhitePointBar)（私有符号签名的来源）、[Shifty 分支](https://github.com/yun-cheng/Shifty)（外接屏伽马色温）、[Hammerspoon #3329](https://github.com/Hammerspoon/hammerspoon/issues/3329)（旧 `CGSSetForceToGray` 在 Ventura 失效）。

## 五、按显示器灰度：不可行（2026-01 实测）

系统色彩滤镜是全局的，没有显示器参数。其它候选路径逐一排除：

| 路径 | 结论 |
|---|---|
| `SLDisplayForceToGray` / `CGSSetForceToGray`（SkyLight 私有） | 参数是 **bool** 而非显示器 ID，内部遍历所有在线显示器并写全局偏好 → 全局；Ventura 后已被色彩滤镜取代 |
| `CMSetProfileByAVID`（公开，按显示器挂 ICC） | **macOS 26 上整套 ColorSync Manager C API 为空壳**：反汇编显示先查全局实现指针，为 -1 直接返回 -192（未实现），日志标注 "deprecated since 10.6 and removed from SDK" |
| 灰度 ICC 配置文件本身 | 手工构造的 `mBA `/`mAB ` LUT 配置文件和 lcms 生成的均被 macOS ColorSync 拒绝（`sips -m` 退出码 13） |
| `SLSSetDisplayColorSpaceAndTransfer`（SkyLight 私有） | 6 参数内部函数，依赖 ColorSync 认可的配置文件，WindowServer 是否接受第三方进程调用未知，未继续 |

可行替代：阅读模式（色温/亮度/对比度）本来就按显示器；真要"一块屏灰、一块屏彩"，最可靠的是**硬件电子墨水屏作为副屏**，其次是按前台应用自动切换灰度（待实现）。
