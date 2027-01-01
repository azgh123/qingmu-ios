import SwiftUI

/// 首页控制区（对应 BrowseControls）：搜索框 + 筛选按钮；类型快捷 Tab + 排序菜单。
struct BrowseControlsView: View {
    @Binding var searchText: String
    let filters: Filters
    let sort: Ranking
    let onSubmit: () -> Void
    let onClearSearch: () -> Void
    let onAdjust: () -> Void
    let onChangeFilters: (Filters) -> Void
    let onChangeSort: (Ranking) -> Void

    private static let quickTypes: [(key: String, label: String)] = [
        ("", "全部"),
        ("Video", "视频"),
        ("Scene", "场景"),
        ("Web", "网页")
    ]

    private var quickType: String? {
        let selected = filters.inGroup(Filters.typeGroup)
        if selected.count == wfTypes.count { return "" }
        if filters.mobileOnly && selected.count == 2 && !selected.contains("Web") { return "" }
        if selected.count == 1 { return selected.first }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchRow
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
            typeTabRow
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
        }
    }

    private var searchRow: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                Button(action: onSubmit) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.wfMuted)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")

                TextField("搜索创意工坊", text: $searchText)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.wfText)
                    .tint(Color.wfAccent)
                    .submitLabel(.search)
                    .onSubmit { onSubmit() }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                if !searchText.isEmpty {
                    Button(action: onClearSearch) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.wfMuted.opacity(0.8))
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.vertical, 2)
            .background(Color.wfControl, in: RoundedRectangle(cornerRadius: 15, style: .continuous))

            Button(action: onAdjust) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.wfOnAccent)
                    .frame(width: 40, height: 40)
                    .background(Color.wfAccent, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("筛选作品")
        }
    }

    private var typeTabRow: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Self.quickTypes.indices, id: \.self) { index in
                        let option = Self.quickTypes[index]
                        typeTab(option.label, active: option.key == quickType) {
                            select(option.key)
                        }
                    }
                }
            }
            sortMenu
        }
    }

    private func typeTab(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 14, weight: active ? .heavy : .medium))
                    .foregroundStyle(active ? Color.wfAccent : Color.wfMuted)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(active ? Color.wfAccent : Color.clear)
                    .frame(width: active ? 18 : 0, height: 3)
            }
            .frame(minWidth: 46, minHeight: 42)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(Ranking.allCases) { option in
                Button {
                    onChangeSort(option)
                } label: {
                    if option == sort {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Text(sort.shortLabel ?? sort.label)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.wfAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.wfControl, in: Capsule())
        }
        .padding(.leading, 6)
    }

    private func select(_ key: String) {
        if key == quickType { return }
        var next = filters.selected
        next.subtract(wfTypes.keys)
        if key.isEmpty {
            next.formUnion(wfTypes.keys)
        } else {
            next.insert(key)
        }
        let updated = Filters(selected: next).withMobile(filters.mobileOnly && key != "Web")
        onChangeFilters(updated)
    }
}
