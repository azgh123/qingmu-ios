import SwiftUI

/// 作品详情（对应 viewer.dart 的 Details）：封面、标题、作者、类型/体积、标签、简介、工坊 ID 与更新时间。
struct DetailView: View {
    let item: WorkshopItem

    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var auth: SteamAuthManager
    @EnvironmentObject private var library: LocalMediaStore
    @State private var fullDescription: String?
    @State private var loadingDescription = false
    @State private var showCover = false

    @State private var downloader = SteamDepotDownloader()
    @State private var isDownloading = false
    @State private var downloadStage = ""
    @State private var downloadFraction: Double = 0
    @State private var downloadError: String?
    @State private var downloadTask: Task<Void, Never>?
    @State private var playingDownloaded: LocalVideo?
    @State private var showSteamLogin = false
    @State private var pendingDownloadAfterLogin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !item.previewUrl.isEmpty {
                    coverSection
                        .padding(.top, 6)
                }

                Text(item.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.wfText)
                    .lineSpacing(4)
                    .padding(.top, 20)
                    .textSelection(.enabled)

                metaRow
                    .padding(.top, 12)

                if !uniqueTags.isEmpty {
                    tagsWrap
                        .padding(.top, 16)
                }

                Rectangle()
                    .fill(Color.wfSubtle)
                    .frame(height: 1)
                    .padding(.vertical, 17)

                descriptionSection

                Text(metaLine)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.wfMuted)
                    .textSelection(.enabled)
                    .padding(.top, 18)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 26)
        }
        .background(Color.wfPage.ignoresSafeArea())
        .navigationTitle("作品详情")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .task(id: item.id) {
            await loadDescription()
        }
        .fullScreenCover(isPresented: $showCover) {
            CoverViewer(url: URL(string: item.preview))
        }
        .fullScreenCover(item: $playingDownloaded) { video in
            LocalPlayerView(video: video)
        }
        .sheet(isPresented: $showSteamLogin, onDismiss: {
            pendingDownloadAfterLogin = false
        }) {
            SteamLoginSheet()
                .environmentObject(auth)
        }
        .onChange(of: auth.isLoggedIn) { logged in
            if logged && pendingDownloadAfterLogin {
                pendingDownloadAfterLogin = false
                showSteamLogin = false
                startDownloadNow()
            }
        }
        .alert("下载提示", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("好", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "")
        }
    }

    // MARK: - Cover

    private var coverSection: some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                showCover = true
            } label: {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: URL(string: item.preview))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.54), in: Circle())
                            .padding(12)
                    }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 400)
            .accessibilityLabel("全屏查看封面")
            Spacer(minLength: 0)
        }
    }

    // MARK: - Meta

    private var metaRow: some View {
        HStack(spacing: 0) {
            if !item.creator.isEmpty {
                Image(systemName: "person")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.wfMuted)
                Text(item.creator)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.wfMuted)
                    .lineLimit(1)
                    .padding(.leading, 5)
                Spacer(minLength: 8)
            } else {
                Spacer(minLength: 0)
            }
            Image(systemName: wfTypeIcon(item.type))
                .font(.system(size: 15))
                .foregroundStyle(Color.wfAccent)
            Text(item.formattedSize)
                .font(.system(size: 15))
                .foregroundStyle(Color.wfAccent)
                .padding(.leading, 5)
        }
    }

    private var uniqueTags: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for tag in item.tags where tag != "Wallpaper" {
            if seen.insert(tag).inserted { out.append(tag) }
        }
        return out
    }

    private var tagsWrap: some View {
        WFFlowLayout(spacing: 7, lineSpacing: 7) {
            ForEach(uniqueTags, id: \.self) { tag in
                WFTagChip(text: tagLabel(tag))
            }
        }
    }

    private func tagLabel(_ tag: String) -> String {
        wfTagLabels[tag] ?? (tag == "Approved" ? "已认证" : tag)
    }

    // MARK: - Description

    private var displayText: String {
        if let fullDescription, !fullDescription.isEmpty { return fullDescription }
        return item.description
    }

    @ViewBuilder
    private var descriptionSection: some View {
        let text = displayText
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(Color.wfText)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } else if loadingDescription {
            ProgressView().tint(Color.wfMuted)
        }
    }

    private func loadDescription() async {
        guard fullDescription == nil else { return }
        loadingDescription = true
        defer { loadingDescription = false }
        do {
            let text = try await WorkshopRepository().description(id: item.id)
            if !text.isEmpty {
                fullDescription = text
            }
        } catch {
            // 抓不到详情页正文时退回 short_description
        }
    }

    private var metaLine: String {
        if item.updatedAt == 0 { return "工坊 ID \(item.id)" }
        let date = Date(timeIntervalSince1970: TimeInterval(item.updatedAt))
        return "工坊 ID \(item.id)  ·  \(Self.dateFormatter.string(from: date)) 更新"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if isDownloading {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(downloadStage)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.wfText)
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(downloadFraction * 100))%")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.wfAccent)
                        Button("取消") {
                            downloadTask?.cancel()
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.leading, 6)
                    }
                    ProgressView(value: downloadFraction)
                        .tint(Color.wfAccent)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }

            HStack(spacing: 10) {
                Button {
                    onMainDownloadButton()
                } label: {
                    Label(mainButtonTitle, systemImage: mainButtonIcon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.wfOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.wfAccent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isDownloading)

                if let url = item.steamPageURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.wfText)
                            .frame(width: 52, height: 52)
                            .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("分享作品链接")
                }
            }

            HStack {
                if let url = item.steamPageURL {
                    Button {
                        openURL(url)
                    } label: {
                        Label("在 Steam 中查看网页", systemImage: "arrow.up.right.square")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.wfMuted)
                    }
                }
                Spacer()
                Text(item.type == "视频" ? "视频类作品支持直下 MP4" : "提示：仅「视频」类型能下出可播 MP4")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.wfMuted)
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.wfPage.ignoresSafeArea(edges: .bottom))
    }

    private var downloadedLocal: LocalVideo? {
        library.existingDownload(workshopId: item.id)
    }

    private var mainButtonTitle: String {
        if isDownloading { return "正在下载到手机…" }
        if downloadedLocal != nil { return "播放已下载的视频" }
        return "下载视频到手机"
    }

    private var mainButtonIcon: String {
        downloadedLocal != nil ? "play.circle.fill" : "arrow.down.circle.fill"
    }

    private func onMainDownloadButton() {
        if let existing = downloadedLocal {
            playingDownloaded = existing
            return
        }
        Task { @MainActor in
            do {
                try await auth.ensureLoggedIn()
                startDownloadNow()
            } catch {
                pendingDownloadAfterLogin = true
                showSteamLogin = true
            }
        }
    }

    private func startDownloadNow() {
        guard !isDownloading else { return }
        downloadError = nil
        downloadFraction = 0
        downloadStage = "准备下载…"
        isDownloading = true

        downloadTask = Task { @MainActor in
            defer {
                isDownloading = false
                downloadTask = nil
            }
            do {
                let video = try await downloader.download(item: item, auth: auth, library: library) { info in
                    downloadStage = info.stage
                    downloadFraction = info.fraction
                }
                downloadFraction = 1
                downloadStage = "已下载到本机"
                playingDownloaded = video
            } catch is CancellationError {
                downloadStage = "已取消下载"
            } catch {
                downloadError = error.localizedDescription
            }
        }
    }
}

/// 全屏封面查看（双指缩放，双击放大 / 还原）。
struct CoverViewer: View {
    let url: URL?
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                RemoteImage(url: url)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(scale)
            }
            .ignoresSafeArea()
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = min(max(lastScale * value, 1), 5)
                    }
                    .onEnded { _ in
                        lastScale = scale
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if scale > 1 {
                        scale = 1
                        lastScale = 1
                    } else {
                        scale = 2
                        lastScale = 2
                    }
                }
            }

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.54), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                    .padding(.leading, 12)
                    .padding(.top, 8)
                    Spacer()
                }
                Spacer()
            }
        }
        .statusBarHidden(true)
    }
}
