import Foundation

// MARK: - Tag dictionaries (ported 1:1 from lib/src/filters.dart)

let wfTypes: [String: String] = [
    "Video": "视频",
    "Scene": "场景",
    "Web": "网页"
]
let wfTypeKeys = ["Video", "Scene", "Web"]

let wfMobileLabel = "兼容移动设备"

let wfRatings: [String: String] = [
    "Everyone": "大众级",
    "Questionable": "家长指导级",
    "Mature": "限制级/成人级"
]
let wfRatingKeys = ["Everyone", "Questionable", "Mature"]

let wfGenres: [String: String] = [
    "Abstract": "抽象",
    "Animal": "动物",
    "Anime": "动漫",
    "Cartoon": "卡通",
    "CGI": "CGI",
    "Cyberpunk": "赛博朋克",
    "Fantasy": "奇幻",
    "Game": "游戏",
    "Girls": "女性",
    "Guys": "男性",
    "Landscape": "风景",
    "Medieval": "中世纪",
    "Memes": "迷因",
    "MMD": "MMD",
    "Music": "音乐",
    "Nature": "自然",
    "Pixel art": "像素画",
    "Relaxing": "放松",
    "Retro": "复古",
    "Sci-Fi": "科幻",
    "Sports": "运动",
    "Technology": "科技",
    "Television": "电视",
    "Vehicle": "交通工具",
    "Unspecified": "未指定类型"
]
let wfGenreKeys = [
    "Abstract", "Animal", "Anime", "Cartoon", "CGI", "Cyberpunk", "Fantasy", "Game",
    "Girls", "Guys", "Landscape", "Medieval", "Memes", "MMD", "Music", "Nature",
    "Pixel art", "Relaxing", "Retro", "Sci-Fi", "Sports", "Technology", "Television",
    "Vehicle", "Unspecified"
]

/// 保持与 Android 版一致的顺序（Dart Map 字面量按插入顺序）
let wfResolutionKeys: [String] = [
    "Standard Definition", "1280 x 720", "1366 x 768", "1920 x 1080", "2560 x 1440", "3840 x 2160",
    "Portrait Standard Definition", "Portrait 720 x 1280", "Portrait 1080 x 1920",
    "Portrait 1440 x 2560", "Portrait 2160 x 3840",
    "Ultrawide Standard Definition", "Ultrawide 2560 x 1080", "Ultrawide 3440 x 1440",
    "Dual Standard Definition", "Dual 3840 x 1080", "Dual 5120 x 1440", "Dual 7680 x 2160",
    "Triple Standard Definition", "Triple 4096 x 768", "Triple 5760 x 1080",
    "Triple 7680 x 1440", "Triple 11520 x 2160",
    "Other resolution", "Dynamic resolution"
]

let wfResolutions: [String: String] = {
    var result: [String: String] = [:]
    let groups: [(prefix: String, label: String, sizes: [String])] = [
        ("", "", ["Standard Definition", "1280 x 720", "1366 x 768", "1920 x 1080", "2560 x 1440", "3840 x 2160"]),
        ("Portrait ", "竖屏 ", ["Standard Definition", "720 x 1280", "1080 x 1920", "1440 x 2560", "2160 x 3840"]),
        ("Ultrawide ", "超宽 ", ["Standard Definition", "2560 x 1080", "3440 x 1440"]),
        ("Dual ", "双屏 ", ["Standard Definition", "3840 x 1080", "5120 x 1440", "7680 x 2160"]),
        ("Triple ", "三屏 ", ["Standard Definition", "4096 x 768", "5760 x 1080", "7680 x 1440", "11520 x 2160"])
    ]
    for group in groups {
        for size in group.sizes {
            let value = group.label
                + size.replacingOccurrences(of: "Standard Definition", with: "标清")
                    .replacingOccurrences(of: " x ", with: " × ")
            result[group.prefix + size] = value
        }
    }
    result["Other resolution"] = "其他分辨率"
    result["Dynamic resolution"] = "动态分辨率"
    return result
}()

/// 一个筛选分组：标题 + 有序标签键 + 标签中文名
struct FilterGroup {
    let title: String
    let keys: [String]
    let labels: [String: String]
}

/// 分组顺序必须与 Android 版一致：类型、年龄分级、分辨率、题材
let wfGroups: [FilterGroup] = [
    FilterGroup(title: "类型", keys: wfTypeKeys, labels: wfTypes),
    FilterGroup(title: "年龄分级", keys: wfRatingKeys, labels: wfRatings),
    FilterGroup(title: "分辨率", keys: wfResolutionKeys, labels: wfResolutions),
    FilterGroup(title: "题材", keys: wfGenreKeys, labels: wfGenres)
]

let wfTagLabels: [String: String] = {
    var labels: [String: String] = [:]
    labels.merge(wfTypes) { a, _ in a }
    labels.merge(wfRatings) { a, _ in a }
    labels.merge(wfGenres) { a, _ in a }
    labels.merge(wfResolutions) { a, _ in a }
    return labels
}()

// MARK: - Ranking

enum Ranking: String, CaseIterable, Identifiable {
    case rating
    case year
    case month
    case week
    case day
    case latest
    case votes
    case subscribers

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rating: return "评分最高"
        case .year: return "最热门（近一年）"
        case .month: return "最热门（近一个月）"
        case .week: return "最热门（近一周）"
        case .day: return "最热门（近一天）"
        case .latest: return "最新"
        case .votes: return "最多赞同"
        case .subscribers: return "最多订阅"
        }
    }

    /// Steam 社区浏览页的 browsesort 取值
    var key: String {
        switch self {
        case .rating: return "toprated"
        case .year, .month, .week, .day: return "trend"
        case .latest: return "mostrecent"
        case .votes: return "mostupvotes"
        case .subscribers: return "totaluniquesubscribers"
        }
    }

    var days: Int? {
        switch self {
        case .year: return 365
        case .month: return 30
        case .week: return 7
        case .day: return 1
        default: return nil
        }
    }

    var shortLabel: String? {
        switch self {
        case .year: return "近一年热门"
        case .month: return "近一月热门"
        case .week: return "近一周热门"
        case .day: return "近一天热门"
        default: return nil
        }
    }
}

// MARK: - Filters

struct Filters: Equatable {
    var selected: Set<String>
    var mobileOnly: Bool

    /// 默认全选：全部类型、大众级 + 家长指导级、全部分辨率、全部题材（与 Android 版 Filters() 一致）
    static let defaultSelected: Set<String> = {
        var set = Set(wfTypes.keys)
        set.insert("Everyone")
        set.insert("Questionable")
        set.formUnion(wfResolutions.keys)
        set.formUnion(wfGenres.keys)
        return set
    }()

    init(selected: Set<String>? = nil, mobileOnly: Bool = false) {
        self.selected = selected ?? Filters.defaultSelected
        self.mobileOnly = mobileOnly
    }

    static var typeGroup: FilterGroup { wfGroups[0] }

    func inGroup(_ group: FilterGroup) -> Set<String> {
        Set(group.keys.filter { selected.contains($0) })
    }

    var onlyWeb: Bool {
        let types = inGroup(Filters.typeGroup)
        return types.count == 1 && selected.contains("Web")
    }

    var isEmpty: Bool {
        if mobileOnly && onlyWeb { return true }
        for group in wfGroups where inGroup(group).isEmpty {
            return true
        }
        return false
    }

    var isEmptyGroupTitle: String? {
        wfGroups.first { inGroup($0).isEmpty }?.title
    }

    var requiredTags: [String] {
        var out: [String] = []
        for group in wfGroups {
            let picked = inGroup(group)
            if picked.count == 1, let single = picked.first {
                out.append(single)
            }
        }
        return out
    }

    var excludedTags: [String] {
        var out: Set<String> = ["Application"]
        if mobileOnly { out.insert("Web") }
        for group in wfGroups {
            let picked = inGroup(group)
            if picked.count > 1 {
                for key in group.keys where !selected.contains(key) {
                    out.insert(key)
                }
            }
        }
        return Array(out)
    }

    func accepts(_ tags: [String]) -> Bool {
        if tags.contains("Application") { return false }
        if mobileOnly && tags.contains("Web") { return false }
        for group in wfGroups {
            let allowed = inGroup(group)
            if allowed.count == group.keys.count { continue }
            if allowed.count == 1 {
                guard let only = allowed.first, tags.contains(only) else { return false }
                continue
            }
            let present = tags.filter { group.labels[$0] != nil }
            if present.isEmpty { return false }
            if !present.allSatisfy({ allowed.contains($0) }) { return false }
        }
        return true
    }

    func withMobile(_ value: Bool) -> Filters {
        var copy = selected
        if value {
            copy.remove("Web")
            if onlyWeb {
                copy.insert("Video")
                copy.insert("Scene")
            }
        }
        return Filters(selected: copy, mobileOnly: value)
    }
}
