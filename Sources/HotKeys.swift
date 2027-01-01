import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Carbon 全局快捷键（RegisterEventHotKey），无需辅助功能权限
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var installed = false

    private init() {}

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        installIfNeeded()
        handlers[id] = handler
        if let ref = refs[id] {
            UnregisterEventHotKey(ref)
            refs[id] = nil
        }
        let hotKeyID = EventHotKeyID(signature: 0x494E4B4D, id: id)   // 'INKM'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[id] = ref }
    }

    func unregisterAll() {
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        handlers.removeAll()
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            HotKeyCenter.shared.dispatch(hotKeyID.id)
            return noErr
        }, 1, &type, nil, nil)
    }

    private func dispatch(_ id: UInt32) { handlers[id]?() }

    /// 快捷键组合：⌃⌥⌘
    static var defaultModifiers: UInt32 { UInt32(controlKey | optionKey | cmdKey) }
}

/// 开机启动（macOS 13+ SMAppService）
enum LoginItem {
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }
    static var enabled: Bool { isAvailable && SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        guard isAvailable else { return }
        Task {
            do {
                if on { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() }
            } catch {
                NSLog("InkMode: 设置登录项失败：\(error)")
            }
        }
    }
}
