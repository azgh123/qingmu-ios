import SwiftUI

/// 关于页（对应 about_page.dart 的卡片式条目）：版本、使用声明、意见反馈、原始项目、致谢。
struct AboutView: View {
    @Environment(\.openURL) private var openURL

    private let issuesURL = URL(string: "https://github.com/feiniaonn/WallForge/issues")!
    private let upstreamURL = URL(string: "https://github.com/feiniaonn/WallForge")!
    private let mailURL = URL(string: "mailto:2532477028@qq.com")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                card {
                    VStack(spacing: 0) {
                        row(icon: "info.circle", title: "版本", subtitle: "轻幕 \(appVersion)（iOS 移植版）", trailing: nil, action: nil)
                        cardDivider
                        NavigationLink(value: HomeRoute.notice) {
                            row(icon: "doc.text", title: "使用声明", subtitle: nil, trailing: "chevron.right", action: nil)
                        }
                        .buttonStyle(.plain)
                        cardDivider
                        row(icon: "bubble.left", title: "意见反馈 · GitHub Issues", subtitle: "公开反馈问题或提出功能建议", trailing: "arrow.up.right", action: { openURL(issuesURL) })
                        cardDivider
                        row(icon: "envelope", title: "版权 / 隐私反馈", subtitle: "2532477028@qq.com", trailing: "arrow.up.right", action: { openURL(mailURL) })
                        cardDivider
                        row(icon: "link", title: "原始项目 WallForge", subtitle: "github.com/feiniaonn/WallForge", trailing: "arrow.up.right", action: { openURL(upstreamURL) })
                    }
                }
                credits
            }
            .padding(.bottom, 28)
        }
        .background(Color.wfPage.ignoresSafeArea())
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "aqi.medium")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Color.wfAccent)
            Text("轻幕")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(Color.wfText)
                .kerning(2)
            Text("WallForge · 非官方 iOS 移植版")
                .font(.system(size: 13))
                .foregroundStyle(Color.wfMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("致谢")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.wfMuted)
            Text("界面、交互与筛选逻辑按开源项目轻幕（WallForge，MIT License，作者 feiniaonn）1:1 复刻为原生 SwiftUI 实现。创意工坊数据直接读取 Steam 社区公开页面；本项目与 Valve、Steam、Wallpaper Engine 官方无任何隶属或授权关系。")
                .font(.system(size: 13))
                .foregroundStyle(Color.wfMuted)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.wfCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1)
            )
            .padding(.horizontal, 16)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.wfSubtle)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private func row(icon: String, title: String, subtitle: String?, trailing: String?, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.wfMuted)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.wfText)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.wfMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let trailing {
                    Image(systemName: trailing)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.wfMuted)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.3"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
