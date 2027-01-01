import SwiftUI

/// 筛选弹层（对应 FilterSheet）：类型（含兼容移动设备）、年龄分级、分辨率/题材切换、全选/清空、显示结果。
struct FilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Filters
    @State private var currentTab = "分辨率"
    let onApply: (Filters) -> Void

    init(initial: Filters, onApply: @escaping (Filters) -> Void) {
        _draft = State(initialValue: initial.withMobile(initial.mobileOnly))
        self.onApply = onApply
    }

    private var currentGroup: FilterGroup {
        wfGroups.first { $0.title == currentTab } ?? wfGroups[2]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    groupSection(wfGroups[0], showsMobileChip: true)
                    groupSection(wfGroups[1], showsMobileChip: false)

                    Rectangle()
                        .fill(Color.wfSubtle)
                        .frame(height: 1)
                        .padding(.vertical, 14)

                    HStack(spacing: 0) {
                        ForEach(["分辨率", "题材"], id: \.self) { label in
                            Button {
                                currentTab = label
                            } label: {
                                Text(label)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(label == currentTab ? Color.wfAccent : Color.wfMuted)
                                    .padding(.horizontal, 8)
                                    .frame(height: 44)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 4)
                        groupActions(currentGroup)
                    }

                    WFFlowLayout(spacing: 8, lineSpacing: 2) {
                        ForEach(currentGroup.keys, id: \.self) { tag in
                            chip(tag: tag, group: currentGroup)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            footer
        }
        .background(Color.wfSurface.ignoresSafeArea())
    }

    // MARK: - Pieces

    private var header: some View {
        HStack {
            Text("筛选作品")
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(Color.wfText)
            Spacer()
            Button("重置") {
                draft = Filters()
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.wfAccent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private func groupSection(_ group: FilterGroup, showsMobileChip: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(group.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.wfText)
                Spacer(minLength: 4)
                groupActions(group)
            }
            .padding(.top, 14)

            WFFlowLayout(spacing: 8, lineSpacing: 2) {
                ForEach(group.keys, id: \.self) { tag in
                    chip(tag: tag, group: group)
                }
                if showsMobileChip {
                    WFFilterChip(
                        label: wfMobileLabel,
                        selected: draft.mobileOnly,
                        showsPhoneIcon: true,
                        onTap: { draft = draft.withMobile(!draft.mobileOnly) }
                    )
                }
            }
            .padding(.top, 8)
        }
    }

    private func chip(tag: String, group: FilterGroup) -> some View {
        let title = group.labels[tag] ?? tag
        let selected = draft.selected.contains(tag)
        let disabled = draft.mobileOnly && tag == "Web"
        return WFFilterChip(label: title, selected: selected, disabled: disabled) {
            guard !disabled else { return }
            if selected {
                draft.selected.remove(tag)
            } else {
                draft.selected.insert(tag)
            }
        }
    }

    private func groupActions(_ group: FilterGroup) -> some View {
        let available = group.keys.filter { tag in tag != "Web" || !draft.mobileOnly }
        let count = draft.inGroup(group).count
        let allDisabled = count == available.count
        let clearDisabled = count == 0
        return HStack(spacing: 0) {
            Text("\(count) / \(available.count)")
                .font(.system(size: 13))
                .foregroundStyle(Color.wfMuted)
                .monospacedDigit()
            Button("全选") {
                draft.selected.formUnion(available)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(allDisabled ? Color.wfMuted.opacity(0.4) : Color.wfAccent)
            .disabled(allDisabled)
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            Button("清空") {
                draft.selected.subtract(group.keys)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(clearDisabled ? Color.wfMuted.opacity(0.4) : Color.wfAccent)
            .disabled(clearDisabled)
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var footerLabel: String {
        if draft.onlyWeb && draft.mobileOnly { return "请选择视频或场景" }
        if draft.isEmpty {
            if let title = draft.isEmptyGroupTitle { return "请至少选择一项\(title)" }
            return "请至少选择一项"
        }
        return "显示结果"
    }

    private var footer: some View {
        Button {
            onApply(draft)
            dismiss()
        } label: {
            Text(footerLabel)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(draft.isEmpty ? Color.wfMuted.opacity(0.6) : Color.wfOnAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(draft.isEmpty ? Color.wfControl : Color.wfAccent)
                )
        }
        .buttonStyle(.plain)
        .disabled(draft.isEmpty)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}
