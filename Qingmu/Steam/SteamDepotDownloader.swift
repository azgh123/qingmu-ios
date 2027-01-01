import Foundation

enum SteamDownloadError: LocalizedError {
    case itemUnavailable
    case manifestFailed(String)
    case manifestMismatch
    case projectNotFound
    case notVideoType(String)
    case unsupportedFormat(String)
    case videoFileMissing(String)
    case httpStatus(Int)
    case sizeMismatch(String)
    case zipFailed(String)

    var errorDescription: String? {
        switch self {
        case .itemUnavailable: return "作品不可用（可能已下架、被封禁或无权限）"
        case .manifestFailed(let detail):
            return "无法从 Steam CDN 下载文件清单。\(detail.isEmpty ? "当前网络可能连不上 CDN 节点" : "\n" + detail)"
        case .manifestMismatch: return "下载的文件清单校验不匹配"
        case .projectNotFound: return "清单里找不到唯一的 project.json"
        case .notVideoType(let t):
            return "该作品是「\(t.isEmpty ? "未知" : t)」类型，不是视频（Video）类型。iOS 和安卓版都只能把视频类壁纸直接存成 MP4 播放。"
        case .unsupportedFormat(let ext):
            return "作品内视频格式为 .\(ext)，iPhone 原生播放器不支持（支持 mp4 / m4v / mov）"
        case .videoFileMissing(let p): return "作品清单里找不到视频文件「\(p)」"
        case .httpStatus(let code): return "HTTP \(code)"
        case .sizeMismatch(let detail): return "下载校验未通过：\(detail)"
        case .zipFailed(let detail): return "清单解包失败：\(detail)"
        }
    }
}

struct DownloadProgressInfo {
    let stage: String
    let fraction: Double
    let receivedBytes: Int64
    let totalBytes: Int64
}

private struct CDNNode {
    let host: String
    let vhost: String
    let isHTTPS: Bool

    var urlHost: String { vhost.isEmpty ? host : vhost }
}

private struct ManifestChunk {
    let sha: Data
    let crc: UInt32
    let offset: UInt64
    let cbOriginal: Int
    let cbCompressed: Int
}

private struct ManifestFile {
    let name: String
    let size: UInt64
    let shaContent: Data
    let linkTarget: String
    var chunks: [ManifestChunk]

    var isRegular: Bool { linkTarget.isEmpty }
    var normalizedName: String {
        var s = name.replacingOccurrences(of: "\\", with: "/")
        while s.hasPrefix("./") { s = String(s.dropFirst(2)) }
        return s
    }
}

private struct ParsedManifest {
    let depotID: UInt32
    let manifestGID: UInt64
    var files: [ManifestFile]
}

/// 串行保护的下载进度与并发写盘器
private final class DownloadWriterBox: @unchecked Sendable {
    let handle: FileHandle
    let writeLock = NSLock()
    let progressLock = NSLock()
    var writtenBytes: Int64 = 0
    var lastReport = Date.distantPast
    private var isClosed = false

    init(url: URL, size: UInt64) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forUpdating: url)
        try? handle.truncateFile(atOffset: size)
    }

    func writeChunk(_ data: Data, at offset: UInt64) {
        writeLock.lock()
        try? handle.seek(toFileOffset: offset)
        handle.write(data)
        writeLock.unlock()
    }

    func addProgress(_ delta: Int64, report: @escaping (Int64, Bool) -> Void) {
        progressLock.lock()
        writtenBytes += delta
        let current = writtenBytes
        let shouldReport = Date().timeIntervalSince(lastReport) >= 0.12
        if shouldReport { lastReport = Date() }
        progressLock.unlock()
        if shouldReport { report(current, false) }
    }

    func close() {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        try? handle.close()
    }
}

private actor CDNTokenCache {
    private var cache: [String: (token: String, expires: Date)] = [:]

    func token(host: String, cm: SteamCMClient, forceRefresh: Bool = false) async -> String? {
        let now = Date()
        if !forceRefresh, let entry = cache[host], entry.expires.timeIntervalSince(now) > 60 {
            return entry.token
        }
        var body = ProtoWriter()
        body.addVarint(1, 431_960) // depot_id
        body.addString(2, host)     // host_name（注意传的是 host 而不是 vhost）
        body.addVarint(3, 431_960) // app_id
        do {
            let res = try await cm.callService("ContentServerDirectory.GetCDNAuthToken#1", body: body.data, timeoutSeconds: 12)
            guard res.eresult == 1 else { return cache[host]?.token }
            let token = res.fields.string(1)
            let exp = TimeInterval(res.fields.uint(2))
            let expDate = exp > 0 ? Date(timeIntervalSince1970: exp) : now.addingTimeInterval(240)
            if !token.isEmpty {
                cache[host] = (token, expDate)
                return token
            }
            return nil
        } catch {
            return cache[host]?.token
        }
    }
}

/// 按 JavaSteam / 安卓 WallForge VideoDownload 流程实现的工坊视频下载器
final class SteamDepotDownloader: @unchecked Sendable {
    static let appID: UInt32 = 431_960
    private let localHosts: Set<String> = ["dl.steam.clngaa.com", "st.dl.eccdnx.com", "xz.pphimalayanrt.com"]
    private let backupHost = "fastly.cdn.steampipe.steamcontent.com"

    /// CDN 返回的清单本身是一个 ZIP 包（与 JavaSteam ZipInputStream / SteamKit ZipArchive 一致），取出里面的清单二进制
    private func unzipSingleEntry(_ data: Data) throws -> Data {
        func u16(_ offset: Int) -> Int { Int(data[offset]) | (Int(data[offset + 1]) << 8) }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
        }
        guard data.count > 22 else { throw SteamDownloadError.zipFailed("响应太短（\(data.count) 字节，可能不是 zip）") }
        // 从尾部向前找 End of Central Directory 签名 0x06054b50
        var eocd = -1
        let minPos = max(0, data.count - 22 - 65536)
        var i = data.count - 22
        while i >= minPos {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw SteamDownloadError.zipFailed("找不到 ZIP 目录尾（响应开头：\(data.prefix(4).map { String(format: "%02X", $0) }.joined())）") }
        let total = u16(eocd + 10)
        let cdOffset = Int(u32(eocd + 16))
        guard total > 0, cdOffset >= 0, cdOffset + 46 <= data.count else { throw SteamDownloadError.zipFailed("空 ZIP 或目录偏移异常") }

        var pos = cdOffset
        for _ in 0..<total {
            guard pos + 46 <= data.count, u32(pos) == 0x0201_4B50 else { throw SteamDownloadError.zipFailed("ZIP 中央目录损坏") }
            let method = u16(pos + 10)
            let compSize = Int(u32(pos + 20))
            let uncompSize = Int(u32(pos + 24))
            let nameLen = u16(pos + 28)
            let extraLen = u16(pos + 30)
            let commentLen = u16(pos + 32)
            let localOffset = Int(u32(pos + 42))
            pos += 46 + nameLen + extraLen + commentLen
            if uncompSize == 0 { continue }
            guard localOffset + 30 <= data.count, u32(localOffset) == 0x0403_4B50 else { throw SteamDownloadError.zipFailed("ZIP 本地头损坏") }
            let localNameLen = u16(localOffset + 26)
            let localExtraLen = u16(localOffset + 28)
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compSize <= data.count else { throw SteamDownloadError.zipFailed("ZIP 数据越界") }
            let compData = data.subdata(in: dataStart..<(dataStart + compSize))
            if method == 0 {
                return compData.count >= uncompSize ? compData.prefix(uncompSize) : compData
            } else if method == 8 {
                guard let inflated = SteamCrypto.inflate(compData, expectedSize: uncompSize, windowBits: -15) else {
                    throw SteamDownloadError.zipFailed("清单 deflate 解压失败")
                }
                return inflated
            } else {
                throw SteamDownloadError.zipFailed("不支持的 ZIP 压缩方式 \(method)")
            }
        }
        throw SteamDownloadError.zipFailed("ZIP 里没有文件")
    }

    private func describeError(_ error: Error) -> String {
        if let e = error as? SteamDownloadError { return e.localizedDescription }
        if let e = error as? SteamCMError { return e.localizedDescription }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return "网络错误 \(ns.code)" }
        return ns.localizedDescription
    }

    /// 安卓 nearbyCaches 同款：免 Key 的公开 WebAPI 拉国内本地缓存/CDN 节点，补足 CM 目录缺失的节点
    private func fetchNearbyCDNNodes() async -> (secure: [CDNNode], local: [CDNNode]) {
        var secure: [CDNNode] = []
        var local: [CDNNode] = []
        guard let url = URL(string: "https://api.steampowered.com/IContentServerDirectoryService/GetServersForSteamPipe/v1/?cell_id=0&max_servers=60") else {
            return (secure, local)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = json["response"] as? [String: Any],
              let servers = response["servers"] as? [[String: Any]] else {
            return (secure, local)
        }
        for entry in servers {
            let host = entry["host"] as? String ?? ""
            let vhost = entry["vhost"] as? String ?? ""
            let type = entry["type"] as? String ?? ""
            let httpsSupport = entry["https_support"] as? String ?? ""
            let useAsProxy = (entry["use_as_proxy"] as? Bool) ?? false
            let chinaOnly = (entry["steam_china_only"] as? Bool) ?? false
            guard !host.isEmpty, !vhost.isEmpty, host == vhost, !useAsProxy, !chinaOnly else { continue }
            if let apps = entry["allowed_app_ids"] as? [Any], !apps.isEmpty {
                let ids = apps.compactMap { ($0 as? NSNumber)?.uint32Value }
                guard ids.contains(Self.appID) else { continue }
            }
            if httpsSupport == "mandatory" && (type == "SteamCache" || type == "CDN") && host.hasSuffix(".steamcontent.com") {
                secure.append(CDNNode(host: host, vhost: vhost, isHTTPS: true))
            } else if httpsSupport == "unavailable" && type == "CDN" && localHosts.contains(host) {
                local.append(CDNNode(host: host, vhost: vhost, isHTTPS: false))
            }
        }
        return (secure, local)
    }

    private func dedupNodes(_ nodes: [CDNNode]) -> [CDNNode] {
        var seen = Set<String>()
        return nodes.filter { seen.insert("\($0.isHTTPS ? "https" : "http")|\($0.vhost)").inserted }
    }

    private func makeURL(node: CDNNode, command: String, token: String?) -> URL? {
        let scheme = node.isHTTPS ? "https" : "http"
        let port = node.isHTTPS ? "" : ":80"
        var s = "\(scheme)://\(node.urlHost)\(port)/\(command)"
        let raw = (token ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "?"))
        if !raw.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            var items: [String] = []
            for param in raw.split(separator: "&") {
                let kv = param.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(kv[0]).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(kv[0])
                let val = kv.count > 1 ? (String(kv[1]).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(kv[1])) : ""
                items.append("\(key)=\(val)")
            }
            if !items.isEmpty { s += "?" + items.joined(separator: "&") }
        }
        return URL(string: s)
    }

    private func httpData(url: URL, timeout: Double, session: URLSession) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw SteamDownloadError.httpStatus(-1) }
        guard (200..<300).contains(http.statusCode) else {
            throw SteamDownloadError.httpStatus(http.statusCode)
        }
        return data
    }

    /// 解析 DepotManifest（魔数分节 + protobuf ContentManifestPayload/Metadata，支持加密文件名）
    private func parseManifest(_ raw: Data, depotKey: Data, expectedManifestGID: UInt64) throws -> ParsedManifest {
        let mPayload: UInt32 = 0x71F617D0
        let mMeta: UInt32 = 0x1F4812BE
        let mEnd: UInt32 = 0x32C415AB

        var pos = 0
        var payloadData: Data?
        var metaData: Data?

        while pos + 8 <= raw.count {
            guard let magic = readUInt32LE(raw, at: pos), let len = readUInt32LE(raw, at: pos + 4).map(Int.init) else { break }
            pos += 8
            if magic == mEnd { break }
            guard len >= 0, pos + len <= raw.count else { throw SteamDownloadError.manifestFailed("清单分节长度异常") }
            let chunk = raw.subdata(in: pos..<(pos + len))
            pos += len
            if magic == mPayload {
                payloadData = chunk
            } else if magic == mMeta {
                metaData = chunk
            }
        }

        guard let payloadData, let metaData else { throw SteamDownloadError.manifestFailed("清单缺少 payload/metadata 分节") }
        let meta = ProtoDecoder(metaData).decodeAll()
        let depotID = UInt32(meta.uint(1))
        let manifestGID = meta.uint(2)
        let namesEncrypted = meta.uint(4) != 0

        guard manifestGID == expectedManifestGID, depotID == Self.appID else {
            throw SteamDownloadError.manifestMismatch
        }

        func decryptName(_ encoded: String) -> String? {
            let clean = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let bytes = Data(base64Encoded: clean, options: .ignoreUnknownCharacters),
                  bytes.count >= 32, let iv = SteamCrypto.aesECBDecrypt(bytes.subdata(in: 0..<16), key: depotKey),
                  var plain = SteamCrypto.aesCBCDecryptPKCS7(bytes.subdata(in: 16..<bytes.count), key: depotKey, iv: iv) else {
                return nil
            }
            while plain.last == 0 { plain.removeLast() }
            return String(data: plain, encoding: .utf8)
        }

        let pf = ProtoDecoder(payloadData).decodeAll()
        var files: [ManifestFile] = []
        for mappingData in pf.repeatedBytes(1) {
            let fm = ProtoDecoder(mappingData).decodeAll()
            var name = fm.string(1)
            if namesEncrypted {
                guard let decoded = decryptName(name) else {
                    throw SteamDownloadError.manifestFailed("清单文件名解密失败（depot 密钥不匹配）")
                }
                name = decoded
            }
            var chunks: [ManifestChunk] = []
            for cm in fm.repeatedBytes(6) {
                let cf = ProtoDecoder(cm).decodeAll()
                let sha = cf.bytes(1)
                guard !sha.isEmpty else { continue }
                chunks.append(ManifestChunk(
                    sha: sha,
                    crc: cf.fixed32(2),
                    offset: cf.uint(3),
                    cbOriginal: Int(cf.uint(4)),
                    cbCompressed: Int(cf.uint(5))
                ))
            }
            chunks.sort { $0.offset < $1.offset }
            files.append(ManifestFile(
                name: name,
                size: fm.uint(2),
                shaContent: fm.bytes(5),
                linkTarget: fm.string(7),
                chunks: chunks
            ))
        }
        return ParsedManifest(depotID: depotID, manifestGID: manifestGID, files: files)
    }

    /// 下载并解密单个数据块。
    /// nodeStart 决定主节点：前两次尝试固定用同一个主节点，保持 HTTP 长连接复用（最大化吞吐）；
    /// 只有主节点失败后才按 nodeStart+attempt 轮换到备用节点。
    private func fetchChunk(
        _ chunk: ManifestChunk,
        depotKey: Data,
        nodes: [CDNNode],
        nodeStart: Int,
        cache: CDNTokenCache,
        cm: SteamCMClient,
        session: URLSession
    ) async throws -> Data {
        guard !nodes.isEmpty else { throw SteamDownloadError.manifestFailed("无可用 CDN 节点") }
        let shaHex = chunk.sha.map { String(format: "%02x", $0) }.joined()
        let command = "depot/\(Self.appID)/chunk/\(shaHex)"

        var lastError: Error = SteamDownloadError.httpStatus(0)
        for attempt in 0..<5 {
            try Task.checkCancellation()
            let node = nodes[(nodeStart + attempt) % nodes.count]
            let token = await cache.token(host: node.host, cm: cm, forceRefresh: attempt > 0 && attempt % 2 == 0)
            guard let url = makeURL(node: node, command: command, token: token) else { continue }
            do {
                let raw = try await httpData(url: url, timeout: 25, session: session)
                let out = try SteamCrypto.processChunk(compressed: raw, uncompressedLength: chunk.cbOriginal, crc: chunk.crc, depotKey: depotKey)
                return out
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as SteamDownloadError {
                lastError = e
                if case .httpStatus(let code) = e, code == 401 || code == 403 {
                    _ = await cache.token(host: node.host, cm: cm, forceRefresh: true)
                }
            } catch {
                lastError = error
            }
            try? await Task.sleep(nanoseconds: UInt64(min(3, attempt + 1)) * 200_000_000)
        }
        throw lastError
    }

    /// 对候选 CDN 节点做一次轻量测速（并发拉取第一个块的规模，3 秒超时），按完成快慢排序。
    /// 返回排好序的节点列表，以及测速成功的节点数（fastCount，用于决定只让多少个快节点承载并发）。
    private func rankNodesByProbe(
        _ candidates: [CDNNode],
        command: String,
        cache: CDNTokenCache,
        cm: SteamCMClient,
        session: URLSession
    ) async -> (nodes: [CDNNode], fastCount: Int) {
        guard candidates.count > 1, !command.isEmpty else { return (candidates, 0) }
        var completed: [(index: Int, elapsed: TimeInterval)] = []
        await withTaskGroup(of: (Int, TimeInterval)?.self) { group in
            for (i, node) in candidates.enumerated() {
                group.addTask { [self] in
                    let t0 = Date()
                    let token = await cache.token(host: node.host, cm: cm)
                    guard let url = makeURL(node: node, command: command, token: token) else { return nil }
                    do {
                        _ = try await httpData(url: url, timeout: 3.0, session: session)
                        return (i, Date().timeIntervalSince(t0))
                    } catch {
                        return nil
                    }
                }
            }
            for await result in group {
                if let result { completed.append((result.0, result.1)) }
            }
        }
        guard !completed.isEmpty else { return (candidates, 0) }
        let ranked = completed.sorted { $0.elapsed < $1.elapsed }.map { $0.index }
        let rest = candidates.indices.filter { !ranked.contains($0) }
        return ((ranked + rest).map { candidates[$0] }, completed.count)
    }

    private func collectFileBytes(
        _ file: ManifestFile,
        depotKey: Data,
        nodes: [CDNNode],
        cache: CDNTokenCache,
        cm: SteamCMClient,
        session: URLSession
    ) async throws -> Data {
        let size = Int(file.size)
        guard size > 0, size <= 16 * 1024 * 1024 else { throw SteamDownloadError.projectNotFound }
        var result = Data(count: size)
        let batchSize = 8
        var index = 0
        while index < file.chunks.count {
            try Task.checkCancellation()
            let end = min(index + batchSize, file.chunks.count)
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                for i in index..<end {
                    let chunk = file.chunks[i]
                    let nodeStart = i % 2
                    group.addTask { [self] in
                        let data = try await self.fetchChunk(chunk, depotKey: depotKey, nodes: nodes, nodeStart: nodeStart, cache: cache, cm: cm, session: session)
                        return (i, data)
                    }
                }
                for try await (i, data) in group {
                    let offset = Int(file.chunks[i].offset)
                    guard offset >= 0, offset + data.count <= result.count else { throw SteamDownloadError.sizeMismatch("块越界") }
                    result.replaceSubrange(offset..<(offset + data.count), with: data)
                }
            }
            index = end
        }
        return result
    }

    /// 主入口：查询详情 → 取密钥/清单码/节点 → 下清单 → 下 project.json 解析视频路径 → 解密拼出 MP4 入库
    @MainActor
    func download(item: WorkshopItem, auth: SteamAuthManager, library: LocalMediaStore,
                  progress: @escaping @MainActor (DownloadProgressInfo) -> Void) async throws -> LocalVideo {
        guard let fid = UInt64(item.id) else { throw SteamDownloadError.itemUnavailable }
        try await auth.ensureLoggedIn()
        let cm = auth.cm
        guard await cm.isConnected else { throw SteamCMError.disconnected }

        progress(DownloadProgressInfo(stage: "正在查询作品下载信息", fraction: 0.01, receivedBytes: 0, totalBytes: 0))

        // 1. PublishedFile.GetDetails
        var detailReq = ProtoWriter()
        detailReq.addFixed64(1, fid) // repeated fixed64 publishedfileids（非 packed）
        detailReq.addBool(2, true)
        detailReq.addVarint(14, UInt64(Self.appID))
        let detailRes = try await cm.callService("PublishedFile.GetDetails#1", body: detailReq.data, timeoutSeconds: 20)
        guard detailRes.eresult == 1 else { throw SteamAuthError.serviceResult(detailRes.eresult, describeServiceError(detailRes.eresult)) }
        guard let details = detailRes.fields.repeatedMessages(1).first else {
            throw SteamDownloadError.itemUnavailable
        }
        guard details.int32(1, default: 1) == 1,
              details.uint(5) == UInt64(Self.appID),
              details.uint(28) == 0,
              details.uint(14) != 0 else {
            throw SteamDownloadError.itemUnavailable
        }
        let hcontentFile = details.uint(14)
        let coverURLString = details.string(11)

        // 2. 获取 depot 解密钥匙
        progress(DownloadProgressInfo(stage: "正在申请仓库解密授权", fraction: 0.02, receivedBytes: 0, totalBytes: 0))
        var keyReq = ProtoWriter()
        keyReq.addVarint(1, UInt64(Self.appID))
        keyReq.addVarint(2, UInt64(Self.appID))
        let keyMsg = try await cm.sendRequest(emsg: 5438, body: keyReq.data, timeoutSeconds: 20)
        guard keyMsg.emsg == 5439 else { throw SteamAuthError.serviceResult(Int32(keyMsg.emsg), "期望仓库密钥响应") }
        let keyBody = keyMsg.bodyFields
        guard keyBody.int32(1, default: 2) == 1 else {
            throw SteamAuthError.serviceResult(keyBody.int32(1), "获取视频仓库密钥失败（部分作品账号未拥有或需订阅）")
        }
        let depotKey = keyBody.bytes(3)
        guard depotKey.count == 32 else { throw SteamDownloadError.manifestMismatch }

        // 3. 清单请求码 + CDN 节点列表
        var mcReq = ProtoWriter()
        mcReq.addVarint(1, UInt64(Self.appID))
        mcReq.addVarint(2, UInt64(Self.appID))
        mcReq.addVarint(3, hcontentFile)
        let mcRes = try await cm.callService("ContentServerDirectory.GetManifestRequestCode#1", body: mcReq.data, timeoutSeconds: 20)
        guard mcRes.eresult == 1 else { throw SteamAuthError.serviceResult(mcRes.eresult, describeServiceError(mcRes.eresult)) }
        let manifestCode = mcRes.fields.uint(1)
        guard manifestCode != 0 else { throw SteamDownloadError.itemUnavailable }

        var svReq = ProtoWriter()
        let myCellID = await cm.cellID
        svReq.addVarint(1, UInt64(myCellID))
        svReq.addVarint(2, 60)
        let svRes = try await cm.callService("ContentServerDirectory.GetServersForSteamPipe#1", body: svReq.data, timeoutSeconds: 20)
        // 与安卓 ContentRoutes 一致：过滤代理/中国特供/未授权节点，区分 HTTPS 节点与国内本地缓存节点
        var secureNodes: [CDNNode] = []
        var localNodes: [CDNNode] = []
        for info in svRes.fields.repeatedMessages(1) {
            let host = info.string(8)
            let vhost = info.string(9)
            let type = info.string(1)
            let httpsSupport = info.string(12)
            let useAsProxy = info.uint(10) != 0
            let chinaOnly = info.uint(7) != 0
            let allowed = info.repeatedUInts(13)
            guard !host.isEmpty, !vhost.isEmpty, !useAsProxy, !chinaOnly else { continue }
            if !allowed.isEmpty && !allowed.contains(UInt64(Self.appID)) { continue }
            if !type.isEmpty && type != "CDN" && type != "SteamCache" { continue }
            if host == backupHost || vhost == backupHost { continue }
            if httpsSupport == "mandatory" {
                secureNodes.append(CDNNode(host: host, vhost: vhost, isHTTPS: true))
            } else if httpsSupport == "unavailable", type == "CDN", localHosts.contains(host), host == vhost {
                localNodes.append(CDNNode(host: host, vhost: vhost, isHTTPS: false))
            }
        }
        // CM 目录里 HTTPS 节点不足时，用免 Key 的公开目录补节点（安卓 nearbyCaches 同款）
        if secureNodes.count < 2 || localNodes.isEmpty {
            let nearby = await fetchNearbyCDNNodes()
            secureNodes.append(contentsOf: nearby.secure)
            localNodes.append(contentsOf: nearby.local)
        }
        let secure = dedupNodes(secureNodes)
        let localCache = dedupNodes(localNodes)
        let backupNode = CDNNode(host: backupHost, vhost: backupHost, isHTTPS: true)
        let metadataNodes = dedupNodes(Array(secure.prefix(6)) + [backupNode])
        let chunkNodes = dedupNodes(Array(secure.prefix(6)) + Array(localCache.prefix(3)) + [backupNode])

        // 4. 下载并解析清单（轮换节点重试；Android fastly 备用节点始终在列）
        progress(DownloadProgressInfo(stage: "正在从 Steam CDN 获取文件清单", fraction: 0.04, receivedBytes: 0, totalBytes: 0))
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpMaximumConnectionsPerHost = 16
        sessionConfig.waitsForConnectivity = false
        sessionConfig.timeoutIntervalForRequest = 35
        let session = URLSession(configuration: sessionConfig)
        defer { session.finishTasksAndInvalidate() }

        let cache = CDNTokenCache()
        let command = "depot/\(Self.appID)/manifest/\(hcontentFile)/5/\(manifestCode)"
        var manifest: ParsedManifest?
        var failures: [String] = []
        for node in metadataNodes {
            try Task.checkCancellation()
            let token = await cache.token(host: node.host, cm: cm)
            guard let url = makeURL(node: node, command: command, token: token) else { continue }
            do {
                let zipData = try await httpData(url: url, timeout: 28, session: session)
                let rawManifest = try unzipSingleEntry(zipData)
                manifest = try parseManifest(rawManifest, depotKey: depotKey, expectedManifestGID: hcontentFile)
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append("\(node.urlHost)：\(describeError(error))")
            }
        }
        guard let manifest else {
            let detail = failures.prefix(4).joined(separator: "\n")
            throw SteamDownloadError.manifestFailed("已尝试 \(failures.count) 个 CDN 节点均失败：\n\(detail)")
        }

        // 5. 读取 project.json
        guard let projectEntry = manifest.files.first(where: { $0.isRegular && $0.normalizedName.lowercased() == "project.json" }),
              projectEntry.size >= 1, projectEntry.size <= 2 * 1024 * 1024 else {
            throw SteamDownloadError.projectNotFound
        }
        let projectData = try await collectFileBytes(projectEntry, depotKey: depotKey, nodes: chunkNodes, cache: cache, cm: cm, session: session)
        guard let projectText = String(data: projectData, encoding: .utf8) ?? String(data: projectData, encoding: .isoLatin1),
              let jsonObj = try? JSONSerialization.jsonObject(with: Data(projectText.dropFirst(projectText.hasPrefix("\u{FEFF}") ? 1 : 0).utf8)) as? [String: Any] else {
            throw SteamDownloadError.projectNotFound
        }

        // 与安卓 VideoLibrary.videoName 完全一致的类型/路径/格式检查
        let type = (jsonObj["type"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard type.lowercased() == "video" else { throw SteamDownloadError.notVideoType(type) }
        let rawFile = (jsonObj["file"] as? String ?? "")
            .replacingOccurrences(of: "\\", with: "/")
        let cleanedFile = rawFile.hasPrefix("./") ? String(rawFile.dropFirst(2)) : rawFile
        let parts = cleanedFile.split(separator: "/", omittingEmptySubsequences: false)
        guard !cleanedFile.contains(":"), !cleanedFile.contains("\0"), parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }) else {
            throw SteamDownloadError.videoFileMissing(cleanedFile)
        }
        let ext = (cleanedFile as NSString).pathExtension.lowercased()
        guard ["mp4", "m4v", "mov"].contains(ext) else {
            if ["webm", "mkv"].contains(ext) { throw SteamDownloadError.unsupportedFormat(ext) }
            throw SteamDownloadError.unsupportedFormat(ext.isEmpty ? "unknown" : ext)
        }
        guard let videoFile = manifest.files.first(where: { $0.isRegular && $0.normalizedName.lowercased() == cleanedFile.lowercased() }) else {
            throw SteamDownloadError.videoFileMissing(cleanedFile)
        }

        // 6. 节点测速：用第一个块做探针并发测各候选节点，把快的排到最前面（最多多花约 3 秒）
        let totalSize = Int(videoFile.size)
        let totalCompressed = Int64(videoFile.chunks.reduce(0) { $0 + Int64($1.cbCompressed) })
        var rankedNodeList = chunkNodes
        var primaryNodeCount = min(2, max(1, chunkNodes.count))
        if let firstChunk = videoFile.chunks.first {
            let probeCommand = "depot/\(Self.appID)/chunk/\(firstChunk.sha.map { String(format: "%02x", $0) }.joined())"
            progress(DownloadProgressInfo(stage: "正在选择最快的下载节点", fraction: 0.03, receivedBytes: 0, totalBytes: totalCompressed))
            let probe = await rankNodesByProbe(Array(chunkNodes.prefix(6)), command: probeCommand, cache: cache, cm: cm, session: session)
            rankedNodeList = probe.nodes + Array(chunkNodes.dropFirst(6))
            if probe.fastCount > 0 {
                // 只让测速成功的快节点承载并发，测速失败的慢节点留作失败重试兜底
                primaryNodeCount = min(2, probe.fastCount)
            }
        }
        let nodesForDownload = rankedNodeList
        let primaryNodes = primaryNodeCount

        // 7. 滑动窗口并发下载并解密视频块：12 个 worker 共享一个队列，谁下完谁立刻领下一块，
        //    不再「4 块一批、每批等最慢的块」；worker 绑定前 1~2 个快节点保持长连接复用。
        let title = (jsonObj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? item.title
        progress(DownloadProgressInfo(stage: "正在下载并解密视频", fraction: 0.05, receivedBytes: 0, totalBytes: totalCompressed))

        let stagingDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SteamStaging", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagingURL = stagingDir.appendingPathComponent("\(UUID().uuidString).mp4")
        let writer = try DownloadWriterBox(url: stagingURL, size: videoFile.size)
        defer { writer.close() }

        let totalCompressedRef = totalCompressed
        let progressBox = writer
        let allChunks = videoFile.chunks
        let totalChunks = allChunks.count
        let workerCount = min(12, max(1, totalChunks))
        var nextChunk = 0
        var finishedChunks = 0
        do {
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                let initial = min(workerCount, totalChunks)
                for slot in 0..<initial {
                    let idx = nextChunk
                    nextChunk += 1
                    let chunk = allChunks[idx]
                    let nodeStart = slot % primaryNodes
                    group.addTask { [self] in
                        let data = try await self.fetchChunk(chunk, depotKey: depotKey, nodes: nodesForDownload, nodeStart: nodeStart, cache: cache, cm: cm, session: session)
                        return (idx, data)
                    }
                }
                while let (idx, data) = try await group.next() {
                    writer.writeChunk(data, at: allChunks[idx].offset)
                    finishedChunks += 1
                    let cbCompressed = Int64(allChunks[idx].cbCompressed)
                    progressBox.addProgress(cbCompressed) { received, _ in
                        let frac = totalCompressedRef > 0 ? Double(received) / Double(totalCompressedRef) : 0
                        Task { @MainActor in
                            progress(DownloadProgressInfo(stage: "正在下载并解密视频", fraction: min(0.99, max(0.05, frac)), receivedBytes: received, totalBytes: totalCompressedRef))
                        }
                    }
                    if nextChunk < totalChunks {
                        let nextIdx = nextChunk
                        nextChunk += 1
                        let chunk = allChunks[nextIdx]
                        let nodeStart = finishedChunks % primaryNodes
                        group.addTask { [self] in
                            let data = try await self.fetchChunk(chunk, depotKey: depotKey, nodes: nodesForDownload, nodeStart: nodeStart, cache: cache, cm: cm, session: session)
                            return (nextIdx, data)
                        }
                    }
                }
            }
            writer.close()
            progress(DownloadProgressInfo(stage: "正在校验文件完整性", fraction: 0.995, receivedBytes: totalCompressed, totalBytes: totalCompressed))
        } catch {
            writer.close()
            try? FileManager.default.removeItem(at: stagingURL)
            throw error
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: stagingURL.path)
        let finalSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard finalSize == Int64(totalSize) else {
            try? FileManager.default.removeItem(at: stagingURL)
            throw SteamDownloadError.sizeMismatch("大小 \(finalSize) != 期望 \(totalSize)")
        }
        if videoFile.shaContent.count == 20 {
            var digest = [UInt8](repeating: 0, count: 20)
            let ok = stagingURL.path.withCString { cPath in
                qm_sha1_file(cPath, &digest)
            }
            if ok == 1, Data(digest) != videoFile.shaContent {
                try? FileManager.default.removeItem(at: stagingURL)
                throw SteamDownloadError.sizeMismatch("视频文件 SHA1 校验失败，下载内容可能损坏，请重试")
            }
        }

        // 下载封面（尽力而为，失败不影响视频）
        var coverData: Data?
        if !coverURLString.isEmpty, let coverURL = URL(string: coverURLString) {
            var req = URLRequest(url: coverURL)
            req.timeoutInterval = 15
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 {
                coverData = d
            }
        }

        let local = try library.registerDownloadedVideo(movingFrom: stagingURL, title: title, fileSize: finalSize, coverData: coverData, workshopId: item.id)
        progress(DownloadProgressInfo(stage: "已完成", fraction: 1.0, receivedBytes: totalCompressed, totalBytes: totalCompressed))
        return local
    }
}
