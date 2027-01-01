import AppKit

/// 菜单栏弹出面板（纯 AppKit 程序化布局）
final class PanelViewController: NSViewController {
    private let width: CGFloat = 380
    private var updating = false
    private var settings: AppSettings { SettingsStore.shared.settings }

    private var rootStack: NSStackView!
    private var modePopup: NSPopUpButton!
    private var statusLabel: NSTextField!
    private var presetCaption: NSTextField!
    private var resetButton: NSButton!
    private var kelvinSlider: NSSlider!, whiteSlider: NSSlider!, contrastSlider: NSSlider!, graySlider: NSSlider!
    private var kelvinValue: NSTextField!, whiteValue: NSTextField!, contrastValue: NSTextField!, grayValue: NSTextField!
    private var hwCheck: NSButton!, hwSlider: NSSlider!, hwValue: NSTextField!
    private var displaysStack: NSStackView!
    private var displayRows: [Int: DisplayRow] = [:]
    private var loginCheck: NSButton!, resumeCheck: NSButton!, smoothCheck: NSButton!

    private struct DisplayRow {
        let check: NSButton
        let whiteSlider: NSSlider
        let whiteValue: NSTextField
        let kelvinSlider: NSSlider
        let kelvinValue: NSTextField
    }

    // MARK: - 生命周期

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
        view = root
        build(in: root)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reload()
    }

    // MARK: - 构建

    private func build(in root: NSView) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        rootStack = stack

        // 标题 + 模式选择
        modePopup = NSPopUpButton()
        modePopup.addItems(withTitles: DisplayModeKind.allCases.map(\.title))
        modePopup.target = self
        modePopup.action = #selector(modeChanged)
        modePopup.setContentHuggingPriority(.required, for: .horizontal)
        modePopup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let titleRow = hStack([label("InkMode", bold: true, size: 15), modePopup])
        titleRow.spacing = 8
        titleRow.alignment = .centerY
        addRow(titleRow)

        statusLabel = label("", size: 11, color: .secondaryLabelColor)
        addRow(statusLabel)
        stack.setCustomSpacing(2, after: statusLabel)

        // 效果参数
        let presetCaptionRow = captionRow()
        addRow(presetCaptionRow)

        (kelvinSlider, kelvinValue) = addSlider(to: stack, title: "色温", min: 2000, max: 10000, action: #selector(kelvinChanged))
        (whiteSlider, whiteValue) = addSlider(to: stack, title: "亮度", min: 30, max: 100, action: #selector(whiteChanged))
        (contrastSlider, contrastValue) = addSlider(to: stack, title: "对比度", min: 80, max: 140, action: #selector(contrastChanged))
        (graySlider, grayValue) = addSlider(to: stack, title: "灰度强度", min: 0, max: 100, action: #selector(grayChanged))

        hwCheck = NSButton(checkboxWithTitle: "同时调节硬件亮度", target: self, action: #selector(hwToggle))
        hwCheck.font = NSFont.systemFont(ofSize: 12)
        (hwSlider, hwValue) = makeSlider(min: 20, max: 100, action: #selector(hwChanged))
        let hwRow = hStack([hwCheck, hwSlider, hwValue])
        hwRow.spacing = 8
        hwRow.alignment = .centerY
        addRow(hwRow)

        // 显示器
        addRow(sectionLabel("显示器", note: "灰度为系统级，对所有屏幕生效；色温/亮度可按屏幕单独调"))
        displaysStack = NSStackView()
        displaysStack.orientation = .vertical
        displaysStack.alignment = .leading
        displaysStack.spacing = 4
        addRow(displaysStack)

        // 选项
        addRow(sectionLabel("选项", note: nil))
        loginCheck = NSButton(checkboxWithTitle: "开机自动启动", target: self, action: #selector(loginChanged))
        resumeCheck = NSButton(checkboxWithTitle: "启动时恢复上次的模式", target: self, action: #selector(resumeChanged))
        smoothCheck = NSButton(checkboxWithTitle: "切换模式时平滑过渡", target: self, action: #selector(smoothChanged))
        let options = vStack([loginCheck, resumeCheck, smoothCheck])
        options.alignment = .leading
        options.spacing = 2
        addRow(options)

        // 底部
        addRow(label("快捷键：⌃⌥⌘E 墨水屏 · ⌃⌥⌘R 阅读 · ⌃⌥⌘0 关闭", size: 11, color: .secondaryLabelColor))
        let version = label("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1") · 退出后会恢复原始显示", size: 11, color: .tertiaryLabelColor)
        let quit = NSButton(title: "退出", target: self, action: #selector(quit))
        quit.bezelStyle = .rounded
        quit.controlSize = .small
        let bottom = hStack([version, NSView(), quit])
        bottom.spacing = 8
        bottom.alignment = .centerY
        bottom.arrangedSubviews[1].setContentHuggingPriority(.init(1), for: .horizontal)
        addRow(bottom)

        rebuildDisplays()
    }

    private func captionRow() -> NSStackView {
        presetCaption = label("效果参数", bold: true, size: 11, color: .secondaryLabelColor)
        resetButton = NSButton(title: "恢复默认", target: self, action: #selector(resetPreset))
        resetButton.bezelStyle = .rounded
        resetButton.controlSize = .small
        resetButton.font = NSFont.systemFont(ofSize: 11)
        let row = hStack([presetCaption, NSView(), resetButton])
        row.spacing = 8
        row.alignment = .centerY
        row.arrangedSubviews[1].setContentHuggingPriority(.init(1), for: .horizontal)
        return row
    }

    private func hStack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        s.alignment = .centerY
        return s
    }

    private func vStack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        return s
    }

    /// 加入纵向栈并拉满栈宽（NSStackView 的 .width 对齐不可靠，显式约束）
    private func addRow(_ v: NSView, to stack: NSStackView? = nil) {
        let target = stack ?? rootStack!
        target.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: target.widthAnchor).isActive = true
    }

    private func sectionLabel(_ title: String, note: String?) -> NSView {
        let t = label(title, bold: true, size: 11, color: .secondaryLabelColor)
        guard let note else { return hStack([t]) }
        let n = label(note, size: 10, color: .tertiaryLabelColor)
        n.lineBreakMode = .byTruncatingTail
        let row = hStack([t, n])
        row.spacing = 6
        row.alignment = .firstBaseline
        if let first = row.arrangedSubviews.first { first.setContentHuggingPriority(.required, for: .horizontal) }
        if let last = row.arrangedSubviews.last { last.setContentHuggingPriority(.defaultLow, for: .horizontal) }
        return row
    }

    private func label(_ text: String, bold: Bool = false, size: CGFloat = 13, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    private func makeSlider(min: Double, max: Double, action: Selector, tag: Int = 0) -> (NSSlider, NSTextField) {
        let slider = NSSlider(value: 0, minValue: min, maxValue: max, target: self, action: action)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.tag = tag
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let value = NSTextField(labelWithString: "")
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        value.alignment = .right
        value.textColor = .secondaryLabelColor
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.widthAnchor.constraint(equalToConstant: 56).isActive = true
        return (slider, value)
    }

    /// 一行：[标题 60] [滑杆] [数值 56]
    private func addSlider(to stack: NSStackView, title: String, min: Double, max: Double,
                           action: Selector, tag: Int = 0) -> (NSSlider, NSTextField) {
        let (slider, value) = makeSlider(min: min, max: max, action: action, tag: tag)
        let titleField = label(title)
        titleField.alignment = .right
        titleField.setContentHuggingPriority(.required, for: .horizontal)
        titleField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let row = hStack([titleField, slider, value])
        row.spacing = 8
        row.alignment = .centerY
        addRow(row, to: stack)
        return (slider, value)
    }

    // MARK: - 显示器行

    func rebuildDisplays() {
        guard displaysStack != nil else { return }
        updating = true
        defer { updating = false }
        displaysStack.arrangedSubviews.forEach { displaysStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        displayRows.removeAll()
        for (i, d) in DisplayManager.shared.displays.enumerated() {
            let check = NSButton(checkboxWithTitle: d.title, target: self, action: #selector(displayIncludeChanged(_:)))
            check.tag = i
            check.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            addRow(check, to: displaysStack)
            let (ws, wv) = addSlider(to: displaysStack, title: "亮度微调", min: 40, max: 100, action: #selector(displayWhiteChanged(_:)), tag: i)
            let (ks, kv) = addSlider(to: displaysStack, title: "色温偏移", min: -1500, max: 1500, action: #selector(displayKelvinChanged(_:)), tag: i)
            displayRows[i] = DisplayRow(check: check, whiteSlider: ws, whiteValue: wv, kelvinSlider: ks, kelvinValue: kv)
            syncDisplayRow(i, display: d)
        }
        updatePreferredSize()
    }

    private func syncDisplayRow(_ i: Int, display d: DisplayInfo) {
        guard let row = displayRows[i] else { return }
        let ds = settings.displaySettings(for: d.identity)
        row.check.state = ds.included ? .on : .off
        row.whiteSlider.doubleValue = ds.whiteScale * 100
        row.whiteValue.stringValue = "\(Int(ds.whiteScale * 100))%"
        row.kelvinSlider.doubleValue = Double(ds.kelvinOffset)
        row.kelvinValue.stringValue = String(format: "%+d K", ds.kelvinOffset)
        row.whiteSlider.isEnabled = ds.included
        row.kelvinSlider.isEnabled = ds.included
    }

    // MARK: - 同步

    func reload() {
        guard modePopup != nil else { return }
        updating = true
        defer { updating = false }

        let kind = settings.activeMode
        modePopup.selectItem(at: DisplayModeKind.allCases.firstIndex(of: kind) ?? 0)
        let p = settings.displayedPreset
        kelvinSlider.doubleValue = p.kelvin
        kelvinValue.stringValue = "\(Int(p.kelvin)) K"
        whiteSlider.doubleValue = p.whiteLevel * 100
        whiteValue.stringValue = "\(Int(p.whiteLevel * 100))%"
        contrastSlider.doubleValue = p.contrast * 100
        contrastValue.stringValue = String(format: "%.2f", p.contrast)
        graySlider.doubleValue = p.grayscale * 100
        grayValue.stringValue = p.grayscale == 0 ? "关" : "\(Int(p.grayscale * 100))%"
        hwCheck.state = p.usesHardwareBrightness ? .on : .off
        syncHw(p)
        let editedKind: DisplayModeKind = kind == .off ? .custom : kind
        resetButton.isEnabled = p != Preset.default(for: editedKind)
        presetCaption.stringValue = kind == .off ? "效果参数（调整后进入「自定义」）" : "效果参数"
        statusLabel.stringValue = ModeController.shared.summary
        for (i, _) in displayRows {
            if let d = DisplayManager.shared.displays[safe: i] { syncDisplayRow(i, display: d) }
        }
        loginCheck.state = LoginItem.enabled ? .on : .off
        loginCheck.isEnabled = LoginItem.isAvailable
        resumeCheck.state = settings.resumeOnLaunch ? .on : .off
        smoothCheck.state = settings.smoothTransitions ? .on : .off
        updatePreferredSize()
    }

    private func syncHw(_ p: Preset) {
        hwSlider.doubleValue = p.hardwareBrightness * 100
        hwValue.stringValue = String(format: "%.0f%%", p.hardwareBrightness * 100)
        hwSlider.isEnabled = p.usesHardwareBrightness && BrightnessEngine.shared.available
        if !BrightnessEngine.shared.available { hwCheck.title = "同时调节硬件亮度（不可用）" }
    }

    private func updatePreferredSize() {
        let h = rootStack.fittingSize.height + 26
        preferredContentSize = NSSize(width: width, height: max(h, 120))
    }

    // MARK: - 动作：模式与参数

    @objc private func modeChanged() {
        guard !updating else { return }
        let kind = DisplayModeKind.allCases[modePopup.indexOfSelectedItem]
        SettingsStore.shared.update { $0.activeMode = kind }
        ModeController.shared.applyCurrent()
    }

    @objc private func kelvinChanged() {
        editPreset { $0.kelvin = self.kelvinSlider.doubleValue }
        kelvinValue.stringValue = "\(Int(kelvinSlider.doubleValue)) K"
    }

    @objc private func whiteChanged() {
        editPreset { $0.whiteLevel = self.whiteSlider.doubleValue / 100 }
        whiteValue.stringValue = "\(Int(whiteSlider.doubleValue))%"
    }

    @objc private func contrastChanged() {
        editPreset { $0.contrast = self.contrastSlider.doubleValue / 100 }
        contrastValue.stringValue = String(format: "%.2f", contrastSlider.doubleValue / 100)
    }

    @objc private func grayChanged() {
        let v = graySlider.doubleValue
        editPreset { $0.grayscale = v == 0 ? 0 : max(0.25, v / 100) }
        grayValue.stringValue = v == 0 ? "关" : "\(Int(v))%"
    }

    @objc private func hwToggle() {
        let on = hwCheck.state == .on
        editPreset { $0.usesHardwareBrightness = on }
        syncHw(settings.displayedPreset)
    }

    @objc private func hwChanged() {
        editPreset { $0.hardwareBrightness = self.hwSlider.doubleValue / 100 }
        hwValue.stringValue = String(format: "%.0f%%", hwSlider.doubleValue)
    }

    @objc private func resetPreset() {
        guard !updating else { return }
        let kind: DisplayModeKind = settings.activeMode == .off ? .custom : settings.activeMode
        SettingsStore.shared.update { $0.setPreset(.default(for: kind), for: kind) }
        ModeController.shared.applyCurrent()
    }

    /// 编辑当前预设；关闭状态下编辑自动进入「自定义」
    private func editPreset(_ mutate: @escaping (inout Preset) -> Void) {
        guard !updating else { return }
        SettingsStore.shared.update { s in
            if s.activeMode == .off { s.activeMode = .custom }
            var p = s.displayedPreset
            mutate(&p)
            s.setPreset(p, for: s.activeMode)
        }
        ModeController.shared.applyCurrent(animated: false)
    }

    // MARK: - 动作：显示器

    @objc private func displayIncludeChanged(_ sender: NSButton) {
        updateDisplay(sender.tag) { $0.included = sender.state == .on }
    }

    @objc private func displayWhiteChanged(_ sender: NSSlider) {
        updateDisplay(sender.tag) { $0.whiteScale = sender.doubleValue / 100 }
        displayRows[sender.tag]?.whiteValue.stringValue = "\(Int(sender.doubleValue))%"
    }

    @objc private func displayKelvinChanged(_ sender: NSSlider) {
        updateDisplay(sender.tag) { $0.kelvinOffset = Int(sender.doubleValue) }
        displayRows[sender.tag]?.kelvinValue.stringValue = String(format: "%+d K", Int(sender.doubleValue))
    }

    private func updateDisplay(_ index: Int, _ mutate: @escaping (inout DisplaySettings) -> Void) {
        guard !updating, let d = DisplayManager.shared.displays[safe: index] else { return }
        SettingsStore.shared.update { s in
            var ds = s.displaySettings(for: d.identity)
            mutate(&ds)
            s.setDisplaySettings(ds, for: d.identity)
        }
        syncDisplayRow(index, display: d)
        ModeController.shared.applyCurrent(animated: false)
    }

    // MARK: - 动作：选项

    @objc private func loginChanged(_ sender: NSButton) {
        let on = sender.state == .on
        SettingsStore.shared.update { $0.launchAtLogin = on }
        LoginItem.set(on)
    }

    @objc private func resumeChanged(_ sender: NSButton) {
        SettingsStore.shared.update { $0.resumeOnLaunch = sender.state == .on }
    }

    @objc private func smoothChanged(_ sender: NSButton) {
        SettingsStore.shared.update { $0.smoothTransitions = sender.state == .on }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
