import Foundation

// MARK: - 模式

enum DisplayModeKind: String, Codable, CaseIterable {
    case off, reading, einkGray, einkPaper, custom

    var title: String {
        switch self {
        case .off: return "关闭"
        case .reading: return "阅读模式"
        case .einkGray: return "墨水屏 · 纯灰"
        case .einkPaper: return "墨水屏 · 纸感"
        case .custom: return "自定义"
        }
    }

    /// 菜单栏图标（SF Symbol）
    var symbolName: String {
        switch self {
        case .off: return "circle"
        case .reading: return "book"
        case .einkGray, .einkPaper: return "circle.lefthalf.filled"
        case .custom: return "slider.horizontal.3"
        }
    }
}

// MARK: - 预设

/// 模式预设：伽马表参数（按显示器生效）+ 系统级灰度滤镜（所有显示器生效）
struct Preset: Codable, Equatable {
    var kelvin: Double = 6500          // 2000–10000
    var whiteLevel: Double = 1.0       // 0.3–1.0 白电平（软件调光，可低于硬件最低亮度）
    var contrast: Double = 1.0         // 0.8–1.4
    var grayscale: Double = 0.0        // 0 = 关闭；0.25–1.0 = 灰度强度
    var usesHardwareBrightness: Bool = false
    var hardwareBrightness: Double = 0.6

    static let reading = Preset(kelvin: 4000, whiteLevel: 0.85)
    static let einkGray = Preset(kelvin: 6500, whiteLevel: 0.95, contrast: 1.1, grayscale: 1.0)
    static let einkPaper = Preset(kelvin: 5200, whiteLevel: 0.9, contrast: 1.1, grayscale: 1.0)
    static let custom = Preset(kelvin: 5000, whiteLevel: 0.9, contrast: 1.05, grayscale: 0.6)

    static func `default`(for kind: DisplayModeKind) -> Preset {
        switch kind {
        case .off: return Preset()
        case .reading: return .reading
        case .einkGray: return .einkGray
        case .einkPaper: return .einkPaper
        case .custom: return .custom
        }
    }

    /// 是否需要改伽马表
    var wantsGamma: Bool { abs(kelvin - 6500) > 1 || whiteLevel < 0.999 || abs(contrast - 1) > 0.001 }
}

// MARK: - 按显示器配置

struct DisplaySettings: Codable, Equatable {
    var included: Bool = true
    var whiteScale: Double = 1.0          // 0.4–1.0 亮度微调
    var kelvinOffset: Int = 0             // -1500…1500 色温微调
    var hardwareBrightness: Double = 0.6  // 启用硬件亮度时的目标值
}

// MARK: - 全局设置

struct AppSettings: Codable, Equatable {
    var version = 1
    var activeMode: DisplayModeKind = .off
    var resumeOnLaunch = true
    var smoothTransitions = true
    var launchAtLogin = false
    var reading: Preset = .reading
    var einkGray: Preset = .einkGray
    var einkPaper: Preset = .einkPaper
    var custom: Preset = .custom
    var displays: [String: DisplaySettings] = [:]

    func preset(for kind: DisplayModeKind) -> Preset? {
        switch kind {
        case .off: return nil
        case .reading: return reading
        case .einkGray: return einkGray
        case .einkPaper: return einkPaper
        case .custom: return custom
        }
    }

    mutating func setPreset(_ p: Preset, for kind: DisplayModeKind) {
        switch kind {
        case .off: break
        case .reading: reading = p
        case .einkGray: einkGray = p
        case .einkPaper: einkPaper = p
        case .custom: custom = p
        }
    }

    /// 面板上显示/编辑的预设：关闭状态下编辑的是"自定义"
    var displayedPreset: Preset { preset(for: activeMode) ?? custom }

    func displaySettings(for identity: String) -> DisplaySettings { displays[identity] ?? DisplaySettings() }

    mutating func setDisplaySettings(_ s: DisplaySettings, for identity: String) { displays[identity] = s }
}

// MARK: - 持久化

final class SettingsStore {
    static let shared = SettingsStore()
    private let key = "InkMode.settings"
    private let defaults: UserDefaults
    private(set) var settings: AppSettings
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = s
        } else {
            settings = AppSettings()
        }
    }

    func update(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        save()
        onChange?()
    }

    func save() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: key) }
    }
}
