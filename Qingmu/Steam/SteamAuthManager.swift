import Foundation
import Security

enum SteamAuthError: LocalizedError {
    case rsaFailed
    case invalidUsernameOrPassword
    case rateLimited
    case serviceResult(Int32, String)
    case noToken
    case needPasswordLogin(String)

    var errorDescription: String? {
        switch self {
        case .rsaFailed: return "密码加密失败，请重试"
        case .invalidUsernameOrPassword: return "Steam 账号或密码错误"
        case .rateLimited: return "登录尝试太频繁，Steam 暂时限制了登录，请等 30 分钟后再试"
        case .serviceResult(let code, let detail):
            return "Steam 认证返回错误码 \(code)\(detail.isEmpty ? "" : "（\(detail)）")"
        case .noToken: return "Steam 未返回登录令牌"
        case .needPasswordLogin(let reason):
            return "\(reason)\n请在弹出的窗口中输入 Steam 账号密码登录。"
        }
    }
}

/// 统一响应 eresult 常见码转中文提示
func describeServiceError(_ code: Int32) -> String {
    switch code {
    case 1: return "成功"
    case 2: return "失败/服务不可用"
    case 5: return "密码或令牌无效"
    case 6: return "账号异常"
    case 8: return "InvalidParam 参数错误"
    case 15: return "AccessDenied 无权限"
    case 20: return "Timeout 超时"
    case 29: return "重复请求"
    case 63: return "邮箱验证码错误"
    case 65: return "手机令牌验证码错误"
    case 85: return "需要验证邮箱或令牌"
    case 87: return "RateLimitExceeded 请求过于频繁"
    default: return ""
    }
}

struct AuthSuccess {
    let username: String
    let refreshToken: String
    let guardData: String
}

/// 线程安全的 Steam Guard 验证码投递箱（UI 输入与登录轮询循环之间共享）
final class GuardCodeInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var code: String?
    private var finished = false

    func submit(_ value: String) {
        lock.lock()
        code = value
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func take() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let c = code
        code = nil
        return c
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }
}

enum GuardKind: Equatable {
    case emailCode
    case deviceCode
    case pushConfirm
    case none
}

struct GuardPromptInfo {
    let kind: GuardKind
    let associatedMessage: String
    let allowPushAlso: Bool
}

/// 非主线程执行的登录状态机（对照安卓 WallForge SteamSession + SteamGuard + JavaSteam SteamAuthentication）
struct SteamAuthFlow {
    let cm: SteamCMClient

    /// 静态备用 + 动态 GetCMListForConnect 的 WebSocket CM 列表（优先 443 端口）
    func loadCMCandidates() async -> [String] {
        let url = URL(string: "https://api.steampowered.com/ISteamDirectory/GetCMListForConnect/v1/?cellid=0&maxcount=40&format=json")!
        var endpoints: [String] = []
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            let (data, _) = try await URLSession.shared.data(for: req)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let response = json["response"] as? [String: Any],
               let list = response["serverlist"] as? [[String: Any]] {
                let ws = list.filter { ($0["type"] as? String) == "websockets" }
                let ws443 = ws.filter { ($0["endpoint"] as? String ?? "").hasSuffix(":443") }
                let rest = ws.filter { !($0["endpoint"] as? String ?? "").hasSuffix(":443") }
                endpoints = (ws443 + rest).compactMap { $0["endpoint"] as? String }
            }
        } catch {
            // 网络拉不到目录时用静态兜底列表
        }
        let combined = endpoints + SteamCMClient.fallbackEndpoints
        var seen = Set<String>()
        return combined.filter { seen.insert($0).inserted }
    }

    private func rsaEncryptPassword(_ password: String, modHex: String, expHex: String) -> Data? {
        guard let mod = Data(hexString: modHex), let exp = Data(hexString: expHex), !mod.isEmpty, !exp.isEmpty else { return nil }
        // RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }（PKCS#1 DER，供 SecKeyCreateWithData 导入）
        func derInteger(_ raw: Data) -> Data {
            var bytes = Array(raw)
            while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
            if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
            var out = Data([0x02])
            out.append(derLength(bytes.count))
            out.append(contentsOf: bytes)
            return out
        }
        let m = derInteger(mod)
        let e = derInteger(exp)
        var body = Data()
        body.append(m)
        body.append(e)
        var seq = Data([0x30])
        seq.append(derLength(body.count))
        seq.append(body)

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: mod.count * 8,
        ]
        guard let secKey = SecKeyCreateWithData(seq as CFData, attrs as CFDictionary, nil) else { return nil }
        var error: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, Data(password.utf8) as CFData, &error) as Data? else {
            return nil
        }
        return encrypted
    }

    private func derLength(_ length: Int) -> Data {
        if length < 128 { return Data([UInt8(length)]) }
        var bytes: [UInt8] = []
        var n = length
        while n > 0 {
            bytes.insert(UInt8(n & 0xFF), at: 0)
            n >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    /// 密码 + Steam Guard 完整登录（返回 refreshToken 并已在 CM 上完成 logOn）
    func loginWithPassword(
        username: String,
        password: String,
        guardData: String,
        inbox: GuardCodeInbox,
        onState: @escaping @MainActor (String) async -> Void,
        onNeedGuard: @escaping @MainActor (GuardPromptInfo) async -> Void,
        onGuardRejected: @escaping @MainActor (String) async -> Void
    ) async throws -> AuthSuccess {
        await onState("正在连接 Steam 服务器…")
        let candidates = await loadCMCandidates()
        try await cm.connect(candidates: candidates)

        await onState("正在获取密码加密公钥…")
        var rsaReq = ProtoWriter()
        rsaReq.addString(1, username)
        let rsaRes = try await cm.callService("Authentication.GetPasswordRSAPublicKey#1", body: rsaReq.data)
        guard rsaRes.eresult == 1 else {
            throw SteamAuthError.serviceResult(rsaRes.eresult, describeServiceError(rsaRes.eresult))
        }
        let modHex = rsaRes.fields.string(1)
        let expHex = rsaRes.fields.string(2)
        let timestamp = rsaRes.fields.uint(3)
        guard let encryptedPass = rsaEncryptPassword(password, modHex: modHex, expHex: expHex) else {
            throw SteamAuthError.rsaFailed
        }

        await onState("正在提交登录请求…")
        var dev = ProtoWriter()
        dev.addString(1, "WallForge iOS")
        dev.addVarint(2, 1) // platform_type = SteamClient
        dev.addInt32(3, -500, force: true) // os_type = AndroidUnknown（-500），与安卓原版一致

        var req = ProtoWriter()
        req.addString(2, username)
        req.addString(3, encryptedPass.base64EncodedString())
        req.addVarint(4, timestamp)
        req.addVarint(6, 1) // platform_type = SteamClient
        req.addVarint(7, 1) // persistence = Persistent
        req.addString(8, "Client") // website_id（AuthSessionDetails 默认）
        req.addMessage(9, dev.data)
        if !guardData.isEmpty { req.addString(10, guardData) }

        let begin = try await cm.callService("Authentication.BeginAuthSessionViaCredentials#1", body: req.data)
        guard begin.eresult == 1 else {
            switch begin.eresult {
            case 5, 63: throw SteamAuthError.invalidUsernameOrPassword
            case 87: throw SteamAuthError.rateLimited
            default:
                let extra = begin.fields.string(8)
                throw SteamAuthError.serviceResult(begin.eresult, describeServiceError(begin.eresult) + (extra.isEmpty ? "" : "：\(extra)"))
            }
        }

        let clientID = begin.fields.uint(1)
        let requestID = begin.fields.bytes(2)
        let steamID = begin.fields.uint(5)
        let intervalSec: Double = {
            let bits = begin.fields.fixed32(3, default: 0)
            let f = Double(Float(bitPattern: bits))
            return f >= 1 ? f : 3.0
        }()
        let allowed: [(type: Int32, msg: String)] = begin.fields.repeatedMessages(4).map {
            ($0.int32(1), $0.string(2))
        }

        let types = allowed.map { $0.type }
        // 与安卓 SteamGuard.kt 完全一致的规则：优先 DeviceCode(3) 或 EmailCode(2)（按 Steam 列表顺序）
        let codeType: Int32? = types.first { $0 == 3 || $0 == 2 }
        let mobileConfirm = types.contains(4)

        if codeType != nil {
            let kind: GuardKind = codeType == 3 ? .deviceCode : .emailCode
            await onNeedGuard(GuardPromptInfo(kind: kind, associatedMessage: allowed.first(where: { $0.type == codeType })?.msg ?? "",
                                              allowPushAlso: mobileConfirm))
        } else if mobileConfirm {
            await onNeedGuard(GuardPromptInfo(kind: .pushConfirm, associatedMessage: "", allowPushAlso: true))
        } else {
            await onState("正在确认登录…")
        }

        var consecutiveErrors = 0
        let deadline = Date().addingTimeInterval(240)

        while Date() < deadline {
            try Task.checkCancellation()
            if inbox.isFinished { throw CancellationError() }

            // 若用户已输入验证码，先提交验证码（错码不中断，提示重输）
            if let userCode = inbox.take() {
                await onState("正在验证 Steam 验证码…")
                var g = ProtoWriter()
                g.addVarint(1, clientID)
                g.addFixed64(2, steamID)
                let cleaned = userCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                g.addString(3, cleaned)
                if let codeType { g.addVarint(4, UInt64(codeType)) }
                do {
                    let gRes = try await cm.callService("Authentication.UpdateAuthSessionWithSteamGuardCode#1", body: g.data, timeoutSeconds: 15)
                    if gRes.eresult == 63 || gRes.eresult == 65 {
                        await onGuardRejected("验证码有误，请重新输入")
                        continue
                    } else if gRes.eresult != 1 && gRes.eresult != 29 {
                        await onGuardRejected("验证码提交未通过（\(gRes.eresult)），请重新输入")
                        continue
                    }
                    await onState("验证码已通过，正在换取令牌…")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    await onGuardRejected("网络波动导致提交失败，请重发一次验证码")
                    continue
                }
            }

            // 轮询认证结果（与安卓一致：等输码期间也持续轮询，支持 Steam 手机 App 确认）
            var poll = ProtoWriter()
            poll.addVarint(1, clientID)
            poll.addBytes(2, requestID)
            do {
                let pRes = try await cm.callService("Authentication.PollAuthSessionStatus#1", body: poll.data, timeoutSeconds: 15)
                let refresh = pRes.fields.string(3)
                let access = pRes.fields.string(4)
                if !refresh.isEmpty || !access.isEmpty {
                    let token = refresh.isEmpty ? access : refresh
                    let newGuard = pRes.fields.string(7)
                    let accountName = pRes.fields.string(6).isEmpty ? username : pRes.fields.string(6)
                    await onState("正在完成 Steam 登录…")
                    try await cm.logOnWithOSType(username: accountName, refreshToken: token, osType: UInt32(bitPattern: -500))
                    return AuthSuccess(username: accountName, refreshToken: token, guardData: newGuard.isEmpty ? guardData : newGuard)
                }
                consecutiveErrors = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                consecutiveErrors += 1
                if consecutiveErrors >= 5 { throw error }
            }

            try? await Task.sleep(nanoseconds: UInt64(max(1, intervalSec) * 1_000_000_000))
        }
        throw SteamAuthError.serviceResult(20, "登录确认超时，请重试")
    }

    /// 用保存的 refreshToken 免密登录
    func loginWithSavedToken(username: String, refreshToken: String) async throws {
        let candidates = await loadCMCandidates()
        try await cm.connect(candidates: candidates)
        try await cm.logOnWithOSType(username: username, refreshToken: refreshToken, osType: UInt32(bitPattern: -500))
    }
}

extension Data {
    init?(hexString: String) {
        var clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("0x") || clean.hasPrefix("0X") { clean = String(clean.dropFirst(2)) }
        guard clean.count % 2 == 0 else { return nil }
        var bytes = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        self = bytes
    }
}

/// 全局 Steam 会话管理：保存 refreshToken / guardData，下载前自动复用登录态
@MainActor
final class SteamAuthManager: ObservableObject {
    @Published private(set) var accountName: String
    @Published private(set) var isLoggedIn = false
    @Published private(set) var hasSavedCredentials: Bool
    @Published private(set) var steamID64: String = ""

    let cm = SteamCMClient()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let username = "steam.auth.username"
        static let refreshToken = "steam.auth.refreshToken"
        static let guardData = "steam.auth.guardData"
        static let steamID = "steam.auth.steamID"
    }

    init() {
        let d = UserDefaults.standard
        self.accountName = d.string(forKey: Keys.username) ?? ""
        self.hasSavedCredentials = !(d.string(forKey: Keys.refreshToken) ?? "").isEmpty
        self.steamID64 = d.string(forKey: Keys.steamID) ?? ""
    }

    var savedGuardData: String { defaults.string(forKey: Keys.guardData) ?? "" }

    func isConnectedNow() async -> Bool {
        let logged = isLoggedIn
        if !logged { return false }
        let connected = await cm.isConnected
        if !connected { return false }
        return await cm.isLoggedOn
    }

    /// 确保 CM 已登录；未登录时抛出 AuthRequiredError 让界面弹出登录窗口
    func ensureLoggedIn() async throws {
        if await isConnectedNow() { return }
        let savedUser = defaults.string(forKey: Keys.username) ?? ""
        let savedToken = defaults.string(forKey: Keys.refreshToken) ?? ""
        guard !savedUser.isEmpty, !savedToken.isEmpty else {
            throw SteamAuthError.needPasswordLogin("下载工坊视频需要先登录 Steam 账号。")
        }
        let flow = SteamAuthFlow(cm: cm)
        try await flow.loginWithSavedToken(username: savedUser, refreshToken: savedToken)
        accountName = savedUser
        isLoggedIn = true
        hasSavedCredentials = true
        if let sid = await cm.steamID {
            steamID64 = String(sid)
            defaults.set(steamID64, forKey: Keys.steamID)
        }
    }

    func loginWithPassword(
        username: String,
        password: String,
        inbox: GuardCodeInbox,
        onState: @escaping @MainActor (String) async -> Void,
        onNeedGuard: @escaping @MainActor (GuardPromptInfo) async -> Void,
        onGuardRejected: @escaping @MainActor (String) async -> Void
    ) async throws {
        let flow = SteamAuthFlow(cm: cm)
        let result = try await flow.loginWithPassword(
            username: username,
            password: password,
            guardData: savedGuardData,
            inbox: inbox,
            onState: onState,
            onNeedGuard: onNeedGuard,
            onGuardRejected: onGuardRejected
        )
        defaults.set(result.username, forKey: Keys.username)
        defaults.set(result.refreshToken, forKey: Keys.refreshToken)
        defaults.set(result.guardData, forKey: Keys.guardData)
        if let sid = await cm.steamID {
            steamID64 = String(sid)
            defaults.set(steamID64, forKey: Keys.steamID)
        }
        accountName = result.username
        isLoggedIn = true
        hasSavedCredentials = true
    }

    func reloginWithSavedToken() async throws {
        try await ensureLoggedIn()
    }

    func logout() {
        defaults.removeObject(forKey: Keys.refreshToken)
        defaults.removeObject(forKey: Keys.guardData)
        defaults.removeObject(forKey: Keys.steamID)
        hasSavedCredentials = false
        isLoggedIn = false
        steamID64 = ""
        Task { await cm.disconnect() }
    }
}
