import CoreGraphics
import Foundation

struct GammaTable: Equatable {
    var r: [Float]
    var g: [Float]
    var b: [Float]

    /// 线性恒等表
    static func linear(samples: Int = 256) -> GammaTable {
        let v = (0..<samples).map { Float($0) / Float(samples - 1) }
        return GammaTable(r: v, g: v, b: v)
    }
}

/// 伽马表调整量（作用于 ColorSync 基线表之上）
struct GammaAdjustment: Equatable {
    var kelvin: Double
    var whiteLevel: Double
    var contrast: Double
}

/// 伽马表引擎：公开 CoreGraphics API，按显示器独立生效，无需权限。
/// 进程退出即恢复基线（崩溃安全），因此需要常驻并周期性重申。
final class GammaEngine {
    static let shared = GammaEngine()
    private var baselines: [CGDirectDisplayID: GammaTable] = [:]
    private var targets: [CGDirectDisplayID: GammaTable] = [:]
    private var animation: Timer?

    private init() {}

    func captureBaselineIfNeeded(_ id: CGDirectDisplayID) {
        guard baselines[id] == nil, let t = Self.read(id) else { return }
        baselines[id] = t
    }

    func forget(_ id: CGDirectDisplayID) {
        baselines[id] = nil
        targets[id] = nil
    }

    /// 为多块显示器同时设置目标表；adj 为 nil 表示恢复该显示器的基线
    func applyAll(_ adjs: [CGDirectDisplayID: GammaAdjustment?], animated: Bool) {
        animation?.invalidate()
        animation = nil
        var plan: [(id: CGDirectDisplayID, from: GammaTable, to: GammaTable)] = []
        for (id, adj) in adjs {
            captureBaselineIfNeeded(id)
            guard let base = baselines[id] else { continue }
            let target = adj.map { Self.modify(base, $0) } ?? base
            targets[id] = target
            guard animated, let current = Self.read(id), current != target else {
                _ = Self.write(id, target)
                continue
            }
            plan.append((id, current, target))
        }
        guard !plan.isEmpty else { return }
        let steps = 24
        var step = 0
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { t in
            step += 1
            let p = Float(step) / Float(steps)
            let eased = p * p * (3 - 2 * p)
            for item in plan { _ = GammaEngine.write(item.id, GammaEngine.interpolate(item.from, item.to, eased)) }
            if step >= steps { t.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = timer
    }

    func resetAll() {
        animation?.invalidate()
        animation = nil
        for (id, base) in baselines {
            targets[id] = base
            _ = Self.write(id, base)
        }
    }

    /// 立即重写目标表（对抗 Night Shift / 其它软件 / 显示器重配置）
    func reassert() {
        for (id, t) in targets { _ = Self.write(id, t) }
    }

    // MARK: - 计算

    static func modify(_ base: GammaTable, _ adj: GammaAdjustment) -> GammaTable {
        let (kr, kg, kb) = kelvinScale(adj.kelvin)
        func f(_ x: Float, _ k: Double) -> Float {
            var v = Double(x) * k * adj.whiteLevel
            v = (v - 0.5) * adj.contrast + 0.5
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

    static func interpolate(_ a: GammaTable, _ b: GammaTable, _ t: Float) -> GammaTable {
        func mix(_ arr: [Float], _ other: [Float]) -> [Float] {
            let n = arr.count
            return (0..<n).map { i in
                let j = min(Int(Double(i) / Double(max(n, 1)) * Double(other.count)), other.count - 1)
                return arr[i] + (other[j] - arr[i]) * t
            }
        }
        return GammaTable(r: mix(a.r, b.r), g: mix(a.g, b.g), b: mix(a.b, b.b))
    }

    // MARK: - 读写（公开 API）

    static func read(_ id: CGDirectDisplayID) -> GammaTable? {
        let cap = CGDisplayGammaTableCapacity(id)
        guard cap > 0 else { return nil }
        var r = [Float](repeating: 0, count: Int(cap)), g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, cap, &r, &g, &b, &n) == .success, n > 1 else { return nil }
        return GammaTable(r: Array(r.prefix(Int(n))), g: Array(g.prefix(Int(n))), b: Array(b.prefix(Int(n))))
    }

    @discardableResult
    static func write(_ id: CGDirectDisplayID, _ t: GammaTable) -> CGError {
        CGSetDisplayTransferByTable(id, UInt32(t.r.count), t.r, t.g, t.b)
    }

    /// 采样摘要（诊断用）
    static func summary(_ t: GammaTable) -> String {
        let n = t.r.count
        let idx = [0, n / 2, n - 1]
        return idx.map { String(format: "(%.2f,%.2f,%.2f)", t.r[$0], t.g[$0], t.b[$0]) }.joined(separator: " ")
    }
}
