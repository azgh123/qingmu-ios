import SwiftUI
import UniformTypeIdentifiers

/// 本地库：从「文件」导入 mp4 / mov，列表管理并全屏播放。
/// （Android 版这里放的是从创意工坊下载的 Video / Scene / Web 壁纸；iOS 版改为本地导入视频。）
struct LibraryView: View {
    @EnvironmentObject private var library: LocalMediaStore

    @State private var showImporter = false
    @State private var importError: String?
    @State private var playing: LocalVideo?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.wfPage.ignoresSafeArea()

            if library.items.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    WFStatusView(
                        icon: "play.rectangle",
                        title: "本地库还没有视频\n从「文件」导入 mp4 / mov 后即可全屏播放",
                        actionTitle: "导入视频"
                    ) {
                        showImporter = true
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 60)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(library.items) { video in
                            LibraryRow(video: video) {
                                playing = video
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
        .navigationTitle("本地库")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.movie],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert("导入失败", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("好", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .fullScreenCover(item: $playing) { video in
            LocalPlayerView(video: video)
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
