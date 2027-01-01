import Foundation

/// 作品模型，字段与 `WorkshopItem.fromSteam`（lib/src/models/workshop_item.dart）对齐。
struct WorkshopItem: Identifiable, Hashable {
    let id: String
    let title: String
    let previewUrl: String
    let description: String
    let fileSize: Int64
    let creatorId: String
    let creator: String
    let updatedAt: Int
    let tags: [String]

    init(
        id: String,
        title: String,
        previewUrl: String = "",
        description: String = "",
        fileSize: Int64 = 0,
        creatorId: String = "",
        creator: String = "",
        updatedAt: Int = 0,
        tags: [String] = []
    ) {
        self.id = id
        self.title = title
        self.previewUrl = previewUrl
        self.description = description
        self.fileSize = fileSize
        self.creatorId = creatorId
        self.creator = creator
        self.updatedAt = updatedAt
        self.tags = tags
    }

    /// 预览图缩放：只改写 images.steamusercontent.com 上不带 query 的原始地址
    static func workshopPreviewUrl(_ original: String, size: Int = 540) -> String {
        guard !original.isEmpty,
              let comps = URLComponents(string: original),
              comps.scheme == "https",
              comps.host == "images.steamusercontent.com",
              comps.query == nil,
              comps.fragment == nil,
              comps.user == nil,
              comps.password == nil,
              comps.port == 443 || comps.port == nil else {
            return original
        }
        return "\(original)?ima=fit&impolicy=Letterbox&imw=\(size)&imh=\(size)&letterbox=false"
    }

    static func formatMB(_ bytes: Int64) -> String {
        if bytes < 0 { return "体积未知" }
        if bytes > 0 && bytes < 50000 { return "<0.1 MB" }
        let mb = Double(bytes) / 1_000_000.0
        return String(format: "%.1f MB", mb)
    }

    var preview: String { Self.workshopPreviewUrl(previewUrl) }
    var type: String { tags.first { wfTypes[$0] != nil } ?? "作品" }
    var resolutionTag: String? { tags.first { wfResolutions[$0] != nil } }
    var resolution: String? { resolutionTag.flatMap { wfResolutions[$0] } }
    var formattedSize: String { fileSize <= 0 ? "体积未知" : Self.formatMB(fileSize) }

    var steamPageURL: URL? {
        URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")
    }

    /// 4096×2160 这类分辨率在卡片右上角显示的角标
    var badge: String? {
        switch resolutionTag {
        case "3840 x 2160", "Portrait 2160 x 3840": return "4K"
        case "2560 x 1440", "Portrait 1440 x 2560": return "1440p"
        case "1920 x 1080", "Portrait 1080 x 1920": return "1080p"
        case "1280 x 720", "Portrait 720 x 1280": return "720p"
        default: return nil
        }
    }
}

// MARK: - Mapping from Steam payloads

enum WorkshopParsing {
    static func fromSteam(_ json: [String: Any], creators: [String: String] = [:]) -> WorkshopItem {
        let id = stringValue(json["publishedfileid"])
        let title = (json["title"] as? String) ?? "未命名作品"
        let previewUrl = (json["preview_url"] as? String) ?? ""
        let description = (json["short_description"] as? String) ?? (json["description"] as? String) ?? ""

        var size: Int64 = 0
        if let number = json["file_size"] as? NSNumber {
            size = number.int64Value
        } else if let text = json["file_size"] as? String, let parsed = Int64(text) {
            size = parsed
        }

        let creatorId = stringValue(json["creator"])
        let creatorName = (json["creator_name"] as? String) ?? creators[creatorId] ?? creatorId

        var updatedAt = 0
        if let number = json["time_updated"] as? NSNumber {
            updatedAt = number.intValue
        } else if let text = json["time_updated"] as? String, let parsed = Int(text) {
            updatedAt = parsed
        }

        var tags: [String] = []
        if let rawTags = json["tags"] as? [[String: Any]] {
            tags = rawTags.compactMap { tag in
                if let text = tag["tag"] as? String, !text.isEmpty { return text }
                return nil
            }
        } else if let rawTags = json["tags"] as? [String] {
            tags = rawTags
        }

        return WorkshopItem(
            id: id,
            title: title,
            previewUrl: previewUrl,
            description: description,
            fileSize: size,
            creatorId: creatorId,
            creator: creatorName,
            updatedAt: updatedAt,
            tags: tags
        )
    }

    static func stringValue(_ any: Any?) -> String {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text) }
        return nil
    }
}
