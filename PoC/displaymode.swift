// displaymode.swift — macOS 全屏"墨水屏 / 阅读模式"技术验证 PoC
//
// 验证两条路径：
//   1. 伽马表（公开 CoreGraphics API，按显示器）：色温、白电平、对比度 → 阅读模式
//   2. 色彩滤镜（私有 MediaAccessibility，系统级）：灰度 + 强度（部分灰度）+ 色调 → 墨水屏模式
//
// 编译：swiftc -O -swift-version 5 displaymode.swift -o displaymode
// 用法：./displaymode <group> <action> [options]   （无参数打印 usage）

import Foundation
import AppKit
import CoreGraphics
import Darwin

// MARK: - 参数解析

struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ argv: [String]) {
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") {
                    options[key] = argv[i + 1]
                    i += 2
                } else {
                    flags.insert(key)
                    i += 1
                }
            } else {
                positional.append(a)
                i += 1
            }
        }
    }

    func double(_ k: String, _ d: Double) -> Double { options[k].flatMap(Double.init) ?? d }
    func uint(_ k: String) -> UInt32? { options[k].flatMap(UInt32.init) }
    func int(_ k: String) -> Int32? { options[k].flatMap(Int32.init) }
    var hold: Double { double("hold", 0) }
    var noRestore: Bool { flags.contains("no-restore") }
    var verbose: Bool { flags.contains("verbose") }
}

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(("✗ " + msg + "\n").data(using: .utf8)!)
    exit(1)
}

func usage() -> Never {
    print("""
    displaymode — 墨水屏/阅读模式 PoC

    displays                                  列出显示器（id / 名称 / 内置 / 伽马表容量）
    gamma get        [--display ID]           读取伽马表（R/G/B 在 0,25,50,75,100% 的采样）
    gamma set        [--kelvin K] [--white F] [--contrast C] [--display ID] [--hold 秒] [--no-restore]
                                              在当前基线表上叠加色温/白电平/对比度，hold 秒后恢复
    gamma reset                               CGDisplayRestoreColorSyncSettings()
    filter status    [--category N] [--verbose] 色彩滤镜：符号解析、当前状态、偏好键常量
                                              类别：1 色彩滤镜  2 亮度  3 降低白点  4 暖色  5 反色
    filter set       [--category N] [--gray 0.25..1] [--tint-hue 0..1] [--tint-intensity 0..1] [--warmth F] [--rwp F] [--type N] [--enabled 0|1] [--hold 秒] [--no-restore]
    filter off       [--category N]           关闭某个滤镜类别
    filter categories                        当前平台支持的滤镜类别
    filter discover                         通过写入关闭状态暴露各偏好键前缀（不改画面）
    brightness get|set [--display ID] [--value 0..1]   内置屏硬件亮度（私有 DisplayServices）
    demo             [--hold 秒] [--quick]  依次演示 7 种模式，屏幕顶部显示标签，结束后恢复
    probe                                     一次性运行全部诊断
    """)
    exit(0)
}

// MARK: - 显示器枚举

struct DisplayInfo {
    let id: CGDirectDisplayID
    let name: String
    let bounds: CGRect
    let isMain: Bool
    let isBuiltin: Bool
    let gammaCapacity: UInt32
}

func activeDisplays() -> [DisplayInfo] {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
    var names: [CGDirectDisplayID: String] = [:]
    for s in NSScreen.screens {
        if let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            names[num.uint32Value] = s.localizedName
        }
    }
    return ids.prefix(Int(count)).map { id in
        DisplayInfo(id: id,
                    name: names[id] ?? "Display \(id)",
                    bounds: CGDisplayBounds(id),
                    isMain: CGDisplayIsMain(id) != 0,
                    isBuiltin: CGDisplayIsBuiltin(id) != 0,
                    gammaCapacity: CGDisplayGammaTableCapacity(id))
    }
}

func selectDisplays(_ args: Args) -> [DisplayInfo] {
    let all = activeDisplays()
    if let id = args.uint("display") { return all.filter { $0.id == id } }
    return all
}

// MARK: - 伽马表引擎（公开 API）

struct GammaTable { var r: [Float]; var g: [Float]; var b: [Float] }

enum GammaEngine {
    static func read(_ id: CGDirectDisplayID) -> GammaTable? {
        let cap = CGDisplayGammaTableCapacity(id)
        guard cap > 0 else { return nil }
        var r = [Float](repeating: 0, count: Int(cap)), g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, cap, &r, &g, &b, &n) == .success, n > 1 else { return nil }
        return GammaTable(r: Array(r.prefix(Int(n))), g: Array(g.prefix(Int(n))), b: Array(b.prefix(Int(n))))
    }

    static func apply(_ id: CGDirectDisplayID, _ t: GammaTable) -> CGError {
        CGSetDisplayTransferByTable(id, UInt32(t.r.count), t.r, t.g, t.b)
    }

    /// 在基线表上叠加：色温系数（按 6500K 归一化）× 白电平，再做对比度
    static func modify(_ base: GammaTable, kelvin: Double, white: Double, contrast c: Double) -> GammaTable {
        let (kr, kg, kb) = kelvinScale(kelvin)
        func f(_ x: Float, _ k: Double) -> Float {
            var v = Double(x) * k * white
            v = (v - 0.5) * c + 0.5
            return Float(min(max(v, 0), 1))
        }
        return GammaTable(r: base.r.map { f($0, kr) }, g: base.g.map { f($0, kg) }, b: base.b.map { f($0, kb) })
    }

    /// Tanner Helland 黑体近似（1000–40000K），按 6500K 归一化 ⇒ 6500K 时 (1,1,1)
    static func kelvinScale(_ kelvin: Double) -> (Double, Double, Double) {
        func rgb(_ k: Double) -> (Double, Double, Double) {
            let t = min(max(k, 1000), 40000) / 100
            var r: Double, g: Double, b: Double
            if t <= 66 {
                r = 255
                g = 99.4708025861 * log(t) - 161.1195681661
            } else {
                r = 329.698727446 * pow(t - 60, -0.1332047592)
                g = 288.1221695283 * pow(t - 60, -0.0755148492)
            }
            if t >= 66 { b = 255 } else if t <= 19 { b = 0 } else { b = 138.5177312231 * log(t - 10) - 305.0447927307 }
            func cl(_ v: Double) -> Double { min(max(v, 0), 255) / 255 }
            return (cl(r), cl(g), max(cl(b), 0.001))
        }
        let ref = rgb(6500), cur = rgb(kelvin)
        return (min(1, cur.0 / ref.0), min(1, cur.1 / ref.1), min(1, cur.2 / ref.2))
    }

    static func summary(_ t: GammaTable) -> String {
        let n = t.r.count
        let idx = [0, n / 4, n / 2, 3 * n / 4, max(n - 1, 0)]
        func row(_ name: String, _ a: [Float]) -> String {
            name + " " + idx.map { String(format: "%.3f", a[$0]) }.joined(separator: " ")
        }
        return "n=\(n) [0,25%,50%,75%,100%]\n      " + [row("R", t.r), row("G", t.g), row("B", t.b)].joined(separator: "\n      ")
    }
}

// MARK: - 色彩滤镜桥（私有 MediaAccessibility）

final class FilterBridge {
    static let domain = "com.apple.mediaaccessibility" as CFString
    static let framework = "/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility"
    static let typeGrayscale: Int32 = 1     // 位掩码：1 灰度, 2 红/绿, 4 绿/红, 8 蓝/黄, 16 色调
    static let typeTint: Int32 = 16

    typealias GetEnabled = @convention(c) (Int32) -> Bool
    typealias SetEnabled = @convention(c) (Int32, Bool) -> Void
    typealias GetType = @convention(c) (Int32) -> Int32
    typealias SetType = @convention(c) (Int32, Int32) -> Void
    typealias GetD = @convention(c) () -> Double
    typealias SetD = @convention(c) (Double) -> Void
    typealias Suspend = @convention(c) (Bool) -> Void
    typealias CopyCats = @convention(c) () -> Unmanaged<CFArray>?   // 签名未知，仅 probe 用

    /// 滤镜类别：1 = 系统设置「辅助功能 › 显示 › 色彩滤镜」，其余见 filter discover
    let category: Int32
    let handle: UnsafeMutableRawPointer?
    let getEnabled: GetEnabled?, setEnabled: SetEnabled?, getType: GetType?, setType: SetType?
    let getGray: GetD?, setGray: SetD?
    let getTintHue: GetD?, setTintHue: SetD?, getTintIntensity: GetD?, setTintIntensity: SetD?
    let getWarmth: GetD?, setWarmth: SetD?, getRWP: GetD?, setRWP: SetD?
    let suspend: Suspend?, copyCategories: CopyCats?

    init(category: Int32 = 1) {
        self.category = category
        handle = dlopen(Self.framework, RTLD_NOW)
        getEnabled = Self.sym("MADisplayFilterPrefGetCategoryEnabled")
        setEnabled = Self.sym("MADisplayFilterPrefSetCategoryEnabled")
        getType = Self.sym("MADisplayFilterPrefGetType")
        setType = Self.sym("MADisplayFilterPrefSetType")
        getGray = Self.sym("MADisplayFilterPrefGetGrayscaleCorrectionIntensity")
        setGray = Self.sym("MADisplayFilterPrefSetGrayscaleCorrectionIntensity")
        getTintHue = Self.sym("MADisplayFilterPrefGetSingleColorHue")
        setTintHue = Self.sym("MADisplayFilterPrefSetSingleColorHue")
        getTintIntensity = Self.sym("MADisplayFilterPrefGetSingleColorIntensity")
        setTintIntensity = Self.sym("MADisplayFilterPrefSetSingleColorIntensity")
        getWarmth = Self.sym("MADisplayFilterPrefGetWarmthIntensity")
        setWarmth = Self.sym("MADisplayFilterPrefSetWarmthIntensity")
        getRWP = Self.sym("MADisplayFilterPrefGetReduceWhitePointIntensity")
        setRWP = Self.sym("MADisplayFilterPrefSetReduceWhitePointIntensity")
        suspend = Self.sym("MADisplayFilterPrefSuspendNotifications")
        copyCategories = Self.sym("MADisplayFilterPrefCopyCategoriesForCurrentPlatform")
    }

    var available: Bool { setEnabled != nil && setType != nil }

    private static func sym<T>(_ name: String) -> T? {
        guard let h = dlopen(framework, RTLD_NOW), let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    /// 读取导出的 CFString 常量（kMADisplayFilter...Key）
    static func keyConstant(_ name: String) -> String? {
        guard let h = dlopen(framework, RTLD_NOW), let p = dlsym(h, name) else { return nil }
        return p.assumingMemoryBound(to: CFString?.self).pointee as String?
    }

    /// 读取导出的数值常量（同时按 Float / Double 解释，由调用方判断哪个合理）
    static func numberConstant(_ name: String) -> (f32: Float, f64: Double)? {
        guard let h = dlopen(framework, RTLD_NOW), let p = dlsym(h, name) else { return nil }
        return (p.assumingMemoryBound(to: Float.self).pointee, p.assumingMemoryBound(to: Double.self).pointee)
    }

    struct State {
        var enabled: Bool, type: Int32, gray: Double
        var tintHue: Double, tintIntensity: Double, warmth: Double, rwp: Double
    }

    func snapshot() -> State {
        State(enabled: getEnabled?(category) ?? false,
              type: getType?(category) ?? 0,
              gray: getGray?() ?? -1,
              tintHue: getTintHue?() ?? -1,
              tintIntensity: getTintIntensity?() ?? -1,
              warmth: getWarmth?() ?? -1,
              rwp: getRWP?() ?? -1)
    }

    /// 只回写本次改动过的项，避免向偏好域写入无关的默认值
    func restore(_ s: State, touched: Set<String>) {
        if touched.contains("gray") { setGray?(s.gray) }
        if touched.contains("tintHue") { setTintHue?(s.tintHue) }
        if touched.contains("tintIntensity") { setTintIntensity?(s.tintIntensity) }
        if touched.contains("warmth") { setWarmth?(s.warmth) }
        if touched.contains("rwp") { setRWP?(s.rwp) }
        setType?(category, s.type)
        setEnabled?(category, s.enabled)
    }

    /// 当前偏好域里所有键（用于发现类别名）
    static func prefKeys() -> [String] {
        (CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String])?.sorted() ?? []
    }

    func postNotifications() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in ["com.apple.mediaaccessibility.displayFilterSettingsChanged",
                     "com.apple.universalaccess.displayFilterSettingsChanged"] {
            CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
        }
    }

    func describe(_ s: State) -> String {
        func d(_ v: Double) -> String { v < 0 ? "n/a" : String(format: "%.3f", v) }
        return """
            enabled=\(s.enabled) type=\(s.type) (gray=\(s.type & 1 != 0), tint=\(s.type & 16 != 0))
              gray=\(d(s.gray))  tintHue=\(d(s.tintHue)) tintIntensity=\(d(s.tintIntensity))  warmth=\(d(s.warmth))  reduceWhitePoint=\(d(s.rwp))
            """
    }
}

// MARK: - 硬件亮度（私有 DisplayServices）

enum Brightness {
    static let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    static func get(_ id: CGDirectDisplayID) -> Float? {
        guard let h = dlopen(path, RTLD_NOW), let p = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        let fn: Get = unsafeBitCast(p, to: Get.self)
        var v: Float = 0
        return fn(id, &v) == 0 ? v : nil
    }

    static func set(_ id: CGDirectDisplayID, _ v: Float) -> Bool {
        guard let h = dlopen(path, RTLD_NOW), let p = dlsym(h, "DisplayServicesSetBrightness") else { return false }
        let fn: Set = unsafeBitCast(p, to: Set.self)
        return fn(id, v) == 0
    }
}

// MARK: - 子命令

func cmdDisplays() {
    let list = activeDisplays()
    guard !list.isEmpty else { fail("没有活动的显示器") }
    print("活动显示器：\(list.count) 个")
    for d in list {
        let b = Brightness.get(d.id)
        print(String(format: "  id=%-8u %@  bounds=%dx%d%@%@  gammaCapacity=%u  brightness=%@",
                     d.id, d.name, Int(d.bounds.width), Int(d.bounds.height),
                     d.isMain ? " main" : "", d.isBuiltin ? " builtin" : "", d.gammaCapacity,
                     b.map { String(format: "%.2f", $0) } ?? "n/a"))
    }
}

func cmdGammaGet(_ args: Args) {
    for d in selectDisplays(args) {
        guard let t = GammaEngine.read(d.id) else { print("display \(d.id) (\(d.name)): 读不到伽马表"); continue }
        print("display \(d.id) (\(d.name)):\n  \(GammaEngine.summary(t))")
    }
}

func cmdGammaSet(_ args: Args) {
    let kelvin = args.double("kelvin", 6500), white = args.double("white", 1.0), contrast = args.double("contrast", 1.0)
    let hold = args.hold
    let targets = selectDisplays(args)
    guard !targets.isEmpty else { fail("没有匹配的显示器") }
    var baselines: [(CGDirectDisplayID, GammaTable?)] = []
    let (kr, kg, kb) = GammaEngine.kelvinScale(kelvin)
    print(String(format: "参数：kelvin=%.0f (R×%.3f G×%.3f B×%.3f) white=%.2f contrast=%.2f hold=%.1fs", kelvin, kr, kg, kb, white, contrast, hold))
    for d in targets {
        let base = GammaEngine.read(d.id)
        baselines.append((d.id, base))
        let modified: GammaTable
        if let base { modified = GammaEngine.modify(base, kelvin: kelvin, white: white, contrast: contrast) }
        else { modified = GammaTable(r: [0, 1].map { Float($0) * Float(kr) }, g: [0, 1].map { Float($0) * Float(kg) }, b: [0, 1].map { Float($0) * Float(kb) }) }
        let err = GammaEngine.apply(d.id, modified)
        print("display \(d.id) (\(d.name)): set → \(err == .success ? "success" : "错误 \(err.rawValue)")")
        if args.verbose, let now = GammaEngine.read(d.id) { print("  回读：\(GammaEngine.summary(now))") }
    }
    if hold > 0 {
        Thread.sleep(forTimeInterval: hold)
        for (id, base) in baselines {
            if let base { _ = GammaEngine.apply(id, base) }
        }
        print("已恢复基线表")
    } else if !args.noRestore {
        print("（未指定 --hold，效果保持；用 gamma reset 或等待进程退出后检查是否残留）")
    }
}

func cmdGammaReset() {
    CGDisplayRestoreColorSyncSettings()
    print("已调用 CGDisplayRestoreColorSyncSettings()")
}

func cmdFilterStatus(_ args: Args) {
    let fb = FilterBridge(category: args.int("category") ?? 1)
    func mark(_ ok: Bool) -> String { ok ? "✓" : "✗" }
    print("类别 \(fb.category)  MediaAccessibility dlopen: \(fb.handle != nil ? "✓" : "✗")  可用(enable+type): \(mark(fb.available))")
    print("  \(mark(fb.getEnabled != nil)) GetCategoryEnabled      \(mark(fb.setEnabled != nil)) SetCategoryEnabled")
    print("  \(mark(fb.getType != nil)) GetType                   \(mark(fb.setType != nil)) SetType")
    print("  \(mark(fb.getGray != nil)) GetGrayscaleIntensity      \(mark(fb.setGray != nil)) SetGrayscaleIntensity")
    print("  \(mark(fb.getTintHue != nil)) GetSingleColorHue        \(mark(fb.setTintHue != nil)) SetSingleColorHue")
    print("  \(mark(fb.getTintIntensity != nil)) GetSingleColorIntensity \(mark(fb.setTintIntensity != nil)) SetSingleColorIntensity")
    print("  \(mark(fb.getWarmth != nil)) GetWarmthIntensity        \(mark(fb.setWarmth != nil)) SetWarmthIntensity")
    print("  \(mark(fb.getRWP != nil)) GetReduceWhitePoint         \(mark(fb.setRWP != nil)) SetReduceWhitePoint")
    print("  \(mark(fb.suspend != nil)) SuspendNotifications        \(mark(fb.copyCategories != nil)) CopyCategoriesForCurrentPlatform")
    print("当前状态：\n  " + fb.describe(fb.snapshot()).replacingOccurrences(of: "\n", with: "\n  "))
    if args.verbose {
        print("导出常量：")
        for k in ["kMADisplayFilterPrefCategoryEnabledKey", "kMADisplayFilterPrefTypeKey",
                  "kMADisplayFilterPrefGrayscaleCorrectionIntensityKey", "kMADisplayFilterPrefSingleColorHueKey",
                  "kMADisplayFilterPrefSingleColorIntensityKey", "kMADisplayFilterPrefReduceWhitePointIntensityKey",
                  "kMADisplayFilterPrefRedColorCorrectionIntensityKey"] {
            print("  \(k) = \(FilterBridge.keyConstant(k) ?? "(未解析)")")
        }
        for k in ["kMADisplayFilterPrefGrayscaleIntensityMin", "kMADisplayFilterPrefGrayscaleIntensityMax",
                  "kMADisplayFilterPrefSingleColorIntensityMin", "kMADisplayFilterPrefSingleColorIntensityMax",
                  "kMADisplayFilterPrefWarmthIntensityMin", "kMADisplayFilterPrefWarmthIntensityMax",
                  "kMADisplayFilterPrefReduceWhitePointIntensityMin", "kMADisplayFilterPrefReduceWhitePointIntensityMax"] {
            if let c = FilterBridge.numberConstant(k) {
                print(String(format: "  %@ = f32 %.4f / f64 %.4f", k, c.f32, c.f64))
            }
        }
    }
}

func cmdFilterSet(_ args: Args) {
    let fb = FilterBridge(category: args.int("category") ?? 1)
    guard fb.available else { fail("MediaAccessibility 私有符号不可用") }
    let before = fb.snapshot()
    print("之前（类别 \(fb.category)）：\n  " + fb.describe(before).replacingOccurrences(of: "\n", with: "\n  "))

    var touched: Set<String> = []
    if let g = args.options["gray"].flatMap(Double.init) { fb.setGray?(g); touched.insert("gray") }
    if let h = args.options["tint-hue"].flatMap(Double.init) { fb.setTintHue?(h); touched.insert("tintHue") }
    if let i = args.options["tint-intensity"].flatMap(Double.init) { fb.setTintIntensity?(i); touched.insert("tintIntensity") }
    if let w = args.options["warmth"].flatMap(Double.init) { fb.setWarmth?(w); touched.insert("warmth") }
    if let r = args.options["rwp"].flatMap(Double.init) { fb.setRWP?(r); touched.insert("rwp") }
    var type = before.type
    if args.options["gray"] != nil { type |= FilterBridge.typeGrayscale }
    if args.options["tint-hue"] != nil || args.options["tint-intensity"] != nil { type |= FilterBridge.typeTint }
    if let t = args.int("type") { type = t }
    fb.setType?(fb.category, type)
    let enabled = args.options["enabled"].flatMap { $0 == "1" || $0 == "true" } ?? true
    fb.setEnabled?(fb.category, enabled)

    let after = fb.snapshot()
    print("之后：\n  " + fb.describe(after).replacingOccurrences(of: "\n", with: "\n  "))

    let hold = args.hold
    if hold > 0 {
        Thread.sleep(forTimeInterval: hold)
        fb.restore(before, touched: touched)
        print("已恢复：\n  " + fb.describe(fb.snapshot()).replacingOccurrences(of: "\n", with: "\n  "))
    } else if !args.noRestore {
        print("（未指定 --hold，状态保持；用 filter off 关闭）")
    }
}

func cmdFilterOff(_ args: Args) {
    let fb = FilterBridge(category: args.int("category") ?? 1)
    guard fb.available else { fail("MediaAccessibility 私有符号不可用") }
    fb.setEnabled?(fb.category, false)
    print("已关闭类别 \(fb.category)：\n  " + fb.describe(fb.snapshot()).replacingOccurrences(of: "\n", with: "\n  "))
}

func cmdFilterCategories() {
    let fb = FilterBridge()
    guard let fn = fb.copyCategories else { fail("CopyCategoriesForCurrentPlatform 不可用") }
    let obj = fn()?.takeRetainedValue()
    print(obj.map { CFCopyDescription($0) as String? ?? "?" } ?? "(返回 nil)")
}

/// 对每个类别写入「关闭」以暴露偏好键前缀（类别名），原本开启的会立即开回去
func cmdFilterDiscover() {
    let known = Set([Int32](repeating: 0, count: 0))
    _ = known
    for cat: Int32 in 1...5 {
        let fb = FilterBridge(category: cat)
        guard fb.available else { fail("MediaAccessibility 私有符号不可用") }
        let before = fb.snapshot()
        fb.suspend?(false)
        fb.setEnabled?(cat, false)
        let keys = FilterBridge.prefKeys().filter { $0.contains("CategoryEnabled") || $0.contains("Type") }
        print("  category \(cat): enabled=\(before.enabled) type=\(before.type)")
        print("      keys: \(keys)")
        if before.enabled { fb.setEnabled?(cat, true) }
    }
}

func cmdBrightness(_ action: String, _ args: Args) {
    for d in selectDisplays(args) {
        switch action {
        case "get":
            print("display \(d.id) (\(d.name)): brightness=\(Brightness.get(d.id).map { String(format: "%.3f", $0) } ?? "n/a")")
        case "set":
            guard let v = args.options["value"].flatMap(Float.init) else { fail("需要 --value 0..1") }
            print("display \(d.id) (\(d.name)): set \(v) → \(Brightness.set(d.id, v) ? "success" : "失败")")
        default:
            fail("未知 brightness 动作 \(action)")
        }
    }
}

func cmdProbe() {
    cmdDisplays()
    print("\n== 伽马表 ==")
    cmdGammaGet(Args([]))
    print("\n== 色彩滤镜 ==")
    cmdFilterStatus(Args(["--verbose"]))
    print("\n== 偏好域 \(FilterBridge.domain) ==")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    p.arguments = ["read", FilterBridge.domain as String]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
    try? p.run(); p.waitUntilExit()
    print(String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
}

// MARK: - 演示：逐个切换模式并在屏幕顶部显示标签（肉眼对比用）

final class DemoLabel {
    private let panel: NSPanel
    private let text: NSTextField

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 70),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        text = NSTextField(labelWithString: "")
        text.alignment = .center
        text.font = .systemFont(ofSize: 24, weight: .semibold)
        text.textColor = .white
        text.wantsLayer = true
        text.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        text.layer?.cornerRadius = 16
        text.frame = NSRect(x: 0, y: 0, width: 480, height: 70)
        panel.contentView?.addSubview(text)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - 240, y: f.maxY - 110))
        }
        panel.orderFrontRegardless()
    }

    func show(_ s: String) { text.stringValue = s }
}

var demoCleanup: (() -> Void)?

func cmdDemo(_ args: Args) {
    let per = args.flags.contains("quick") ? 1.0 : args.double("hold", 6)   // 每步秒数
    _ = NSApplication.shared
    let label = DemoLabel()
    let displays = activeDisplays()
    guard !displays.isEmpty else { fail("没有显示器") }
    let baselines = displays.map { ($0.id, GammaEngine.read($0.id)) }
    let color = FilterBridge(category: 1), reduceWhite = FilterBridge(category: 3), warmth = FilterBridge(category: 4)
    let savedColor = color.snapshot(), savedRW = reduceWhite.snapshot(), savedWarmth = warmth.snapshot()

    func restoreAll() {
        for (id, base) in baselines { if let base { _ = GammaEngine.apply(id, base) } }
        color.restore(savedColor, touched: ["gray"])
        reduceWhite.restore(savedRW, touched: ["rwp"])
        warmth.restore(savedWarmth, touched: ["warmth"])
    }
    demoCleanup = {
        restoreAll()
        label.show("已恢复原始显示状态")
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        exit(0)
    }
    signal(SIGINT) { _ in demoCleanup?() }
    signal(SIGTERM) { _ in demoCleanup?() }

    func gamma(kelvin: Double, white: Double, contrast: Double) {
        for (id, base) in baselines {
            if let base { _ = GammaEngine.apply(id, GammaEngine.modify(base, kelvin: kelvin, white: white, contrast: contrast)) }
        }
    }
    func gray(_ intensity: Double) {
        color.setGray?(intensity)
        color.setType?(color.category, FilterBridge.typeGrayscale)
        color.setEnabled?(color.category, true)
    }

    let steps: [(String, () -> Void)] = [
        ("① 阅读模式 · 暖色 4000K / 亮度 85%", { gamma(kelvin: 4000, white: 0.85, contrast: 1.0) }),
        ("② 阅读模式 · 暗屏 45%（低于硬件最低亮度）", { gamma(kelvin: 6500, white: 0.45, contrast: 1.0) }),
        ("③ 墨水屏 · 纯灰度 100%", { gray(1.0) }),
        ("④ 墨水屏 · 部分灰度 50%", { gray(0.5) }),
        ("⑤ 墨水屏 · 纸质感（灰度 + 5200K 暖色 + 微增对比）", { gray(1.0); gamma(kelvin: 5200, white: 0.9, contrast: 1.1) }),
        ("⑥ 系统暖色滤镜 · 强度 60%（探测）", { warmth.setWarmth?(0.6); warmth.setEnabled?(warmth.category, true) }),
        ("⑦ 系统降低白点 · 强度 60%（探测）", { reduceWhite.setRWP?(0.6); reduceWhite.setEnabled?(reduceWhite.category, true) }),
    ]

    print("每步 \(Int(per)) 秒，共 \(steps.count) 步；Ctrl-C 可随时恢复并退出")
    for (title, apply) in steps {
        print("  \(title)")
        label.show(title)
        apply()
        RunLoop.main.run(until: Date().addingTimeInterval(per))
        restoreAll()
    }
    label.show("演示结束，已恢复原始显示状态")
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    print("完成，已恢复原始显示状态")
}

// MARK: - 入口

let argv = Array(CommandLine.arguments.dropFirst())
guard argv.count >= 1 else { usage() }
let group = argv[0]
let action = argv.count > 1 && !argv[1].hasPrefix("--") ? argv[1] : ""
let args = Args(argv.count > (action.isEmpty ? 1 : 2) ? Array(argv.dropFirst(action.isEmpty ? 1 : 2)) : [])

switch group {
case "displays": cmdDisplays()
case "gamma":
    switch action {
    case "get": cmdGammaGet(args)
    case "set": cmdGammaSet(args)
    case "reset": cmdGammaReset()
    default: usage()
    }
case "filter":
    switch action {
    case "status": cmdFilterStatus(args)
    case "set": cmdFilterSet(args)
    case "off": cmdFilterOff(args)
    case "categories": cmdFilterCategories()
    case "discover": cmdFilterDiscover()
    default: usage()
    }
case "brightness": cmdBrightness(action, args)
case "demo": cmdDemo(args)
case "probe": cmdProbe()
default: usage()
}
