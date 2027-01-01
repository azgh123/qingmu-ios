import SwiftUI

/// 使用声明正文（文字移植自 WallForge `lib/src/about_info.dart`，并补充 iOS 版说明）。
enum UsageNotice {
    static let sections: [(title: String, body: String)] = [
        (
            "iOS 版说明",
            "本应用是开源项目轻幕（WallForge，Android）的非官方 iOS 移植版，界面与交互按 Android 版 1:1 复刻。\n\n当前 iOS 版包含：创意工坊浏览（搜索、类型/年龄分级/分辨率/题材筛选、8 种排序、无限滚动与分页）、作品详情、本地视频库与全屏播放器（亮度/音量/进度手势、四向旋转、铺满裁切）。\n\niOS 不提供动态壁纸接口，因此 Android 版把视频或网页设为「主屏 / 锁屏动态壁纸」的能力无法实现；iOS 版也不包含 Steam 登录、创意工坊下载与订阅、Scene 场景转换（.pkg → .mpkg）和 Web 壁纸运行时。本地视频可在「本地库」中从「文件」导入后播放。"
        ),
        (
            "关于轻幕",
            "轻幕是一款个人开发的免费开源工具，最初为满足个人使用需求而制作。本项目与 Valve、Steam 及 Wallpaper Engine 官方不存在任何隶属或授权关系。"
        ),
        (
            "壁纸使用风险",
            "轻幕不支持应用程序类壁纸，不会运行 Windows 可执行文件（.exe）。视频壁纸需要解码播放，异常文件也可能带来风险。\n\niOS 版只在 App 内用系统 AVPlayer 播放用户自己导入的本地视频，不运行网页壁纸，也不修改系统壁纸，因此不存在网页脚本在壁纸层执行的风险。"
        ),
        (
            "项目原则",
            "1. 面向正版用户，不绕过 Steam 的访问限制。\n"
                + "2. 本项目保持免费开源，不做商业化运营。\n"
                + "3. 不建立自己的壁纸资源库。\n"
                + "4. 不提供壁纸二次传播功能。\n"
                + "5. 尊重作者明确表达的授权限制。\n"
                + "6. 提供版权反馈渠道，及时处理合理投诉。"
        ),
        (
            "内容与版权",
            "轻幕不内置、不托管任何创意工坊作品。作品内容均来自 Steam 创意工坊，相关权利归原权利人所有。请遵守作品授权范围，仅供个人使用，未经许可不得转载、传播或用于商业用途。"
        ),
        (
            "作品使用与授权",
            "轻幕的本地导入与 Steam 创意工坊订阅相互独立。\n\n轻幕提供「兼容移动设备」筛选，不会逐件核实移动端授权。请优先选择已订阅且标有「兼容移动设备」的作品，下载、使用前请遵守作者的授权要求。作者明确禁止的用途，请勿使用。"
        ),
        (
            "账号与隐私",
            "iOS 版不登录 Steam，不保存任何账号凭据。浏览创意工坊、读取作品详情时直接访问 Steam 官方页面（steamcommunity.com），不经过任何开发者服务器；设置与本地库只保存在本机。"
        ),
        (
            "版权反馈",
            "如您认为本软件的相关功能或所展示的内容侵犯了您的合法权益，请提供相关作品链接及情况说明，开发者将在核实后及时处理。"
        )
    ]
}

/// 使用声明正文页（关于页里再次查看时使用）。
struct UsageNoticePage: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(UsageNotice.sections.indices, id: \.self) { index in
                    let section = UsageNotice.sections[index]
                    Text(section.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.wfText)
                    Text(section.body)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.wfMuted)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.bottom, 20)
                }
                Text("公开问题与建议可在「关于 → 意见反馈」中前往 GitHub Issues 提交。")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.wfMuted)
                    .lineSpacing(6)
                    .padding(.bottom, 8)
                Link("2532477028@qq.com", destination: URL(string: "mailto:2532477028@qq.com")!)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.wfPage.ignoresSafeArea())
        .navigationTitle("使用声明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 首次启动的使用声明门（对应 UsageNoticeGate）。
struct UsageNoticeGateView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var agreed = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                UsageNoticePageBody()
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        agreed.toggle()
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: agreed ? "checkmark.square.fill" : "square")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(agreed ? Color.wfAccent : Color.wfMuted)
                            Text("我已阅读并同意使用声明，知晓上述风险")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.wfText)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(saving)

                    Button {
                        accept()
                    } label: {
                        Text("进入轻幕")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(agreed ? Color.wfOnAccent : Color.wfMuted.opacity(0.7))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(agreed ? Color.wfAccent : Color.wfControl)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!agreed || saving)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(Color.wfPage.ignoresSafeArea(edges: .bottom))
            }
            .background(Color.wfPage.ignoresSafeArea())
            .navigationTitle("使用声明")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func accept() {
        guard agreed, !saving else { return }
        saving = true
        settings.acceptNotice()
        saving = false
    }
}

/// 门页 / 关于页共用的滚动正文（不含导航栏标题）。
private struct UsageNoticePageBody: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(UsageNotice.sections.indices, id: \.self) { index in
                    let section = UsageNotice.sections[index]
                    Text(section.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.wfText)
                    Text(section.body)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.wfMuted)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.bottom, 20)
                }
                Text("公开问题与建议可在「关于 → 意见反馈」中前往 GitHub Issues 提交。")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.wfMuted)
                    .lineSpacing(6)
                    .padding(.bottom, 8)
                Link("2532477028@qq.com", destination: URL(string: "mailto:2532477028@qq.com")!)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }
}
