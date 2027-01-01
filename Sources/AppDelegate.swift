import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var panel: PanelViewController!
    private var reassertTimer: Timer?
    private var settings: AppSettings { SettingsStore.shared.settings }

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-ui"), i + 1 < args.count {
            Self.renderUI(to: args[i + 1])
            return
        }

        DisplayManager.shared.onChange = { [weak self] in self?.displaysChanged() }
        SettingsStore.shared.onChange = { [weak self] in
            self?.panel?.reload()
            self?.updateIcon()
        }
        setupStatusItem()
        setupPopover()
        setupHotkeys()
        setupTimer()
        panel.reload()

        if settings.resumeOnLaunch, settings.activeMode != .off {
            ModeController.shared.applyCurrent(animated: false)
        }
        if args.contains("--show") { showPopover() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ModeController.shared.restoreAll()
    }

    // MARK: - 菜单栏与面板

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.toolTip = "InkMode"
        }
        updateIcon()
    }

    private func updateIcon() {
        guard statusItem != nil else { return }
        let image = NSImage(systemSymbolName: settings.activeMode.symbolName, accessibilityDescription: settings.activeMode.title)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.image?.size = NSSize(width: 16, height: 16)
    }

    private func setupPopover() {
        panel = PanelViewController()
        popover = NSPopover()
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.animates = true
    }

    @objc private func statusItemClicked() {
        if popover.isShown { popover.performClose(nil) } else { showPopover() }
    }

    private func showPopover() {
        panel.reload()
        NSApp.activate(ignoringOtherApps: true)
        if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func displaysChanged() {
        ModeController.shared.applyCurrent(animated: false)
        panel?.rebuildDisplays()
        panel?.reload()
    }

    // MARK: - 快捷键

    private func setupHotkeys() {
        let mods = HotKeyCenter.defaultModifiers
        HotKeyCenter.shared.register(id: 1, keyCode: UInt32(kVK_ANSI_E), modifiers: mods) { [weak self] in self?.toggle(.einkGray) }
        HotKeyCenter.shared.register(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: mods) { [weak self] in self?.toggle(.reading) }
        HotKeyCenter.shared.register(id: 3, keyCode: UInt32(kVK_ANSI_0), modifiers: mods) { [weak self] in self?.toggle(.off) }
    }

    private func toggle(_ kind: DisplayModeKind) {
        SettingsStore.shared.update { s in
            s.activeMode = (kind == .off || s.activeMode == kind) ? .off : kind
        }
        ModeController.shared.applyCurrent()
    }

    // MARK: - 重申

    private func setupTimer() {
        reassertTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            ModeController.shared.reassert()
        }
    }

    // MARK: - 离屏渲染（QC）

    static func renderUI(to path: String) {
        let vc = PanelViewController()
        _ = vc.view
        vc.reload()
        let size = vc.preferredContentSize
        // 原生控件需要窗口/appearance 上下文，文字需要直接绘制路径：离屏窗口 + displayIgnoringOpacity
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = vc.view
        vc.view.layoutSubtreeIfNeeded()
        let bounds = vc.view.bounds
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale),
                                         pixelsHigh: Int(bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        rep.size = bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSAppearance.current = NSApp.effectiveAppearance
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            vc.view.displayIgnoringOpacity(bounds, in: ctx)
        }
        NSAppearance.current = nil
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("UI 渲染完成：\(path)  \(Int(bounds.width))×\(Int(bounds.height))")
        }
        exit(0)
    }
}
