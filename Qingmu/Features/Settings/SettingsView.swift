import SwiftUI

/// 设置页（对应 settings_page.dart）：外观、浏览布局、关于、iOS 版限制说明。
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var keyDraft = ""
    @State private var showKey = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionLabel("外观")
                card {
                    WFSegmented(
                        options: AppearanceMode.allCases.map { $0.label },
                        selection: appearanceIndex
                    ) { index in
                        settings.appearance = AppearanceMode.allCases[index]
                    }
                    .padding(14)
                }

                sectionLabel("浏览布局")
                card {
                    VStack(alignment: .leading, spacing: 0) {
                        settingBlock("竖屏每行") {
                            WFSegmented(options: ["2列", "3列", "4列"], selection: portraitIndex) { index in
                                settings.portraitColumns = [2, 3, 4][index]
                            }
                        }
                        cardDivider
                        settingBlock("横屏每行") {
                            WFSegmented(options: ["2列", "3列", "4列", "5列", "6列"], selection: landscapeIndex) { index in
                                settings.landscapeColumns = [2, 3, 4, 5, 6][index]
                            }
                        }
                        cardDivider
                        settingBlock("浏览方式") {
                            WFSegmented(options: ["无限滚动", "分页"], selection: browseModeIndex) { index in
                                settings.browseMode = index == 0 ? .infinite : .paged
                            }
                        }
                    }
                }

                sectionLabel("Steam API Key（直连取壁纸用）")
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Group {
                                if showKey {
                                    TextField("粘贴 32 位 Steam Web API Key", text: $keyDraft)
                                } else {
                                    SecureField("粘贴 32 位 Steam Web API Key", text: $keyDraft)
                                }
                            }
                            .font(.system(size: 14))
                            .foregroundStyle(Color.wfText)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()

                            Button {
                                showKey.toggle()
                            } label: {
                                Image(systemName: showKey ? "eye.slash" : "eye")
                                    .foregroundStyle(Color.wfMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        Text(settings.trimmedAPIKey.isEmpty ? "当前：社区网页模式（需能访问 steamcommunity.com）" : "当前：API 直连模式（无需访问 steamcommunity.com）")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.wfMuted)

                        HStack(spacing: 10) {
                            Button("保存并应用") {
                                settings.steamAPIKey = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.wfOnAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.wfAccent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .buttonStyle(.plain)

                            Button("清除") {
                                keyDraft = ""
                                settings.steamAPIKey = ""
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.wfMuted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .buttonStyle(.plain)
                        }

                        Text("填了 Key 后，工坊列表走 api.steampowered.com 直连，国内网络不用翻墙就能刷出壁纸列表和封面图。Key 只需申请一次、免费。\n申请方法：用能打开 Steam 社区的电脑或手机浏览器访问 steamcommunity.com/dev/apikey，域名填 localhost，提交后复制那串 32 位 Key 粘贴到这里。")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.wfMuted)
                            .lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                }
                .onAppear {
                    if keyDraft.isEmpty { keyDraft = settings.steamAPIKey }
                }

                sectionLabel("关于")
                card {
                    VStack(spacing: 0) {
                        NavigationLink(value: HomeRoute.about) {
                            settingsRow(icon: "info.circle", title: "关于轻幕", subtitle: "版本 \(appVersion)")
                        }
                        .buttonStyle(.plain)
                        cardDivider
                        NavigationLink(value: HomeRoute.notice) {
                            settingsRow(icon: "doc.text", title: "使用声明", subtitle: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }

                sectionLabel("iOS 版限制")
                card {
                    Text("iOS 不提供动态壁纸接口：本版无法像 Android 版那样把视频或网页设为桌面 / 锁屏壁纸，也不包含 Steam 登录、创意工坊下载与订阅、Scene 场景转换（.pkg → .mpkg）和 Web 壁纸运行时。\n\n工坊内容可正常浏览与筛选；视频壁纸可在「本地库」从「文件」导入 mp4 / mov 后，用内置播放器全屏播放（亮度 / 音量 / 进度手势、旋转、铺满裁切）。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.wfMuted)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(16)
                }
            }
            .padding(.bottom, 28)
        }
        .background(Color.wfPage.ignoresSafeArea())
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Pieces

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.wfMuted)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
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

    private func settingBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.wfText)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.wfSubtle)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private func settingsRow(icon: String, title: String, subtitle: String?) -> some View {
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
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.wfMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - State mapping

    private var appearanceIndex: Int {
        AppearanceMode.allCases.firstIndex(of: settings.appearance) ?? 0
    }

    private var portraitIndex: Int {
        [2, 3, 4].firstIndex(of: settings.portraitColumns) ?? 1
    }

    private var landscapeIndex: Int {
        [2, 3, 4, 5, 6].firstIndex(of: settings.landscapeColumns) ?? 2
    }

    private var browseModeIndex: Int {
        settings.browseMode == .paged ? 1 : 0
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.3"
        return "\(version) (iOS)"
    }
}
