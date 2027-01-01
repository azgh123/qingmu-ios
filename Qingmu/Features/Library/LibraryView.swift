import SwiftUI
import UniformTypeIdentifiers

private struct RemotePlayRequest: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}

/// 本地库：两个来源——「电脑壁纸库」（局域网直接播放/下载电脑 WE 里的 MP4）与「手机本地」（文件导入）。
struct LibraryView: View {
    @EnvironmentObject private var library: LocalMediaStore
    @EnvironmentObject private var settings: AppSettings

    @StateObject private var pcStore = PCVideoStore()
    @State private var selectedTab = 0

    @State private var showImporter = false
    @State private var importError: String?
    @State private var playingLocal: LocalVideo?
    @State private var playingRemote: RemotePlayRequest?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.wfPage.ignoresSafeArea()

            VStack(spacing: 8) {
                Picker("视频来源", selection: $selectedTab) {
                    Text("电脑壁纸库").tag(0)
                    Text("手机本地 (\(library.items.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if selectedTab == 0 {
                    pcContent
                } else {
                    localContent
                }
            }

            if selectedTab == 1 {
                Button {
                    showImporter = true
                } label: {
                    Label("导入视频", systemImage: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.wfOnAccent)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 13)
                        .background(Color.wfAccent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 18)
            }
        }
        .navigationTitle("本地库")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.movie],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert("提示", isPresented: Binding(
            get: { importError != nil || pcStore.downloadError != nil },
            set: { newValue in
                if !newValue {
                    importError = nil
                    pcStore.downloadError = nil
                }
            }
        )) {
            Button("好", role: .cancel) {
                importError = nil
                pcStore.downloadError = nil
            }
        } message: {
            Text(importError ?? pcStore.downloadError ?? "")
        }
        .fullScreenCover(item: $playingLocal) { video in
            LocalPlayerView(video: video)
        }
        .fullScreenCover(item: $playingRemote) { req in
            LocalPlayerView(title: req.title, url: req.url)
        }
    }

    // MARK: - 电脑壁纸库

    private var pcContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                serverAddressCard

                if let error = pcStore.errorMessage {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.wfText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            Task { await pcStore.load(from: settings.pcServerInput) }
                        } label: {
                            Text("重试连接")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.wfAccent)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if pcStore.videos.isEmpty {
                    pcGuideCard
                } else {
                    Text("共 \(pcStore.videos.count) 个视频 · 点封面直接 Wi-Fi 播放，点按钮存到手机离线看")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.wfMuted)

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(pcStore.videos) { item in
                            pcCard(item)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 110)
        }
        .refreshable {
            await pcStore.load(from: settings.pcServerInput)
        }
        .task {
            if pcStore.videos.isEmpty && !settings.pcServerInput.isEmpty {
                await pcStore.load(from: settings.pcServerInput)
            }
        }
    }

    private var serverAddressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("电脑视频服务器地址")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.wfMuted)
            HStack(spacing: 10) {
                TextField("电脑 IP，如 10.60.252.124", text: $settings.pcServerInput)
                    .font(.system(size: 16, weight: .medium))
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Color.wfText)

                Button {
                    Task { await pcStore.load(from: settings.pcServerInput) }
                } label: {
                    if pcStore.isLoading {
                        ProgressView()
                            .tint(Color.wfOnAccent)
                            .frame(minWidth: 56)
                    } else {
                        Text("连接")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.wfOnAccent)
                            .frame(minWidth: 56)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.wfAccent, in: RoundedRectangle(cornerRadius: 10))
                .disabled(pcStore.isLoading)
            }
        }
        .padding(14)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1)
        )
    }

    private var pcGuideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("怎么让电脑里的视频出现在这里？")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.wfText)
            guideLine("1", "电脑双击桌面「QingmuVideoServer」文件夹里的 Start-Video-Server.bat（弹权限点「是」），黑色窗口保持开着。")
            guideLine("2", "iPhone 连上和电脑同一个 Wi-Fi（播放时关掉纯流量只用 Wi-Fi）。")
            guideLine("3", "上方输入电脑 IP（一般就是默认这个）点「连接」。iPhone 第一次会弹「允许查找本地网络设备」，一定要点允许。")
        }
        .padding(14)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1)
        )
    }

    private func guideLine(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.wfAccent)
                .frame(width: 22, height: 22)
                .background(Color.wfAccent.opacity(0.15), in: Circle())
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color.wfMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pcCard(_ item: PCVideoItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard let base = pcStore.connectedBaseURL,
                      let url = item.streamURL(base: base) else { return }
                playingRemote = RemotePlayRequest(title: item.title, url: url)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.wfControl)
                    AsyncImage(url: item.coverURL(base: pcStore.connectedBaseURL)) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            Image(systemName: "play.rectangle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(Color.wfMuted)
                        }
                    }
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 44, height: 44)
                        Image(systemName: "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipped()
            }
            .buttonStyle(.plain)

            Text(item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.wfText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 34, alignment: .topLeading)

            HStack(spacing: 6) {
                Text(item.formattedSize)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.wfMuted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                downloadButton(item)
            }
        }
        .padding(8)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func downloadButton(_ item: PCVideoItem) -> some View {
        if pcStore.downloadingIDs.contains(item.id) {
            ProgressView()
                .controlSize(.small)
        } else if pcStore.downloadedIDs.contains(item.id) {
            Label("已下载", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.wfAccent)
        } else {
            Button {
                Task { await pcStore.download(item, to: library) }
            } label: {
                Label("下载", systemImage: "arrow.down.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.wfControl, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 手机本地

    @ViewBuilder
    private var localContent: some View {
        if library.items.isEmpty {
            VStack {
                Spacer(minLength: 0)
                VStack(spacing: 14) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 38))
                        .foregroundStyle(Color.wfMuted)
                    Text("手机本地还没有视频\n从电脑壁纸库点「下载」，或从文件导入")
                        .font(.system(size: 14))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.wfMuted)
                    Button("从「文件」导入 mp4") {
                        showImporter = true
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
                }
                .padding(20)
                Spacer(minLength: 0)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(library.items) { video in
                        LibraryRow(video: video) {
                            playingLocal = video
                        } onDelete: {
                            library.delete(video)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var failure: String?
            for url in urls {
                do {
                    try library.importFile(from: url)
                } catch {
                    failure = "「\(url.lastPathComponent)」导入失败：\(error.localizedDescription)"
                }
            }
            if let failure { importError = failure }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

struct LibraryRow: View {
    let video: LocalVideo
    let onPlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.wfControl)
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.wfAccent)
                }
                .frame(width: 60, height: 60)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放 \(video.title)")

            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.wfText)
                    .lineLimit(1)
                Text("\(video.formattedSize)  ·  \(Self.dateFormatter.string(from: video.addedAt)) 导入")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.wfMuted)
            }
            Spacer(minLength: 6)
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.wfMuted)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(video.title)")
        }
        .padding(10)
        .background(Color.wfCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.wfSubtle.opacity(0.6), lineWidth: 1)
        )
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
