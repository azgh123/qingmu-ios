import Foundation
import Combine

/// 工坊列表状态机：搜索、筛选、排序、分页/无限滚动、重试。
/// 语义对齐 Android 版 `WorkshopHomePage` + `WorkshopPages`（同一时间只有一个请求生效，旧请求丢弃）。
@MainActor
final class WorkshopStore: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var items: [WorkshopItem] = []
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadMoreError: String?
    @Published private(set) var currentPage = 1
    @Published private(set) var totalPages = 1
    @Published private(set) var query = ""
    @Published private(set) var filters: Filters
    @Published private(set) var sort: Ranking
    @Published private(set) var apiKey = ""

    private let repository = WorkshopRepository()
    private let defaults: UserDefaults
    private var generation = 0
    private var pageSize = 50
    private var started = false

    private enum Keys {
        static let selected = "browse.filters.selected"
        static let mobileOnly = "browse.filters.mobileOnly"
        static let sort = "browse.sort"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let mobile = defaults.bool(forKey: Keys.mobileOnly)
        if let saved = defaults.stringArray(forKey: Keys.selected) {
            let restored = Filters(
                selected: Set(saved.filter { wfTagLabels.keys.contains($0) }),
                mobileOnly: mobile
            )
            if !restored.isEmpty {
                self.filters = restored
                self.sort = Ranking(rawValue: defaults.string(forKey: Keys.sort) ?? "") ?? .year
            } else {
                self.filters = Filters()
                self.sort = .year
            }
        } else {
            self.filters = Filters()
            self.sort = .year
        }
    }

    var perPage: Int { pageSize }
    var hasMorePages: Bool { currentPage < totalPages }

    // MARK: - Lifecycle

    func start(mode: BrowseModeSetting, apiKey: String = "") async {
        pageSize = mode == .paged ? 60 : 50
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        started = true
        await reload()
    }

    func setBrowseMode(_ mode: BrowseModeSetting) {
        let size = mode == .paged ? 60 : 50
        guard size != pageSize else { return }
        pageSize = size
        scheduleReload()
    }

    func setAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != apiKey else { return }
        apiKey = trimmed
        scheduleReload()
    }

    // MARK: - User intents

    func applyQuery(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        query = trimmed
        scheduleReload()
    }

    func applyFilters(_ newFilters: Filters) {
        filters = newFilters
        persistBrowseState()
        scheduleReload()
    }

    func changeSort(_ newSort: Ranking) {
        guard newSort != sort else { return }
        sort = newSort
        persistBrowseState()
        scheduleReload()
    }

    /// 「重置搜索和筛选」：清空搜索词并把筛选恢复默认（排序保留，与 Android 版 onReset 一致）
    func resetSearchAndFilters() {
        query = ""
        filters = Filters()
        persistBrowseState()
        scheduleReload()
    }

    func retry() {
        scheduleReload()
    }

    func goToPage(_ page: Int) async {
        let target = min(max(page, 1), max(1, totalPages))
        if target == currentPage {
            if phase == .loading { return }
            if phase == .loaded && !items.isEmpty { return }
        }
        generation += 1
        let gen = generation
        let size = pageSize
        phase = .loading
        isLoadingMore = false
        loadMoreError = nil
        do {
            let result = try await repository.browse(query: query, filters: filters, sort: sort, page: target, perPage: size, apiKey: apiKey)
            guard gen == generation else { return }
            items = result.items
            currentPage = min(target, max(1, result.pages))
            totalPages = max(1, result.pages)
            phase = .loaded
        } catch {
            guard gen == generation else { return }
            if Self.isCancellation(error) { return }
            phase = .failed(Self.message(for: error))
        }
    }

    // MARK: - Loading

    private func scheduleReload() {
        Task { [weak self] in
            await self?.reload()
        }
    }

    func reload() async {
        generation += 1
        let gen = generation
        let size = pageSize
        let currentQuery = query
        let currentFilters = filters
        let currentSort = sort

        phase = .loading
        isLoadingMore = false
        loadMoreError = nil
        items = []
        do {
            let result = try await repository.browse(
                query: currentQuery,
                filters: currentFilters,
                sort: currentSort,
                page: 1,
                perPage: size,
                apiKey: apiKey
            )
            guard gen == generation else { return }
            items = result.items
            currentPage = 1
            totalPages = max(1, result.pages)
            phase = .loaded
        } catch {
            guard gen == generation else { return }
            if Self.isCancellation(error) { return }
            phase = .failed(Self.message(for: error))
        }
    }

    /// 无限滚动：列表滑到尾部附近时追加下一页
    func loadMore() async {
        guard phase == .loaded, !isLoadingMore, loadMoreError == nil, currentPage < totalPages else { return }
        isLoadingMore = true
        let gen = generation
        let next = currentPage + 1
        do {
            let result = try await repository.browse(query: query, filters: filters, sort: sort, page: next, perPage: pageSize, apiKey: apiKey)
            guard gen == generation else {
                isLoadingMore = false
                return
            }
            let existing = Set(items.map(\.id))
            items.append(contentsOf: result.items.filter { !existing.contains($0.id) })
            currentPage = next
            totalPages = max(1, result.pages)
        } catch {
            guard gen == generation else {
                isLoadingMore = false
                return
            }
            if Self.isCancellation(error) {
                isLoadingMore = false
                return
            }
            loadMoreError = Self.message(for: error)
        }
        if gen == generation {
            isLoadingMore = false
        }
    }

    func retryLoadMore() {
        loadMoreError = nil
        Task { [weak self] in
            await self?.loadMore()
        }
    }

    // MARK: - Persistence

    private func persistBrowseState() {
        defaults.set(Array(filters.selected), forKey: Keys.selected)
        defaults.set(filters.mobileOnly, forKey: Keys.mobileOnly)
        defaults.set(sort.rawValue, forKey: Keys.sort)
    }

    private static func message(for error: Error) -> String {
        if let workshopError = error as? WorkshopError {
            return workshopError.errorDescription ?? "无法加载工坊列表，请检查浏览网络后重试"
        }
        return "无法加载工坊列表，请检查浏览网络后重试"
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}
