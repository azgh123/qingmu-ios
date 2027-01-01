import SwiftUI
import UIKit

// MARK: - Palette (ported from WallForge lib/src/theme.dart)

extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    /// 卡片描边：深色白 9%，浅色黑 5%
    static let wfTileBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.09)
            : UIColor(white: 0, alpha: 0.05)
    })

    /// 页面底色 scaffoldBackgroundColor
    static let wfPage = Color(light: 0xF5F7FA, dark: 0x080A0E)
    /// 卡片 / 底部弹层 surface
    static let wfSurface = Color(light: 0xFFFFFF, dark: 0x15181E)
    /// 输入框 / 分段控件底色 surfaceContainer
    static let wfControl = Color(light: 0xF1F4F8, dark: 0x20242C)
    /// 次级文字 onSurfaceVariant
    static let wfMuted = Color(light: 0x536071, dark: 0xBDC5D1)
    /// 分隔线 / 描边 outlineVariant
    static let wfSubtle = Color(light: 0xDCE2EA, dark: 0x343A45)
    /// 强描边 outline
    static let wfOutline = Color(light: 0x748091, dark: 0x8994A4)
    /// 品牌主色 primary
    static let wfAccent = Color(light: 0x456B20, dark: 0xC6FF66)
    /// 主色上的文字 onPrimary
    static let wfOnAccent = Color(light: 0xFFFFFF, dark: 0x18200D)
    /// 正文 onSurface
    static let wfText = Color(light: 0x131A23, dark: 0xF7F9FC)
    /// 标签底色 surfaceContainerHigh
    static let wfChip = Color(light: 0xEBEFF5, dark: 0x272C35)
    /// surfaceContainerHighest
    static let wfContainer = Color(light: 0xE3E9F0, dark: 0x313742)
    /// primaryContainer
    static let wfAccentContainer = Color(light: 0xE6EFD9, dark: 0x303D22)
    /// onPrimaryContainer
    static let wfOnAccentContainer = Color(light: 0x263B13, dark: 0xE5F5CF)
    /// 关于页卡片 surfaceContainerLow
    static let wfCard = Color(light: 0xF5F7FA, dark: 0x15181E)
}

// MARK: - Shared components

/// 三段式 / 多段式分段按钮（对应 Flutter 的 SegmentedButton）。
struct WFSegmented: View {
    let options: [String]
    let selection: Int
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                Button {
                    if index != selection { onSelect(index) }
                } label: {
                    Text(options[index])
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(index == selection ? Color.wfOnAccentContainer : Color.wfText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(index == selection ? Color.wfAccentContainer : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

/// 自动换行的标签流（对应 Flutter 的 Wrap）。
struct WFFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 空状态 / 错误状态（对应 StatusView）。
struct WFStatusView: View {
    let icon: String
    let title: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.wfMuted)
                .frame(width: 68, height: 68)
                .background(Color.wfChip, in: Circle())
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Color.wfText)
                .multilineTextAlignment(.center)
                .padding(.top, 18)
            Button(actionTitle) {
                action()
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.wfAccent)
            .padding(.top, 8)
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// 详情页标签（对应 tags 里的 DecoratedBox chip）。
struct WFTagChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color.wfText)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.wfChip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 筛选弹层里的可选标签（对应 _filterChip）。
struct WFFilterChip: View {
    let label: String
    let selected: Bool
    var disabled: Bool = false
    var showsPhoneIcon: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button {
            onTap()
        } label: {
            HStack(spacing: 4) {
                if showsPhoneIcon {
                    Image(systemName: "iphone")
                        .font(.system(size: 13, weight: .medium))
                }
                Text(label)
                    .font(.system(size: 13.5, weight: selected ? .bold : .medium))
            }
            .foregroundStyle(labelColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: selected ? 1.2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var labelColor: Color {
        if disabled { return Color.wfMuted.opacity(0.4) }
        return selected ? Color.wfOnAccent : Color.wfMuted
    }

    private var backgroundColor: Color {
        if disabled { return Color.wfControl }
        return selected ? Color.wfAccent : Color.wfSurface
    }

    private var borderColor: Color {
        if disabled { return Color.wfSubtle.opacity(0.35) }
        return selected ? Color.wfAccent : Color.wfSubtle
    }
}
