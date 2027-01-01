import SwiftUI

enum HomeRoute: Hashable {
    case detail(WorkshopItem)
    case settings
    case about
    case library
    case notice
}

/// 工坊首页（对应 WorkshopHomePage）：顶部标题栏 + 搜索/筛选/类型 Tab/排序 + 作品网格 + 分页 Dock。
struct HomeView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var store = WorkshopStore()

    @State private var path: [HomeRoute] = []
    @State private var searchText = ""
    @State private var showFilters = false

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                let columns = landscape ? settings.landscapeColumns : settings.portraitColumns
                ZStack(alignment: .bottom) {
                    Color.wfPage.ignoresSafeArea()

                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                headerRow
                                BrowseControlsView(
                                    searchText: $searchText,
                                    filters: store.filters,
                                    sort: store.sort,
                                    onSubmit: { store.applyQuery(searchText) },
                                    onClearSearch: {
                                        searchText = ""
                                        store.applyQuery("")
                                    },
                                    onAdjust: { showFilters = true },
                                    onChangeFilters: { store.applyFilters($0) },
                                    onChangeSort: { store.changeSort($0) }
                                )
                                gridContent(columns: columns, landscape: landscape)
                                footer
                                    .padding(.bottom, bottomInset)
                            }
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .refreshable {
                            await store.reload()
                        }
                        .overlay(alignment: .bottom) {
                            if settings.browseMode == .paged && !store.items.isEmpty && store.phase != .loading {
                                pageDock(proxy: proxy)
                            }
                        }
                    }
                }
            }
            .background(Color.wfPage.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .detail(let item):
                    DetailView(item: item)
                case .settings:
                    SettingsView()
                case .about:
                    AboutView()
                case .library:
                    LibraryView()
                case .notice:
                    UsageNoticePage()
                }
            }
        }
        .sheet(isPresented: $showFilters) {
            FilterSheet(initial: store.filters) { updated in
                store.applyFilters(updated)
            }
            .presentationDetents([.fraction(0.86)])
            .presentationDragIndicator(.visible)
        }
        .task {
            await startStore()
        }
        .onChange(of: settings.browseMode) { mode in
            store.setBrowseMode(mode)
        }
        .onChange(of: settings.steamAPIKey) { key in
            store.setAPIKey(key)
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 2) {
            Image(systemName: "aqi.medium")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.wfAccent)
            Text("轻幕")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(Color.wfText)
                .kerning(1)
                .padding(.leading, 2)
            Spacer(minLength: 4)
            headerButton("gearshape", label: "设置") { path.append(.settings) }
            headerButton("play.rectangle", label: "本地库") { path.append(.library) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func headerButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color.wfText)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Grid

    private func gridColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(2, count))
    }

    @ViewBuilder
    private func gridContent(columns: Int, landscape: Bool) -> some View {
        let initial = store.phase == .loading && store.items.isEmpty
        let ratio: CGFloat = landscape ? 16.0 / 9.0 : 0.84

        if initial {
            LazyVGrid(columns: gridColumns(columns), spacing: 12) {
                ForEach(0..<6, id: \.self) { _ in
                    PlaceholderTile()
                        .aspectRatio(ratio, contentMode: .fit)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        } else if !store.items.isEmpty {
            LazyVGrid(columns: gridColumns(columns), spacing: 12) {
                ForEach(store.items) { item in
                    NavigationLink(value: HomeRoute.detail(item)) {
                        WallpaperTile(item: item, compact: !landscape && columns >= 4)
                    }
                    .buttonStyle(.plain)
                    .aspectRatio(ratio, contentMode: .fit)
                    .onAppear { prefetchIfNeeded(item) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .id("grid-top")
        }
    }

    private func prefetchIfNeeded(_ item: WorkshopItem) {
        guard settings.browseMode == .infinite else { return }
        guard let index = store.items.firstIndex(where: { $0.id == item.id }) else { return }
        guard index >= store.items.count - 12 else { return }
        Task { [weak store] in
            await store?.loadMore()
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var footer: some View {
        if store.items.isEmpty {
            switch store.phase {
            case .idle, .loading:
                EmptyView()
            case .failed(let message):
                WFStatusView(icon: "wifi.exclamationmark", title: message, actionTitle: "重试") {
                    store.retry()
                }
            case .loaded:
                WFStatusView(icon: "magnifyingglass", title: "没有匹配的作品", actionTitle: "重置搜索和筛选") {
                    resetAll()
                }
            }
        } else {
            VStack(spacing: 10) {
                if store.isLoadingMore {
                    ProgressView().tint(Color.wfMuted)
                } else if let error = store.loadMoreError {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.wfMuted)
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        store.retryLoadMore()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
                    .buttonStyle(.plain)
                } else if settings.browseMode == .infinite && store.hasMorePages {
                    Button("加载更多") {
                        Task { [weak store] in
                            await store?.loadMore()
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.wfAccent)
                    .buttonStyle(.plain)
                } else if settings.browseMode == .infinite {
                    Text("已显示全部作品")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.wfMuted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    private var bottomInset: CGFloat {
        if settings.browseMode == .paged && !store.items.isEmpty { return 84 }
        return 16
    }

    // MARK: - Paged dock

    private func pageDock(proxy: ScrollViewProxy) -> some View {
        let loading = store.phase == .loading
        return HStack(spacing: 4) {
            Button {
                goToPage(store.currentPage - 1, proxy: proxy)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(store.currentPage <= 1 || loading ? Color.wfMuted.opacity(0.4) : Color.wfText)
            .disabled(store.currentPage <= 1 || loading)

            Text("第 \(store.currentPage) / \(store.totalPages) 页")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.wfText)
                .monospacedDigit()
                .padding(.horizontal, 8)

            Button {
                goToPage(store.currentPage + 1, proxy: proxy)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(store.currentPage >= store.totalPages || loading ? Color.wfMuted.opacity(0.4) : Color.wfText)
            .disabled(store.currentPage >= store.totalPages || loading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.wfSubtle.opacity(0.7), lineWidth: 1))
        .padding(.bottom, 14)
    }

    private func goToPage(_ page: Int, proxy: ScrollViewProxy) {
        Task { @MainActor in
            await store.goToPage(page)
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("grid-top", anchor: .top)
            }
        }
    }

    // MARK: - Actions

    private func startStore() async {
        await store.start(mode: settings.browseMode, apiKey: settings.steamAPIKey)
    }

    private func resetAll() {
        searchText = ""
        store.resetSearchAndFilters()
    }
}
