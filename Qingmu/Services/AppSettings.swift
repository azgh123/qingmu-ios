import SwiftUI
import Combine

enum AppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var label: String {
        switch self {
        case .system: return "系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
}

enum BrowseModeSetting: String {
    case infinite
    case paged

    var label: String {
        switch self {
        case .infinite: return "无限滚动"
        case .paged: return "分页"
        }
    }
}

/// 本地设置（UserDefaults），对应 Android 版的 appearanceGet / layoutGet / usageNotice。
@MainActor
final class AppSettings: ObservableObject {
    static let noticeRevision = 2

    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    /// 竖屏每行：2 / 3 / 4
    @Published var portraitColumns: Int {
        didSet { defaults.set(portraitColumns, forKey: Keys.portraitColumns) }
    }

    /// 横屏每行：2 ... 6
    @Published var landscapeColumns: Int {
        didSet { defaults.set(landscapeColumns, forKey: Keys.landscapeColumns) }
    }

    @Published var browseMode: BrowseModeSetting {
        didSet { defaults.set(browseMode.rawValue, forKey: Keys.browseMode) }
    }

    /// Steam Web API Key：填了之后工坊列表走 api.steampowered.com 直连；留空走社区网页
    @Published var steamAPIKey: String {
        didSet { defaults.set(steamAPIKey, forKey: Keys.steamAPIKey) }
    }

    /// 电脑壁纸视频服务器的局域网地址（如 10.60.252.124 或 http://10.60.252.124:18765）
    @Published var pcServerInput: String {
        didSet { defaults.set(pcServerInput, forKey: Keys.pcServerInput) }
    }

    @Published private(set) var noticeAccepted: Bool

    private let defaults: UserDefaults

    private enum Keys {
        static let appearance = "settings.appearance"
        static let portraitColumns = "settings.portraitColumns"
        static let landscapeColumns = "settings.landscapeColumns"
        static let browseMode = "settings.browseMode"
        static let noticeRevision = "settings.noticeRevision"
        static let steamAPIKey = "settings.steamAPIKey"
        static let pcServerInput = "settings.pcServerInput"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system

        let portrait = defaults.integer(forKey: Keys.portraitColumns)
        self.portraitColumns = [2, 3, 4].contains(portrait) ? portrait : 3

        let landscape = defaults.integer(forKey: Keys.landscapeColumns)
        self.landscapeColumns = [2, 3, 4, 5, 6].contains(landscape) ? landscape : 4

        self.browseMode = BrowseModeSetting(rawValue: defaults.string(forKey: Keys.browseMode) ?? "") ?? .infinite
        self.steamAPIKey = defaults.string(forKey: Keys.steamAPIKey) ?? ""
        self.pcServerInput = defaults.string(forKey: Keys.pcServerInput) ?? "10.60.252.124"
        self.noticeAccepted = defaults.integer(forKey: Keys.noticeRevision) >= AppSettings.noticeRevision
    }

    func acceptNotice() {
        defaults.set(AppSettings.noticeRevision, forKey: Keys.noticeRevision)
        noticeAccepted = true
    }

    var trimmedAPIKey: String {
        steamAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
