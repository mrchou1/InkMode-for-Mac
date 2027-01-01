import Foundation

/// 系统级"色彩滤镜"（私有 MediaAccessibility，dlsym 运行时解析）。
/// 用于灰度 / 部分灰度：所有显示器同时生效，HDR 内容同样生效，无需权限。
/// 偏好是持久化的，所以退出前必须恢复到本进程修改前的状态。
final class FilterEngine {
    static let shared = FilterEngine()
    static let framework = "/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility"

    struct State: Equatable {
        var enabled: Bool
        var type: Int32      // 1 灰度, 2 红/绿, 4 绿/红, 8 蓝/黄, 16 色调（单选）
        var gray: Double     // 灰度强度 0.25–1.0
    }

    private typealias GetEnabled = @convention(c) (Int32) -> Bool
    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Void
    private typealias GetType = @convention(c) (Int32) -> Int32
    private typealias SetType = @convention(c) (Int32, Int32) -> Void
    private typealias GetD = @convention(c) () -> Double
    private typealias SetD = @convention(c) (Double) -> Void

    private let getEnabled: GetEnabled?
    private let setEnabled: SetEnabled?
    private let getType: GetType?
    private let setType: SetType?
    private let getGray: GetD?
    private let setGray: SetD?
    private var original: State?
    private(set) var modified = false

    /// 关键符号是否全部可用
    let available: Bool

    private init() {
        let handle = dlopen(Self.framework, RTLD_NOW)
        func sym<T>(_ name: String) -> T? {
            guard let handle, let p = dlsym(handle, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        getEnabled = sym("MADisplayFilterPrefGetCategoryEnabled")
        setEnabled = sym("MADisplayFilterPrefSetCategoryEnabled")
        getType = sym("MADisplayFilterPrefGetType")
        setType = sym("MADisplayFilterPrefSetType")
        getGray = sym("MADisplayFilterPrefGetGrayscaleCorrectionIntensity")
        setGray = sym("MADisplayFilterPrefSetGrayscaleCorrectionIntensity")
        available = getEnabled != nil && setEnabled != nil && getType != nil && setType != nil && getGray != nil && setGray != nil
    }

    func state() -> State {
        State(enabled: getEnabled?(1) ?? false, type: getType?(1) ?? 0, gray: getGray?() ?? 1)
    }

    func setGrayscale(on: Bool, intensity: Double) {
        guard available else { return }
        if original == nil { original = state() }
        setGray?(intensity)
        if on { setType?(1, 1) }
        setEnabled?(1, on)
        modified = true
    }

    /// 恢复到本进程修改前的状态（只在修改过时执行）
    func restoreOriginal() {
        guard modified, let o = original, available else { return }
        setGray?(o.gray)
        setType?(1, o.type)
        setEnabled?(1, o.enabled)
        modified = false
    }

    var statusText: String {
        guard available else { return "⚠️ 色彩滤镜不可用：私有符号缺失（灰度不生效，伽马仍可用）" }
        let s = state()
        return "色彩滤镜 \(s.enabled ? "开" : "关") · 灰度 \(Int((s.gray * 100).rounded()))%"
    }
}
