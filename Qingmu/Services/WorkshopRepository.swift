import Foundation

struct WorkshopPage {
    let items: [WorkshopItem]
    let pages: Int
}

enum WorkshopError: LocalizedError {
    case format(String)
    case network(String)
    case apiKey(String)

    var errorDescription: String? {
        switch self {
        case .format(let message), .network(let message), .apiKey(let message):
            return message
        }
    }
}

/// 工坊数据来源。两条通路：
/// 1. **API 模式**（设置里填了 Steam Web API Key）：走 `api.steampowered.com` 的
///    `IPublishedFileService/QueryFiles`，不需要访问 `steamcommunity.com`，适合直连不上社区网页的网络。
/// 2. **社区网页模式**（默认，与原版一致）：解析 `steamcommunity.com/workshop/browse` 的
///    `valve-ssr-data` SSR 数据，无需 API Key，但要求能访问 `steamcommunity.com`。
struct WorkshopRepository {
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    private static let unknownFormat = "未能读取工坊结果，请重试或更换排序"
    private static let unknownNetwork = "无法加载工坊列表，请检查浏览网络后重试"

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Browse dispatch

    func browse(query: String, filters: Filters, sort: Ranking, page: Int, perPage: Int = 50, apiKey: String = "") async throws -> WorkshopPage {
        guard !filters.isEmpty else {
            return WorkshopPage(items: [], pages: 0)
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            return try await browseViaAPI(query: query, filters: filters, sort: sort, page: page, perPage: perPage, apiKey: key)
        }
        return try await browseViaWeb(query: query, filters: filters, sort: sort, page: page, perPage: perPage)
    }

    // MARK: - API mode (api.steampowered.com)

    /// IPublishedFileService/QueryFiles 的 query_type：
    /// 0 RankedByVote、1 RankedByPublicationDate、2 RankedByTrend、9 RankedByTotalUniqueSubscriptions、
    /// 11 RankedByVotesUp、12 RankedByTextSearch
    private static func apiQueryType(for sort: Ranking, hasQuery: Bool) -> Int {
        if hasQuery { return 12 }
        switch sort {
        case .rating: return 0
        case .year, .month, .week, .day: return 2
        case .latest: return 1
        case .votes: return 11
        case .subscribers: return 9
        }
    }

    private func browseViaAPI(query: String, filters: Filters, sort: Ranking, page: Int, perPage: Int, apiKey: String) async throws -> WorkshopPage {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryType = Self.apiQueryType(for: sort, hasQuery: !trimmedQuery.isEmpty)

        var components = URLComponents(string: "https://api.steampowered.com/IPublishedFileService/QueryFiles/v1/")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "query_type", value: "\(queryType)"),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "numperpage", value: "\(perPage)"),
            URLQueryItem(name: "appid", value: "431960"),
            URLQueryItem(name: "creator_appid", value: "431960"),
            URLQueryItem(name: "filetype", value: "0"),
            URLQueryItem(name: "match_all_tags", value: "false"),
            URLQueryItem(name: "return_tags", value: "true"),
            URLQueryItem(name: "return_previews", value: "true"),
            URLQueryItem(name: "return_short_description", value: "true"),
            URLQueryItem(name: "return_metadata", value: "true"),
            URLQueryItem(name: "return_vote_data", value: "false")
        ]
        // 只在趋势排序时传 days；标签筛选放本地过滤以保证与原版语义一致
        if queryType == 2, let days = sort.days {
            items.append(URLQueryItem(name: "days", value: "\(days)"))
        }
        if !trimmedQuery.isEmpty {
            items.append(URLQueryItem(name: "search_text", value: trimmedQuery))
        }
        components.queryItems = items

        guard let url = components.url else {
            throw WorkshopError.network(Self.unknownNetwork)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WorkshopError.network(Self.unknownNetwork)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WorkshopError.apiKey("Steam API Key 无效或未生效，请到「设置 → Steam API Key」检查")
        }
        guard (200...299).contains(http.statusCode) else {
            throw WorkshopError.network(Self.unknownNetwork)
        }

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = root["response"] as? [String: Any] else {
            throw WorkshopError.format(Self.unknownFormat)
        }
        let rows = payload["publishedfiledetails"] as? [[String: Any]] ?? []
        let total = WorkshopParsing.intValue(payload["total"]) ?? rows.count
        let pages = max(1, Int(ceil(Double(max(total, 1)) / Double(max(perPage, 1)))))

        let filteredRows = rows.filter { row in
            if let consumer = WorkshopParsing.intValue(row["consumer_appid"] ?? row["consumer_app_id"]), consumer != 431960 {
                return false
            }
            if let banned = row["banned"] as? Bool, banned { return false }
            return true
        }

        // 补全作者昵称（best-effort，失败就显示 SteamID）
        let creatorIDs = Array(Set(filteredRows.compactMap { row -> String? in
            let id = WorkshopParsing.stringValue(row["creator"])
            return id.isEmpty ? nil : id
        })).prefix(80)
        let creatorMap = (try? await fetchPlayerNames(steamIDs: Array(creatorIDs), apiKey: apiKey)) ?? [:]

        var result: [WorkshopItem] = []
        for row in filteredRows {
            let item = WorkshopParsing.fromSteam(row, creators: creatorMap)
            if filters.accepts(item.tags) {
                result.append(item)
            }
        }
        return WorkshopPage(items: result, pages: pages)
    }

    private func fetchPlayerNames(steamIDs: [String], apiKey: String) async throws -> [String: String] {
        guard !steamIDs.isEmpty else { return [:] }
        var components = URLComponents(string: "https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v2/")!
        components.queryItems = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "steamids", value: steamIDs.joined(separator: ","))
        ]
        guard let url = components.url else { return [:] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let (data, _) = try await session.data(for: request)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let players = response["players"] as? [[String: Any]] else {
            return [:]
        }
        var names: [String: String] = [:]
        for player in players {
            if let sid = player["steamid"] as? String, let persona = player["personaname"] as? String {
                names[sid] = persona
            }
        }
        return names
    }

    // MARK: - Web mode (steamcommunity.com)

    func browseViaWeb(query: String, filters: Filters, sort: Ranking, page: Int, perPage: Int) async throws -> WorkshopPage {
        var components = URLComponents(string: "https://steamcommunity.com/workshop/browse/")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "appid", value: "431960"),
            URLQueryItem(name: "p", value: "\(page)"),
            URLQueryItem(name: "num_per_page", value: "\(perPage)"),
            URLQueryItem(name: "l", value: "schinese"),
            URLQueryItem(name: "browsesort", value: sort.key)
        ]
        if let days = sort.days {
            items.append(URLQueryItem(name: "days", value: "\(days)"))
        }
        if !query.isEmpty {
            items.append(URLQueryItem(name: "searchtext", value: query))
        }
        for tag in filters.requiredTags {
            items.append(URLQueryItem(name: "requiredtags[]", value: tag))
        }
        for tag in filters.excludedTags {
            items.append(URLQueryItem(name: "excludedtags[]", value: tag))
        }
        components.queryItems = items

        guard let url = components.url else {
            throw WorkshopError.network(Self.unknownNetwork)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw WorkshopError.network(Self.unknownNetwork)
        }
        let html = String(data: data, encoding: .utf8) ?? ""
        return try Self.parseBrowse(html: html, sort: sort, page: page, filters: filters)
    }

    static func parseBrowse(html: String, sort: Ranking, page: Int, filters: Filters) throws -> WorkshopPage {
        guard let raw = firstMatch(in: html, pattern: "<script[^>]+id=\"valve-ssr-data\"[^>]*>([\\s\\S]*?)</script>"),
              let root = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              let renderContext = root["renderContext"] as? [String: Any] else {
            throw WorkshopError.format(unknownFormat)
        }

        var queryData: [String: Any]?
        if let text = renderContext["queryData"] as? String {
            queryData = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        } else if let dict = renderContext["queryData"] as? [String: Any] {
            queryData = dict
        }
        guard let queries = queryData?["queries"] as? [[String: Any]] else {
            throw WorkshopError.format(unknownFormat)
        }

        for query in queries {
            guard let key = query["queryKey"] as? [Any],
                  key.count >= 2,
                  (key[0] as? String) == "workshop_browse",
                  let args = key[1] as? [String: Any] else { continue }
            guard WorkshopParsing.intValue(args["appid"]) == 431960,
                  (args["browse_sort"] as? String) == sort.key,
                  WorkshopParsing.intValue(args["page"]) == page else { continue }
            if let days = sort.days, WorkshopParsing.intValue(args["trend_days"]) != days { continue }
            guard let state = query["state"] as? [String: Any],
                  let data = state["data"] as? [String: Any],
                  WorkshopParsing.intValue(data["eresult"]) == 1 else { continue }

            let rows = data["results"] as? [[String: Any]] ?? []
            let totalPages = WorkshopParsing.intValue(data["total_pages"]) ?? page

            var creators: [String: String] = [:]
            for creator in (data["creator_player_link_details"] as? [[String: Any]]) ?? [] {
                if let person = creator["public_data"] as? [String: Any],
                   let name = person["persona_name"] as? String {
                    let steamId = WorkshopParsing.stringValue(person["steamid"])
                    if !steamId.isEmpty { creators[steamId] = name }
                }
            }

            var result: [WorkshopItem] = []
            for row in rows {
                guard WorkshopParsing.intValue(row["consumer_appid"]) == 431960 else { continue }
                if let banned = row["banned"] as? Bool, banned { continue }
                let item = WorkshopParsing.fromSteam(row, creators: creators)
                if filters.accepts(item.tags) {
                    result.append(item)
                }
            }
            return WorkshopPage(items: result, pages: totalPages)
        }

        throw WorkshopError.format(unknownFormat)
    }

    // MARK: - Description

    func description(id: String, apiKey: String = "") async throws -> String {
        // 优先用 API（api.steampowered.com，直连可达且不需 Key 也能调详情接口）
        if let apiText = try? await descriptionViaAPI(id: id), !apiText.isEmpty {
            return apiText
        }
        if let webText = try? await descriptionViaWeb(id: id), !webText.isEmpty {
            return webText
        }
        return ""
    }

    private func descriptionViaAPI(id: String) async throws -> String {
        guard let url = URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/") else {
            return ""
        }
        let bodyString = "itemcount=1&publishedfileids%5B0%5D=\(id)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let responseDict = root["response"] as? [String: Any],
              let details = responseDict["publishedfiledetails"] as? [[String: Any]],
              let first = details.first else {
            return ""
        }
        let bbcode = first["description"] as? String ?? ""
        return Self.cleanBBCode(bbcode)
    }

    private func descriptionViaWeb(id: String) async throws -> String {
        var components = URLComponents(string: "https://steamcommunity.com/sharedfiles/filedetails/")!
        components.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "l", value: "schinese")
        ]
        guard let url = components.url else { return "" }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return ""
        }
        let html = String(data: data, encoding: .utf8) ?? ""
        return Self.parseDescription(html: html)
    }

    /// 把 Steam 简介里的 BBCode 转成纯文本
    static func cleanBBCode(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "[*]", with: "\n• ")
        // 去掉 url / img 之类标签本身，保留标签内文字
        text = replaceRegex(text, pattern: "\\[img\\][^\\[]*\\[/img\\]", with: "")
        text = replaceRegex(text, pattern: "\\[/?[a-zA-Z0-9*]+(?:=[^\\]]*)?\\]", with: "")
        text = replaceRegex(text, pattern: "\\n{3,}", with: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从作品详情页抓出 `#highlightContent` / `.workshopItemDescription` 的正文，
    /// `<br>` 转换行，去掉标签并还原实体（对应 `WorkshopRepository._decodeDescription`）。
    static func parseDescription(html: String) -> String {
        guard let start = findDescriptionDivStart(in: html) else { return "" }
        guard let inner = extractDivContent(html, from: start) else { return "" }

        var text = inner
        text = replaceRegex(text, pattern: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "")
        text = replaceRegex(text, pattern: "(?i)<br\\s*/?>", with: "\n")
        text = replaceRegex(text, pattern: "<[^>]+>", with: "")
        text = decodeEntities(text)
        text = replaceRegex(text, pattern: "\\n[ \\t]*(\\n[ \\t]*)+", with: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func findDescriptionDivStart(in html: String) -> String.Index? {
        var marker: Range<String.Index>?
        if let r = html.range(of: "id=\"highlightContent\"") {
            marker = r
        } else if let r = html.range(of: "class=\"workshopItemDescription\"") {
            marker = r
        }
        guard let markerRange = marker else { return nil }
        guard let divRange = html.range(of: "<div", options: .backwards, range: html.startIndex..<markerRange.lowerBound) else {
            return nil
        }
        return divRange.lowerBound
    }

    private static func extractDivContent(_ html: String, from start: String.Index) -> String? {
        var cursor = start
        var depth = 0
        var contentStart: String.Index?

        while cursor < html.endIndex {
            guard let open = html[cursor...].firstIndex(of: "<"),
                  let close = html[open...].firstIndex(of: ">") else { break }
            let tagEnd = html.index(after: close)
            let tag = html[open..<tagEnd].lowercased()

            if tag.hasPrefix("<div") {
                let next = tag.dropFirst(4).first
                if next == ">" || next == " " || next == "\n" || next == "\t" || next == "/" {
                    depth += 1
                    if depth == 1 { contentStart = tagEnd }
                }
            } else if tag.hasPrefix("</div") {
                depth -= 1
                if depth == 0, let begin = contentStart {
                    return String(html[begin..<open])
                }
            }
            cursor = tagEnd
        }
        return nil
    }

    // MARK: - Small helpers

    static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range), match.numberOfRanges > 1 else {
            return nil
        }
        let captured = match.range(at: 1)
        guard captured.location != NSNotFound else { return nil }
        return ns.substring(with: captured)
    }

    static func replaceRegex(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        let named: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&amp;", "&")
        ]
        for (entity, value) in named {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        result = decodeNumericEntities(result, pattern: "&#(\\d+);", radix: 10)
        result = decodeNumericEntities(result, pattern: "&#[xX]([0-9a-fA-F]+);", radix: 16)
        return result
    }

    private static func decodeNumericEntities(_ text: String, pattern: String, radix: Int) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let digits = ns.substring(with: match.range(at: 1))
            guard let code = Int(digits, radix: radix), let scalar = Unicode.Scalar(code) else { continue }
            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: String(Character(scalar)))
            }
        }
        return result
    }
}
