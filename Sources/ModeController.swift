import CoreGraphics
import Foundation

/// 把当前模式落到各引擎：灰度滤镜（系统级）+ 伽马表（按显示器）+ 可选硬件亮度
final class ModeController {
    static let shared = ModeController()
    private init() {}

    var settings: AppSettings { SettingsStore.shared.settings }

    func applyCurrent(animated: Bool = true) {
        let s = settings
        let preset = s.preset(for: s.activeMode)
        let animated = animated && s.smoothTransitions

        // 1. 灰度滤镜：系统级，所有显示器
        if let p = preset, p.grayscale > 0 {
            FilterEngine.shared.setGrayscale(on: true, intensity: p.grayscale)
        } else {
            FilterEngine.shared.restoreOriginal()
        }

        // 2. 伽马表 + 硬件亮度：按显示器
        var adjs: [CGDirectDisplayID: GammaAdjustment?] = [:]
        for d in DisplayManager.shared.displays {
            let ds = s.displaySettings(for: d.identity)
            if let p = preset, ds.included {
                let kelvin = min(max(p.kelvin + Double(ds.kelvinOffset), 2000), 10000)
                let white = min(max(p.whiteLevel * ds.whiteScale, 0.2), 1.0)
                adjs[d.id] = p.wantsGamma ? GammaAdjustment(kelvin: kelvin, whiteLevel: white, contrast: p.contrast) : nil
                if p.usesHardwareBrightness {
                    BrightnessEngine.shared.set(d.id, Float(ds.hardwareBrightness))
                } else {
                    BrightnessEngine.shared.restoreDisplay(d.id)
                }
            } else {
                adjs[d.id] = nil
                BrightnessEngine.shared.restoreDisplay(d.id)
            }
        }
        GammaEngine.shared.applyAll(adjs, animated: animated)
    }

    /// 周期重申伽马表（Night Shift、其它软件、显示器重配置都可能覆盖它）
    func reassert() { GammaEngine.shared.reassert() }

    /// 退出时恢复一切
    func restoreAll() {
        GammaEngine.shared.resetAll()
        FilterEngine.shared.restoreOriginal()
        BrightnessEngine.shared.restoreOriginal()
    }

    /// 面板状态行
    var summary: String {
        var parts = [FilterEngine.shared.statusText]
        if let d = DisplayManager.shared.displays.first(where: { !$0.isBuiltin }) {
            _ = d
            parts.append("外接屏若开了 HDR，伽马可能不生效")
        }
        if !BrightnessEngine.shared.available { parts.append("硬件亮度不可用") }
        return parts.joined(separator: " · ")
    }
}
