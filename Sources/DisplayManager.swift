import AppKit
import CoreGraphics

struct DisplayInfo: Equatable {
    let id: CGDirectDisplayID
    let name: String
    let bounds: CGRect
    let isMain: Bool
    let isBuiltin: Bool
    let identity: String
    let gammaCapacity: UInt32

    var title: String {
        var t = name
        if isMain { t += "（主屏）" }
        t += isBuiltin ? " · 内置" : " · 外接"
        return t
    }

    /// 稳定标识：厂商-型号-序列号；取不到时退回名称
    static func identity(for id: CGDirectDisplayID, name: String) -> String {
        let vendor = CGDisplayVendorNumber(id), model = CGDisplayModelNumber(id), serial = CGDisplaySerialNumber(id)
        if vendor != 0 || model != 0 || serial != 0 { return "display-\(vendor)-\(model)-\(serial)" }
        return "name-\(name)"
    }
}

/// 枚举活动显示器，并在显示器配置变化 / 唤醒时通知
final class DisplayManager {
    static let shared = DisplayManager()
    var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private(set) var displays: [DisplayInfo] = []

    init() {
        refresh()
        register()
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func refresh() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            if !displays.isEmpty { displays = []; onChange?() }
            return
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return }
        var names: [CGDirectDisplayID: String] = [:]
        for s in NSScreen.screens {
            if let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[num.uint32Value] = s.localizedName
            }
        }
        let new = ids.prefix(Int(count)).map { id -> DisplayInfo in
            let name = names[id] ?? "显示器 \(id)"
            return DisplayInfo(id: id,
                               name: name,
                               bounds: CGDisplayBounds(id),
                               isMain: CGDisplayIsMain(id) != 0,
                               isBuiltin: CGDisplayIsBuiltin(id) != 0,
                               identity: DisplayInfo.identity(for: id, name: name),
                               gammaCapacity: CGDisplayGammaTableCapacity(id))
        }
        guard new != displays else { return }
        displays = new
        onChange?()
    }

    private func register() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                        object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // 唤醒后显示器表可能还没就绪，稍等再刷新
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self?.refresh() }
            })
        }
        // 显示器重配置（热插拔、分辨率变化）结束时刷新
        CGDisplayRegisterReconfigurationCallback({ _, flags, userInfo in
            guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
            let me = Unmanaged<DisplayManager>.fromOpaque(userInfo).takeUnretainedValue()
            DispatchQueue.main.async { me.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }
}
