import CoreGraphics
import Foundation

/// 内置屏硬件亮度（私有 DisplayServices），仅在预设启用"硬件亮度"时使用
final class BrightnessEngine {
    static let shared = BrightnessEngine()
    static let framework = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getFn: GetFn?
    private let setFn: SetFn?
    private var originals: [CGDirectDisplayID: Float] = [:]
    private(set) var modified = false

    private init() {
        let handle = dlopen(Self.framework, RTLD_NOW)
        func sym<T>(_ name: String) -> T? {
            guard let handle, let p = dlsym(handle, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        getFn = sym("DisplayServicesGetBrightness")
        setFn = sym("DisplayServicesSetBrightness")
    }

    var available: Bool { getFn != nil && setFn != nil }

    func get(_ id: CGDirectDisplayID) -> Float? {
        guard let getFn else { return nil }
        var v: Float = 0
        return getFn(id, &v) == 0 ? v : nil
    }

    func set(_ id: CGDirectDisplayID, _ value: Float) {
        guard let setFn else { return }
        if originals[id] == nil, let o = get(id) { originals[id] = o }
        _ = setFn(id, value)
        modified = true
    }

    func restoreDisplay(_ id: CGDirectDisplayID) {
        guard let o = originals[id], let setFn else { return }
        _ = setFn(id, o)
        originals[id] = nil
    }

    func restoreOriginal() {
        for (id, v) in originals { _ = setFn?(id, v) }
        originals.removeAll()
        modified = false
    }
}
