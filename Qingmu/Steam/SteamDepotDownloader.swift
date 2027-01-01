import Foundation

enum SteamDownloadError: LocalizedError {
    case itemUnavailable
    case manifestFailed
    case manifestMismatch
    case projectNotFound
    case notVideoType(String)
    case unsupportedFormat(String)
    case videoFileMissing(String)
    case httpStatus(Int)
    case sizeMismatch(String)

    var errorDescription: String? {
        switch self {
        case .itemUnavailable: return "作品不可用（可能已下架、被封禁或无权限）"
        case .manifestFailed: return "无法从 Steam CDN 下载文件清单（当前网络可能连不上 CDN 节点）"
        case .manifestMismatch: return "下载的文件清单校验不匹配"
        case .projectNotFound: return "清单里找不到唯一的 project.json"
        case .notVideoType(let t):
            return "该作品是「\(t.isEmpty ? "未知" : t)」类型，不是视频（Video）类型。iOS 和安卓版都只能把视频类壁纸直接存成 MP4 播放。"
        case .unsupportedFormat(let ext):
            return "作品内视频格式为 .\(ext)，iPhone 原生播放器不支持（支持 mp4 / m4v / mov）"
        case .videoFileMissing(let p): return "作品清单里找不到视频文件「\(p)」"
        case .httpStatus(let code): return "Steam CDN 请求失败（HTTP \(code)）"
        case .sizeMismatch(let detail): return "下载校验未通过：\(detail)"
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
        try? handle.close()
        writeLock.unlock()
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
            guard len >= 0, pos + len <= raw.count else { throw SteamDownloadError.manifestFailed }
            let chunk = raw.subdata(in: pos..<(pos + len))
            pos += len
            if magic == mPayload {
                payloadData = chunk
            } else if magic == mMeta {
                metaData = chunk
            }
        }

        guard let payloadData, let metaData else { throw SteamDownloadError.manifestFailed }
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
                name = decryptName(name) ?? name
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

    private func fetchChunk(
        _ chunk: ManifestChunk,
        depotKey: Data,
        nodes: [CDNNode],
        startIndex: Int,
        cache: CDNTokenCache,
        cm: SteamCMClient,
        session: URLSession
    ) async throws -> Data {
        guard !nodes.isEmpty else { throw SteamDownloadError.manifestFailed }
        let shaHex = chunk.sha.map { String(format: "%02x", $0) }.joined()
        let command = "depot/\(Self.appID)/chunk/\(shaHex)"

        var lastError: Error = SteamDownloadError.httpStatus(0)
        for attempt in 0..<5 {
            try Task.checkCancellation()
            let node = nodes[(startIndex + attempt) % nodes.count]
            let token = await cache.token(host: node.host, cm: cm, forceRefresh: attempt > 0 && attempt % 2 == 0)
            guard let url = makeURL(node: node, command: command, token: token) else { continue }
            do {
                let raw = try await httpData(url: url, timeout: 35, session: session)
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
            try? await Task.sleep(nanoseconds: UInt64(min(3, attempt + 1)) * 250_000_000)
        }
        throw lastError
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
        let batchSize = 4
        var index = 0
        while index < file.chunks.count {
            try Task.checkCancellation()
            let end = min(index + batchSize, file.chunks.count)
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                for i in index..<end {
                    let chunk = file.chunks[i]
                    group.addTask { [self] in
                        let data = try await self.fetchChunk(chunk, depotKey: depotKey, nodes: nodes, startIndex: i, cache: cache, cm: cm, session: session)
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
        var nodes: [CDNNode] = []
        for info in svRes.fields.repeatedMessages(1) {
            let host = info.string(8)
            guard !host.isEmpty else { continue }
            nodes.append(CDNNode(host: host, vhost: info.string(9), isHTTPS: info.string(12) == "mandatory"))
        }
        nodes.sort { ($0.isHTTPS ? 0 : 1) < ($1.isHTTPS ? 0 : 1) }
        if nodes.isEmpty { throw SteamDownloadError.manifestFailed }

        // 4. 下载并解析清单（轮换节点重试）
        progress(DownloadProgressInfo(stage: "正在从 Steam CDN 获取文件清单", fraction: 0.04, receivedBytes: 0, totalBytes: 0))
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpMaximumConnectionsPerHost = 8
        sessionConfig.waitsForConnectivity = false
        sessionConfig.timeoutIntervalForRequest = 35
        let session = URLSession(configuration: sessionConfig)
        defer { session.finishTasksAndInvalidate() }

        let cache = CDNTokenCache()
        var manifest: ParsedManifest?
        for idx in 0..<min(8, nodes.count) {
            try Task.checkCancellation()
            let node = nodes[idx]
            let token = await cache.token(host: node.host, cm: cm)
            let command = "depot/\(Self.appID)/manifest/\(hcontentFile)/5/\(manifestCode)"
            guard let url = makeURL(node: node, command: command, token: token) else { continue }
            if let data = try? await httpData(url: url, timeout: 28, session: session),
               let parsed = try? parseManifest(data, depotKey: depotKey, expectedManifestGID: hcontentFile) {
                manifest = parsed
                break
            }
        }
        guard let manifest else { throw SteamDownloadError.manifestFailed }

        // 5. 读取 project.json
        guard let projectEntry = manifest.files.first(where: { $0.isRegular && $0.normalizedName.lowercased() == "project.json" }),
              projectEntry.size >= 1, projectEntry.size <= 2 * 1024 * 1024 else {
            throw SteamDownloadError.projectNotFound
        }
        let projectData = try await collectFileBytes(projectEntry, depotKey: depotKey, nodes: nodes, cache: cache, cm: cm, session: session)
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

        // 6. 并发下载并解密视频块
        let totalSize = Int(videoFile.size)
        let totalCompressed = Int64(videoFile.chunks.reduce(0) { $0 + Int64($1.cbCompressed) })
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
        let batchSize = 4
        var index = 0
        do {
            while index < videoFile.chunks.count {
                try Task.checkCancellation()
                let end = min(index + batchSize, videoFile.chunks.count)
                try await withThrowingTaskGroup(of: (Int, Int, Data).self) { group in
                    for i in index..<end {
                        let chunk = videoFile.chunks[i]
                        group.addTask { [self] in
                            let data = try await self.fetchChunk(chunk, depotKey: depotKey, nodes: nodes, startIndex: i, cache: cache, cm: cm, session: session)
                            return (i, data.count, data)
                        }
                    }
                    for try await (i, plainCount, data) in group {
                        let offset = UInt64(videoFile.chunks[i].offset)
                        writer.writeChunk(data, at: offset)
                        let cbCompressed = Int64(videoFile.chunks[i].cbCompressed)
                        progressBox.addProgress(cbCompressed) { received, _ in
                            let frac = totalCompressedRef > 0 ? Double(received) / Double(totalCompressedRef) : 0
                            Task { @MainActor in
                                progress(DownloadProgressInfo(stage: "正在下载并解密视频", fraction: min(0.99, max(0.05, frac)), receivedBytes: received, totalBytes: totalCompressedRef))
                            }
                        }
                        _ = plainCount
                    }
                }
                index = end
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
