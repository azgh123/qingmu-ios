import SwiftUI

/// Steam 登录弹窗：账号密码 + Steam Guard 手机令牌码 / 邮箱码 / 手机 App 推送确认。
/// 交互逻辑对照安卓版 SteamGuard.kt。
struct SteamLoginSheet: View {
    @EnvironmentObject private var auth: SteamAuthManager
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var statusText = ""
    @State private var errorText: String?
    @State private var isLoggingIn = false
    @State private var loginTask: Task<Void, Never>?

    @State private var inbox = GuardCodeInbox()
    @State private var guardPrompt: GuardPromptInfo?
    @State private var guardCode = ""
    @State private var guardError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    introCard

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Steam 账号")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.wfMuted)
                        TextField("Steam 登录名（不是昵称）", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .textContentType(.username)
                            .padding(12)
                            .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Color.wfText)
                            .disabled(isLoggingIn)

                        SecureField("Steam 密码", text: $password)
                            .textContentType(.password)
                            .padding(12)
                            .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Color.wfText)
                            .disabled(isLoggingIn)
                    }
                    .padding(14)
                    .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1))

                    if let prompt = guardPrompt {
                        guardBox(prompt)
                    }

                    if !statusText.isEmpty {
                        HStack(spacing: 8) {
                            if isLoggingIn { ProgressView().controlSize(.small) }
                            Text(statusText)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.wfMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }

                    Button {
                        startLogin()
                    } label: {
                        Text(isLoggingIn ? "正在登录…" : "登录 Steam")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.wfOnAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(canSubmitLogin ? Color.wfAccent : Color.wfAccent.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(!canSubmitLogin)
                    .buttonStyle(.plain)

                    Text("密码只在你的手机本机用 Steam 官方公钥 RSA 加密后发给 Steam，不经过任何第三方服务器；成功后只保存 Steam 下发的 refreshToken。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.wfMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .background(Color.wfPage.ignoresSafeArea())
            .navigationTitle("登录 Steam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isLoggingIn ? "取消" : "关闭") {
                        cancelLogin()
                    }
                }
            }
            .onAppear {
                if username.isEmpty { username = auth.accountName }
            }
            .onDisappear {
                cancelLoginTaskOnly()
            }
            .onChange(of: auth.isLoggedIn) { logged in
                if logged { dismiss() }
            }
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield")
                    .foregroundStyle(Color.wfAccent)
                Text("在 iPhone 本机直连 Steam 下载视频壁纸")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.wfText)
            }
            Text("登录后点作品详情页的「下载视频到手机」，App 会像安卓版一样登录你的 Steam、下载仓库数据并在本机解密成 MP4，存进本地库播放。\n\n提示：如果当前 Wi-Fi 连不上 Steam 登录服务器，可切到 5G/4G 流量或在有加速器的环境下登录（登录一次后凭证会保存）。")
                .font(.system(size: 13))
                .foregroundStyle(Color.wfMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16))
    }

    private func guardBox(_ prompt: GuardPromptInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch prompt.kind {
            case .deviceCode:
                Text("输入 Steam 令牌验证码")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.wfText)
                Text("打开手机上的「Steam」App，点左上角菜单 →「蒸汽令牌」，把那 5 位字母数字填在这里（不是手机锁屏密码）。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.wfMuted)
            case .emailCode:
                Text("输入邮箱收到的 Steam 验证码")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.wfText)
                Text("Steam 刚给你的邮箱发了一封验证码邮件（标题通常含 Steam Guard 代码），填那 5 位字符。\(prompt.associatedMessage)")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.wfMuted)
            case .pushConfirm:
                Text("请在 Steam 手机 App 里确认")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.wfText)
                Text("打开你手机上的 Steam App，会弹出「批准登录」提示，点确认即可（这里会自动轮询，无需填码）。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.wfMuted)
            case .none:
                Text("无需验证码，正在登录…")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.wfMuted)
            }

            if prompt.kind == .deviceCode || prompt.kind == .emailCode {
                HStack(spacing: 10) {
                    TextField("5 位验证码", text: $guardCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .padding(10)
                        .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.wfText)
                        .onChange(of: guardCode) { val in
                            let upper = String(val.uppercased().prefix(5))
                            if upper != val { guardCode = upper }
                        }
                    Button("提交验证码") {
                        submitGuardCode()
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.wfOnAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(isValidGuardCode ? Color.wfAccent : Color.wfAccent.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    .disabled(!isValidGuardCode)
                }
                if prompt.allowPushAlso {
                    Text("提示：如果你直接在 Steam App 里点了「确认登录」，这里也会自动放行，不用再填码。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.wfMuted)
                }
                if let guardError {
                    Text(guardError)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(14)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.wfAccent.opacity(0.5), lineWidth: 1.5))
    }

    private var canSubmitLogin: Bool {
        !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private var isValidGuardCode: Bool {
        let pattern = "^[A-Za-z0-9]{5}$"
        return guardCode.range(of: pattern, options: .regularExpression) != nil
    }

    private func submitGuardCode() {
        guard isValidGuardCode else { return }
        inbox.submit(guardCode)
        guardCode = ""
        guardError = nil
        statusText = "已发送验证码，正在校验…"
    }

    private func startLogin() {
        guard canSubmitLogin else { return }
        errorText = nil
        guardError = nil
        guardPrompt = nil
        isLoggingIn = true
        inbox = GuardCodeInbox()
        let currentInbox = inbox
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = password

        loginTask = Task { @MainActor in
            do {
                try await auth.loginWithPassword(
                    username: user,
                    password: pass,
                    inbox: currentInbox,
                    onState: { msg in statusText = msg },
                    onNeedGuard: { info in
                        guardPrompt = info
                        guardCode = ""
                        if info.kind == .deviceCode || info.kind == .emailCode {
                            statusText = "等待输入验证码（也可以去 Steam App 确认）…"
                        } else {
                            statusText = "等待 Steam 手机 App 确认登录…"
                        }
                    },
                    onGuardRejected: { msg in
                        guardError = msg
                        guardCode = ""
                    }
                )
                statusText = "登录成功"
                dismiss()
            } catch is CancellationError {
                statusText = "已取消登录"
            } catch {
                errorText = error.localizedDescription
                statusText = ""
            }
            isLoggingIn = false
            loginTask = nil
        }
    }

    private func cancelLoginTaskOnly() {
        loginTask?.cancel()
        loginTask = nil
        inbox.cancel()
        isLoggingIn = false
    }

    private func cancelLogin() {
        cancelLoginTaskOnly()
        dismiss()
    }
}
