import AppKit
import CoreGraphics
import ServiceManagement

// MARK: - 自检（无 UI）：InkMode --selftest

enum SelfTest {
    static func run() -> Bool {
        var pass = 0, total = 0
        func check(_ name: String, _ ok: Bool) {
            total += 1
            if ok { pass += 1; print("  ✓ \(name)") } else { print("  ✗ \(name)") }
        }
        print("InkMode 自检")

        // 1. 色温系数
        let neutral = GammaEngine.kelvinScale(6500)
        check("6500K 为中性 (1,1,1)", abs(neutral.0 - 1) < 1e-6 && abs(neutral.1 - 1) < 1e-6 && abs(neutral.2 - 1) < 1e-6)
        let warm = GammaEngine.kelvinScale(4000)
        check("4000K：蓝通道衰减大于绿通道", warm.2 < warm.1 && warm.1 < 1)
        let cool = GammaEngine.kelvinScale(10000)
        check("10000K：红通道衰减", cool.0 < 1 && cool.0 < cool.2)

        // 2. 伽马叠加
        let base = GammaTable.linear()
        let dim = GammaEngine.modify(base, GammaAdjustment(kelvin: 6500, whiteLevel: 0.5, contrast: 1))
        check("白电平 0.5 → 末端 0.5、起点 0", abs(dim.r.last! - 0.5) < 1e-3 && abs(dim.r.first!) < 1e-6)
        let ct = GammaEngine.modify(base, GammaAdjustment(kelvin: 6500, whiteLevel: 1, contrast: 1.4))
        check("对比度 1.4 被钳制在 [0,1]", ct.r.allSatisfy { $0 >= 0 && $0 <= 1 } && ct.r.first! == 0)
        let mixed = GammaEngine.interpolate(base, dim, 0.5)
        check("插值中点 ≈ 0.75", abs(mixed.r.last! - 0.75) < 1e-3)

        // 3. 设置序列化
        var s = AppSettings()
        s.activeMode = .einkPaper
        s.displays["d1"] = DisplaySettings(included: false, whiteScale: 0.7, kelvinOffset: -300)
        let data = try! JSONEncoder().encode(s)
        let back = try! JSONDecoder().decode(AppSettings.self, from: data)
        check("设置 Codable 往返一致", back == s)
        var json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        json["futureKey"] = 42
        let back2 = try? JSONDecoder().decode(AppSettings.self, from: try! JSONSerialization.data(withJSONObject: json))
        check("设置容忍未知字段（前向兼容）", back2 != nil)

        // 4. 预设范围
        for kind in DisplayModeKind.allCases {
            let p = Preset.default(for: kind)
            let ok = (2000...10000).contains(p.kelvin) && (0.3...1).contains(p.whiteLevel)
                && (0.8...1.4).contains(p.contrast) && (p.grayscale == 0 || (0.25...1).contains(p.grayscale))
            check("预设「\(kind.title)」参数在范围内", ok)
        }

        // 5. 显示器与引擎（环境相关）
        let displays = DisplayManager.shared.displays
        check("至少一块显示器且标识非空", !displays.isEmpty && displays.allSatisfy { !$0.identity.isEmpty })
        check("伽马表可读", displays.allSatisfy { GammaEngine.read($0.id) != nil })
        check("色彩滤镜私有符号可用", FilterEngine.shared.available)

        print("\n\(pass)/\(total) 项通过")
        return pass == total
    }
}

// MARK: - 诊断：InkMode --probe

enum Probe {
    static func run() {
        print("InkMode 诊断  \(ProcessInfo.processInfo.operatingSystemVersionString)\n")
        print("== 显示器 ==")
        for d in DisplayManager.shared.displays {
            let t = GammaEngine.read(d.id)
            let b = BrightnessEngine.shared.get(d.id)
            print("  id=\(d.id)  \(d.title)  \(Int(d.bounds.width))×\(Int(d.bounds.height))")
            print("     identity=\(d.identity)  伽马容量=\(d.gammaCapacity)")
            print("     伽马表(0/中/末): \(t.map { GammaEngine.summary($0) } ?? "不可读")   硬件亮度: \(b.map { String(format: "%.2f", $0) } ?? "n/a")")
        }
        print("\n== 引擎 ==")
        print("  \(FilterEngine.shared.statusText)")
        print("  硬件亮度：\(BrightnessEngine.shared.available ? "可用" : "不可用")")
        if LoginItem.isAvailable {
            print("  开机启动：\(SMAppService.mainApp.status == .enabled ? "已开启" : "未开启")")
        }
        let s = SettingsStore.shared.settings
        print("\n== 当前设置 ==")
        print("  模式=\(s.activeMode.title)  平滑过渡=\(s.smoothTransitions)  启动恢复=\(s.resumeOnLaunch)")
        let p = s.displayedPreset
        print(String(format: "  色温=%.0fK 白电平=%.0f%% 对比度=%.2f 灰度=%@ 硬件亮度=%@",
                     p.kelvin, p.whiteLevel * 100, p.contrast,
                     p.grayscale == 0 ? "关" : String(format: "%.0f%%", p.grayscale * 100),
                     p.usesHardwareBrightness ? String(format: "%.0f%%", p.hardwareBrightness * 100) : "否"))
    }
}
