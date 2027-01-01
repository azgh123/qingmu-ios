import Foundation

enum SteamCMError: LocalizedError {
    case connectFailed(String)
    case timeout(String)
    case disconnected
    case logonFailed(Int32)
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .connectFailed(let detail):
            return "无法连接 Steam 登录服务器（WebSocket）：\(detail)"
        case .timeout(let what):
            return "\(what)超时，请检查网络（Steam 服务器在国内常需加速器或手机流量）"
        case .disconnected:
            return "与 Steam 登录服务器的连接已断开"
        case .logonFailed(let code):
            switch code {
            case 5: return "Steam 令牌/密码校验未通过（错误码 5），请重新登录"
            case 6: return "Steam 账号已被封禁（错误码 6）"
            case 15: return "Steam 访问被拒绝（错误码 15），请稍后重试"
            case 63: return "Steam Guard 邮箱验证码错误（错误码 63）"
            case 65: return "Steam 令牌验证码错误或已过期（错误码 65），请重新登录"
            case 87: return "登录尝试过于频繁（错误码 87），请等 30 分钟后再试"
            case 2: return "Steam 登录服务暂时不可用（错误码 2），请换节点或稍后重试"
            case 3: return "Steam 登录节点不可用（错误码 3）"
            case 22: return "Steam 需要额外的设备授权（错误码 22）"
            default: return "Steam 登录失败（错误码 \(code)）"
            }
        case .protocolError(let msg):
            return "Steam 协议异常：\(msg)"
        }
    }
}

struct IncomingMessage {
    let emsg: UInt32
    let header: ProtoFields
    let body: Data
    let bodyFields: ProtoFields
    var eresult: Int32 { header.int32(13, default: 0) }
    var targetJobName: String { header.string(12) }
    var jobIDTarget: UInt64 { header.uint(11, default: 0) }
}

private final class PendingBox: @unchecked Sendable {
    var continuation: CheckedContinuation<IncomingMessage, Error>?
    init(_ c: CheckedContinuation<IncomingMessage, Error>) { self.continuation = c }
}

/// 负责在 WebSocket 握手成功时回调一次
private final class WSOpenDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<Void, Error>?

    func setContinuation(_ c: CheckedContinuation<Void, Error>) {
        lock.lock()
        cont = c
        lock.unlock()
    }

    private func takeContinuation() -> CheckedContinuation<Void, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let c = cont
        cont = nil
        return c
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        takeContinuation()?.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            takeContinuation()?.resume(throwing: error)
        }
    }
}

/// Steam CM WebSocket 客户端（按 JavaSteam SteamWebSocket + CMClient 协议逐字节实现）
actor SteamCMClient {
    static let currentProtocol: UInt32 = 65581
    static let emClientHello: UInt32 = 9805
    static let emClientLogon: UInt32 = 5514
    static let emClientLogOnResponse: UInt32 = 751
    static let emClientHeartBeat: UInt32 = 703
    static let emClientLogOff: UInt32 = 706
    static let emClientLoggedOff: UInt32 = 757
    static let emMulti: UInt32 = 1
    static let emServiceMethod: UInt32 = 146
    static let emServiceMethodResponse: UInt32 = 147
    static let emServiceMethodCallFromClient: UInt32 = 151
    static let emServiceMethodCallFromClientNonAuthed: UInt32 = 9804

    private(set) var isConnected = false
    private(set) var isLoggedOn = false
    private(set) var sessionID: Int32?
    private(set) var steamID: UInt64?
    private(set) var cellID: UInt32 = 0
    private(set) var endpointDescription: String = ""

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var delegate: WSOpenDelegate?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var nextJobID: UInt64 = UInt64.random(in: 100_000...10_000_000)
    private var pending: [UInt64: PendingBox] = [:]
    private var logonContinuation: CheckedContinuation<IncomingMessage, Error>?

    /// 静态兜底 CM 节点（动态 GetCMListForConnect 拉不到时使用），优先 443 WebSocket 端口
    static let fallbackEndpoints = [
        "cmp1-tyo3.steamserver.net:443",
        "cmp2-tyo3.steamserver.net:443",
        "cmp1-tyo3.steamserver.net:27020",
        "cmp2-tyo3.steamserver.net:27020",
        "cmp1-hkg1.steamserver.net:27020",
        "cmp2-hkg1.steamserver.net:27020",
        "cmp3-hkg1.steamserver.net:27020",
    ]

    func connect(candidates: [String]) async throws {
        await disconnectActor()
        var errors: [String] = []
        for endpoint in candidates.prefix(14) {
            do {
                try await connectOne(endpoint: endpoint, timeout: 5.5)
                endpointDescription = endpoint
                isConnected = true
                return
            } catch {
                errors.append("\(endpoint)：\(error.localizedDescription)")
            }
        }
        let summary = errors.prefix(3).joined(separator: "\n")
        throw SteamCMError.connectFailed(summary.isEmpty ? "无可用节点" : summary)
    }

    private func connectOne(endpoint: String, timeout: TimeInterval) async throws {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let host: String
        let port: Int
        if let colon = trimmed.lastIndex(of: ":"), let p = Int(trimmed[trimmed.index(after: colon)...]) {
            host = String(trimmed[..<colon])
            port = p
        } else {
            host = trimmed
            port = 443
        }
        guard let url = URL(string: "wss://\(host):\(port)/cmsocket/") else {
            throw SteamCMError.protocolError("bad url \(endpoint)")
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let del = WSOpenDelegate()
        let sess = URLSession(configuration: cfg, delegate: del, delegateQueue: nil)
        let t = sess.webSocketTask(with: url)
        task = t
        session = sess
        delegate = del

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                del.setContinuation(cont)
                t.resume()
            }
        } onCancel: {
            t.cancel(with: .goingAway, reason: nil)
        }

        // 连接成功立刻发 ClientHello（JavaSteam CMClient.onClientConnected）
        var hello = ProtoWriter()
        hello.addUInt32Compat(field: 1, value: Self.currentProtocol)
        try await sendRaw(emsg: Self.emClientHello, body: hello.data)

        session = sess
        startReceiveLoop()
        startHeartbeat()
    }

    private func startReceiveLoop() {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                do {
                    let message = try await self.receiveOnce()
                    if case .data(let d) = message {
                        await self.handleIncoming(d)
                    }
                } catch {
                    await self.handleDisconnect()
                    break
                }
            }
        }
    }

    private func receiveOnce() async throws -> URLSessionWebSocketTask.Message {
        guard let task else { throw SteamCMError.disconnected }
        return try await task.receive()
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let alive = await self.isConnected
                guard alive else { return }
                var hb = ProtoWriter()
                hb.addBool(1, true, force: true) // CMsgClientHeartBeat.send_reply = true
                try? await self.sendRaw(emsg: Self.emClientHeartBeat, body: hb.data)
            }
        }
    }

    func disconnect() async {
        await disconnectActor()
    }

    private func disconnectActor() {
        isConnected = false
        isLoggedOn = false
        sessionID = nil
        steamID = nil
        receiveTask?.cancel()
        heartbeatTask?.cancel()
        receiveTask = nil
        heartbeatTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        failAllPending(SteamCMError.disconnected)
    }

    private func handleDisconnect() {
        guard isConnected || !pending.isEmpty else { return }
        isConnected = false
        isLoggedOn = false
        failAllPending(SteamCMError.disconnected)
    }

    private func failAllPending(_ error: Error) {
        let boxes = Array(pending.values)
        pending.removeAll()
        for box in boxes {
            box.continuation?.resume(throwing: error)
            box.continuation = nil
        }
        logonContinuation?.resume(throwing: error)
        logonContinuation = nil
    }

    private func allocateJobID() -> UInt64 {
        nextJobID &+= 1
        return nextJobID
    }

    private func sendRaw(emsg: UInt32, body: Data, targetJobName: String? = nil, jobSource: UInt64? = nil,
                         forceSessionID: Int32? = nil, forceSteamID: UInt64? = nil) async throws {
        guard let task else { throw SteamCMError.disconnected }
        var header = ProtoWriter()
        if let sid = forceSteamID ?? steamID, sid != 0 {
            header.addFixed64(1, sid)
        }
        if let csid = forceSessionID ?? sessionID {
            header.addInt32(2, csid, force: true)
        }
        if let job = jobSource {
            header.addFixed64(10, job)
        }
        if let name = targetJobName, !name.isEmpty {
            header.addString(12, name)
        }
        let headerData = header.data
        var packet = Data()
        appendUInt32LE(emsg | 0x8000_0000, to: &packet)
        appendUInt32LE(UInt32(headerData.count), to: &packet)
        packet.append(headerData)
        packet.append(body)
        try await task.send(.data(packet))
    }

    func sendRequest(emsg: UInt32, body: Data, targetJobName: String? = nil,
                     timeoutSeconds: Double = 20) async throws -> IncomingMessage {
        let jobID = allocateJobID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                pending[jobID] = PendingBox(cont)
                Task { [self] in
                    do {
                        try await self.sendRaw(emsg: emsg, body: body, targetJobName: targetJobName, jobSource: jobID)
                    } catch {
                        await self.completeJob(jobID, error: error)
                    }
                }
                Task { [self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                    await self.completeJob(jobID, error: SteamCMError.timeout(targetJobName ?? "请求 \(emsg)"))
                }
            }
        } onCancel: {
            Task { [self] in await self.completeJob(jobID, error: CancellationError()) }
        }
    }

    private func completeJob(_ jobID: UInt64, result: IncomingMessage? = nil, error: Error? = nil) {
        guard let box = pending.removeValue(forKey: jobID) else { return }
        if let error {
            box.continuation?.resume(throwing: error)
        } else if let result {
            box.continuation?.resume(returning: result)
        }
        box.continuation = nil
    }

    func callService(_ name: String, body: Data, timeoutSeconds: Double = 20) async throws -> (eresult: Int32, body: Data, fields: ProtoFields) {
        let emsg: UInt32 = (isLoggedOn || steamID != nil) ? Self.emServiceMethodCallFromClient : Self.emServiceMethodCallFromClientNonAuthed
        let msg = try await sendRequest(emsg: emsg, body: body, targetJobName: name, timeoutSeconds: timeoutSeconds)
        return (msg.eresult, msg.body, msg.bodyFields)
    }

    private func handleIncoming(_ data: Data) {
        guard data.count >= 8, let rawEMsg = readUInt32LE(data, at: 0) else { return }
        let emsg = rawEMsg & 0x7FFF_FFFF
        let isProto = (rawEMsg & 0x8000_0000) != 0

        if emsg == Self.emMulti, isProto {
            guard let headerLen = readUInt32LE(data, at: 4).map(Int.init), 8 + headerLen <= data.count else { return }
            let body = data.subdata(in: (8 + headerLen)..<data.count)
            let mf = ProtoDecoder(body).decodeAll()
            let sizeUnzipped = Int(mf.uint(1, default: 0))
            var payload = mf.bytes(2)
            if sizeUnzipped > 0 {
                if let inflated = SteamCrypto.inflate(payload, expectedSize: sizeUnzipped, windowBits: 47)
                    ?? SteamCrypto.inflate(payload, expectedSize: sizeUnzipped, windowBits: -15) {
                    payload = inflated
                } else {
                    return
                }
            }
            var pos = 0
            while pos + 4 <= payload.count {
                guard let subSize = readUInt32LE(payload, at: pos).map(Int.init), subSize > 0, pos + 4 + subSize <= payload.count else { break }
                let sub = payload.subdata(in: (pos + 4)..<(pos + 4 + subSize))
                pos += 4 + subSize
                handleIncoming(sub)
            }
            return
        }

        guard isProto, let headerLen = readUInt32LE(data, at: 4).map(Int.init), headerLen >= 0, 8 + headerLen <= data.count else { return }
        let headerData = data.subdata(in: 8..<(8 + headerLen))
        let body = data.subdata(in: (8 + headerLen)..<data.count)
        let header = ProtoDecoder(headerData).decodeAll()
        let msg = IncomingMessage(emsg: emsg, header: header, body: body, bodyFields: ProtoDecoder(body).decodeAll())

        if emsg == Self.emClientLogOnResponse {
            sessionID = header.int32(2)
            let sid = header.uint(1)
            if sid != 0 { steamID = sid }
            cellID = UInt32(truncatingIfNeeded: msg.bodyFields.uint(7, default: UInt64(cellID)))
            let cont = logonContinuation
            logonContinuation = nil
            cont?.resume(returning: msg)
            return
        }

        if emsg == Self.emClientLoggedOff {
            isLoggedOn = false
            isConnected = false
            failAllPending(SteamCMError.disconnected)
            return
        }

        let targetJob = msg.jobIDTarget
        if targetJob != 0 && pending[targetJob] != nil {
            completeJob(targetJob, result: msg)
        }
    }

    /// 用 refreshToken 完成 Steam 登录（对应 WallForge completeLogin 里 accessToken=refreshToken 的做法）
    func logOn(username: String, refreshToken: String) async throws {
        guard isConnected else { throw SteamCMError.disconnected }
        var body = ProtoWriter()
        body.addVarint(1, UInt64(Self.currentProtocol), force: true) // protocol_version = 65581
        body.addVarint(3, UInt64(cellID)) // cell_id
        body.addVarint(5, 1771) // client_package_version（JavaSteam 固定写 1771）
        body.addString(6, "schinese") // client_language
        body.addVarint(7, 30) // client_os_type（下面 connect 前由调用方覆盖为平台值，先给默认 30）
        body.addBool(8, true) // should_remember_password
        body.addString(50, username) // account_name
        body.addBool(102, true, force: true) // supports_rate_limit_response
        body.addString(108, refreshToken) // access_token

        try await performLogOn(username: username, body: body)
    }

    /// client_os_type 使用客户端 OS 枚举值（Mac OS 由参数传入）
    func logOnWithOSType(username: String, refreshToken: String, osType: UInt32) async throws {
        guard isConnected else { throw SteamCMError.disconnected }
        var body = ProtoWriter()
        body.addVarint(1, UInt64(Self.currentProtocol), force: true)
        body.addVarint(3, UInt64(cellID))
        body.addVarint(5, 1771)
        body.addString(6, "schinese")
        body.addVarint(7, UInt64(osType))
        body.addBool(8, true)
        body.addString(50, username)
        body.addBool(102, true, force: true)
        body.addString(108, refreshToken)
        try await performLogOn(username: username, body: body)
    }

    private func performLogOn(username: String, body: ProtoWriter) async throws {
        // SteamID 0 with Individual instance 1 on Public universe = 76561197960265728（JavaSteam logOn 初始值）
        let initialSteamID: UInt64 = 76_561_197_960_265_728
        let response: IncomingMessage = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                logonContinuation = cont
                Task { [self] in
                    do {
                        try await self.sendRaw(emsg: Self.emClientLogon, body: body.data,
                                               forceSessionID: 0, forceSteamID: initialSteamID)
                    } catch {
                        await self.failLogOn(error)
                    }
                }
                Task { [self] in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    await self.failLogOn(SteamCMError.timeout("Steam 登录"))
                }
            }
        } onCancel: {
            Task { [self] in await self.failLogOn(CancellationError()) }
        }

        let eresult = response.bodyFields.int32(1, default: 2)
        guard eresult == 1 else {
            throw SteamCMError.logonFailed(eresult)
        }
        isLoggedOn = true
        if steamID == nil, response.bodyFields.uint(20) != 0 {
            steamID = response.bodyFields.uint(20)
        }
    }

    private func failLogOn(_ error: Error) {
        guard let cont = logonContinuation else { return }
        logonContinuation = nil
        cont.resume(throwing: error)
    }
}

private extension ProtoWriter {
    mutating func addUInt32Compat(field: Int, value: UInt32) {
        addVarint(field, UInt64(value), force: value != 0)
    }
}
