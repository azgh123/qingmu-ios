import Foundation
import Combine

/// 本地库条目：导入到沙盒的本地视频文件（Android 版下载产物在 iOS 上的等价替代）。
struct LocalVideo: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    let fileName: String
    let addedAt: Date
    let fileSize: Int64
    var workshopId: String? = nil
    var coverFileName: String? = nil

    var url: URL {
        LocalMediaStore.mediaDirectory.appendingPathComponent(fileName)
    }

    var coverURL: URL? {
        guard let name = coverFileName, !name.isEmpty else { return nil }
        return LocalMediaStore.mediaDirectory.appendingPathComponent(name)
    }

    var formattedSize: String {
        guard fileSize > 0 else { return "体积未知" }
        let mb = Double(fileSize) / 1_000_000.0
        if mb < 0.1 { return "<0.1 MB" }
        return String(format: "%.1f MB", mb)
    }
}

/// 本地库：文件存放在 Documents/LocalMedia，元数据以 JSON 存进 UserDefaults。
@MainActor
final class LocalMediaStore: ObservableObject {
    @Published private(set) var items: [LocalVideo] = []

    private let defaults: UserDefaults
    private let storageKey = "local.library.v1"

    nonisolated static var mediaDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LocalMedia", isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LocalVideo].self, from: data) {
            items = decoded.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
    }

    /// 从「文件」App 选择的地址复制进沙盒（自动处理安全作用域资源）。
    @discardableResult
    func importFile(from source: URL) throws -> LocalVideo {
        let scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: Self.mediaDirectory, withIntermediateDirectories: true)

        let rawExt = source.pathExtension
        let ext = rawExt.isEmpty ? "mp4" : rawExt
        let id = UUID()
        let fileName = "\(id.uuidString).\(ext)"
        let destination = Self.mediaDirectory.appendingPathComponent(fileName)
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: source, to: destination)

        let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let rawTitle = source.deletingPathExtension().lastPathComponent
        let title = rawTitle.isEmpty ? "未命名视频" : rawTitle

        let video = LocalVideo(id: id, title: title, fileName: fileName, addedAt: Date(), fileSize: size)
        items.insert(video, at: 0)
        persist()
        return video
    }

    /// 从 URLSession 下载完成的临时文件导入（复制进沙盒，避免临时目录被系统清理后失败）。
    @discardableResult
    func importDownloadedFile(at source: URL, title: String, ext: String = "mp4") throws -> LocalVideo {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: Self.mediaDirectory, withIntermediateDirectories: true)

        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ".")).isEmpty
            ? "mp4"
            : ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let id = UUID()
        let fileName = "\(id.uuidString).\(cleanExt)"
        let destination = Self.mediaDirectory.appendingPathComponent(fileName)
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: source, to: destination)

        let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let video = LocalVideo(
            id: id,
            title: cleanTitle.isEmpty ? "电脑壁纸视频" : cleanTitle,
            fileName: fileName,
            addedAt: Date(),
            fileSize: size
        )
        items.insert(video, at: 0)
        persist()
        return video
    }

    /// 工坊视频直接下载完成后登记入库（移动临时文件到 LocalMedia，避免二次拷贝大文件）。
    @discardableResult
    func registerDownloadedVideo(movingFrom staging: URL, title: String, fileSize: Int64, coverData: Data?, workshopId: String?) throws -> LocalVideo {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: Self.mediaDirectory, withIntermediateDirectories: true)
        let id = UUID()
        let fileName = "\(id.uuidString).mp4"
        let destination = Self.mediaDirectory.appendingPathComponent(fileName)
        try? fileManager.removeItem(at: destination)
        try fileManager.moveItem(at: staging, to: destination)

        var coverName: String?
        if let coverData, !coverData.isEmpty {
            let cName = "\(id.uuidString)_cover.jpg"
            let cURL = Self.mediaDirectory.appendingPathComponent(cName)
            if (try? coverData.write(to: cURL)) != nil {
                coverName = cName
            }
        }

        let video = LocalVideo(id: id, title: title, fileName: fileName, addedAt: Date(), fileSize: fileSize,
                               workshopId: workshopId, coverFileName: coverName)
        items.insert(video, at: 0)
        persist()
        return video
    }

    /// 查询某工坊作品是否已下载到本机，已下载则直接返回对应条目
    func existingDownload(workshopId: String) -> LocalVideo? {
        items.first { $0.workshopId == workshopId && FileManager.default.fileExists(atPath: $0.url.path) }
    }

    func delete(_ video: LocalVideo) {
        try? FileManager.default.removeItem(at: video.url)
        if let cover = video.coverURL { try? FileManager.default.removeItem(at: cover) }
        items.removeAll { $0.id == video.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
