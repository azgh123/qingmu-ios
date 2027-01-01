import Foundation
import Combine

/// 电脑 Wallpaper Engine 目录里共享出来的一个 MP4 视频（由电脑端 video_server.py 提供）。
struct PCVideoItem: Identifiable, Decodable, Hashable {
    let id: String
    let title: String
    let size: Int64
    let urlPath: String
    let coverPath: String

    private enum CodingKeys: String, CodingKey {
        case id, title, size
        case urlPath = "url"
        case coverPath = "cover"
    }

    var formattedSize: String {
        let mb = Double(size) / 1_000_000.0
        if mb >= 1000 {
            return String(format: "%.2f GB", mb / 1000.0)
        }
        return String(format: "%.1f MB", mb)
    }

    func streamURL(base: URL) -> URL? {
        URL(string: urlPath, relativeTo: base)?.absoluteURL
    }

    func coverURL(base: URL?) -> URL? {
        guard !coverPath.isEmpty, let base else { return nil }
        return URL(string: coverPath, relativeTo: base)?.absoluteURL
    }
}

private struct PCVideoListResponse: Decodable {
    let count: Int?
    let videos: [PCVideoItem]
}

enum PCVideoStoreError: LocalizedError {
    case invalidAddress
    case unreachable
    case badResponse

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "地址格式不对，请填电脑 IP，例如 10.60.252.124"
        case .unreachable:
            return "连不上电脑视频服务器。请确认电脑上的黑色服务器窗口开着、防火墙已允许，并且手机和电脑在同一个 Wi-Fi 下。"
        case .badResponse:
            return "电脑服务器返回异常，请重试。"
        }
    }
}

/// 从局域网电脑拉取视频清单、在线播放与下载到本地库。
@MainActor
final class PCVideoStore: ObservableObject {
    @Published private(set) var videos: [PCVideoItem] = []
    @Published private(set) var connectedBaseURL: URL?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var downloadError: String?
    @Published private(set) var downloadingIDs: Set<String> = []
    @Published private(set) var downloadedIDs: Set<String> = []

    static func normalizeBaseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") {
            s = "http://" + s
        }
        guard var comps = URLComponents(string: s),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        if comps.scheme?.isEmpty != false {
            comps.scheme = "http"
        }
        if comps.port == nil {
            comps.port = 18765
        }
        comps.path = ""
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    func load(from input: String) async {
        guard let base = Self.normalizeBaseURL(input) else {
            errorMessage = PCVideoStoreError.invalidAddress.localizedDescription
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let apiURL = base.appendingPathComponent("api/videos")
        do {
            let (data, response) = try await session.data(from: apiURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw PCVideoStoreError.badResponse
            }
            let decoded = try JSONDecoder().decode(PCVideoListResponse.self, from: data)
            videos = decoded.videos
            connectedBaseURL = base
        } catch is CancellationError {
            return
        } catch {
            errorMessage = (error as? PCVideoStoreError)?.localizedDescription
                ?? PCVideoStoreError.unreachable.localizedDescription
        }
    }

    func download(_ item: PCVideoItem, to library: LocalMediaStore) async {
        guard let base = connectedBaseURL,
              let url = item.streamURL(base: base),
              !downloadingIDs.contains(item.id) else {
            return
        }
        downloadingIDs.insert(item.id)
        downloadError = nil
        defer { downloadingIDs.remove(item.id) }

        do {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForResource = 60 * 30
            config.waitsForConnectivity = false
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }

            let (tempURL, _) = try await session.download(from: url)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try library.importDownloadedFile(at: tempURL, title: item.title, ext: "mp4")
            downloadedIDs.insert(item.id)
        } catch {
            downloadError = "「\(item.title)」下载失败：\(error.localizedDescription)"
        }
    }
}
