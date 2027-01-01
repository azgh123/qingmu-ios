import SwiftUI

/// 封面加载：占位、加载中、失败兜底；成功时铺满由外层裁剪。
struct RemoteImage: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure:
                placeholder(progress: false)
            case .empty:
                placeholder(progress: url != nil)
            @unknown default:
                placeholder(progress: false)
            }
        }
    }

    private func placeholder(progress: Bool) -> some View {
        ZStack {
            Color.wfControl
            if progress {
                ProgressView().tint(Color.wfMuted)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.wfMuted.opacity(0.6))
            }
        }
    }
}

func wfTypeIcon(_ type: String) -> String {
    switch type {
    case "Scene": return "cube.fill"
    case "Web": return "globe"
    default: return "play.circle.fill"
    }
}

/// 工坊网格卡片（对应 WallpaperTile）：封面 + 底部渐变遮罩 + 标题 + 类型/体积 + 右上角分辨率角标。
struct WallpaperTile: View {
    let item: WorkshopItem
    var compact: Bool = false

    var body: some View {
        GeometryReader { box in
            let tight = compact || box.size.width < 94
            let small = tight || box.size.width < 148 || box.size.height < 148
            let inset: CGFloat = tight ? 5 : (small ? 7 : 10)
            let radius: CGFloat = tight ? 11 : (small ? 14 : 18)
            let titleSize: CGFloat = small ? 11 : 13
            let infoSize: CGFloat = tight ? 10 : (small ? 11 : 12)
            let iconSize: CGFloat = tight ? 12 : 15
            let typeLabel = wfTypes[item.type] ?? item.type
            let showTitle = box.size.height >= 80
            let shadeHeight = min(max(box.size.height * 0.64, 64), 190)

            ZStack {
                Color.wfSurface

                RemoteImage(url: URL(string: item.preview))
                    .frame(width: box.size.width, height: box.size.height)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0x040910, alpha: 0), location: 0),
                            .init(color: Color(hex: 0x040910, alpha: 0.14), location: 0.16),
                            .init(color: Color(hex: 0x040910, alpha: 0.58), location: 0.42),
                            .init(color: Color(hex: 0x040910, alpha: 0.79), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: shadeHeight)
                }
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: small ? 2 : 5) {
                    Spacer(minLength: 0)
                    if showTitle {
                        Text(item.title)
                            .font(.system(size: titleSize, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .shadow(color: Color.black.opacity(0.85), radius: 1, x: 0, y: 0)
                            .shadow(color: Color.black.opacity(0.7), radius: 3, x: 0, y: 0)
                    }
                    HStack(spacing: tight ? 2 : 4) {
                        Image(systemName: wfTypeIcon(item.type))
                            .font(.system(size: iconSize))
                            .foregroundStyle(.white)
                        Text(small ? (item.fileSize <= 0 ? typeLabel : item.formattedSize) : "\(typeLabel)  ·  \(item.formattedSize)")
                            .font(.system(size: infoSize))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
                .frame(width: box.size.width - inset * 2, height: box.size.height - inset * 2, alignment: .bottomLeading)
            }
            .frame(width: box.size.width, height: box.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.wfTileBorder, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                if let badge = item.badge {
                    Text(badge)
                        .font(.system(size: tight ? 10 : 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, small ? 5 : 7)
                        .padding(.vertical, small ? 2 : 3)
                        .background(
                            Color(hex: 0x040910, alpha: 0.63),
                            in: RoundedRectangle(cornerRadius: small ? 5 : 7, style: .continuous)
                        )
                        .padding(inset)
                }
            }
        }
    }
}

/// 首次加载时的占位卡片（对应 BrowsePlaceholderCard）。
struct PlaceholderTile: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.wfControl)
            Image(systemName: "photo")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Color.wfSubtle)
        }
    }
}
