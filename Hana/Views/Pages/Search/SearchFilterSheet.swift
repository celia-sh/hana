import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SearchFilterSheet: View {
    @Binding var criteria: SearchCriteria
    let lockedQuery: String?
    let onSearch: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: SearchCriteria

    init(
        criteria: Binding<SearchCriteria>,
        lockedQuery: String? = nil,
        onSearch: @escaping () -> Void
    ) {
        _criteria = criteria
        self.lockedQuery = lockedQuery
        self.onSearch = onSearch
        let value = criteria.wrappedValue.applyingLockedQuery(lockedQuery)
        _draft = State(initialValue: value)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基础") {
                    Picker("类型", selection: optionalSelection(\.genre)) {
                        Text("全部").tag("")
                        ForEach(SearchOption.genres) { option in
                            Text(option.title).tag(option.value ?? "")
                        }
                    }

                    Picker("排序", selection: optionalSelection(\.sort)) {
                        Text("默认").tag("")
                        ForEach(SearchOption.sortOptions) { option in
                            Text(option.title).tag(option.value ?? "")
                        }
                    }
                }

                Section("时间") {
                    Picker("日期范围", selection: datePresetSelection) {
                        Text("全部").tag("")
                        ForEach(SearchOption.dateOptions) { option in
                            Text(option.title).tag(option.value ?? "")
                        }
                    }

                    Picker("年份", selection: releaseYearSelection) {
                        Text("全部").tag(0)
                        ForEach(releaseYearOptions, id: \.self) { year in
                            Text("\(year) 年").tag(year)
                        }
                    }

                    Picker("月份", selection: releaseMonthSelection) {
                        Text("全年").tag(0)
                        ForEach(1...12, id: \.self) { month in
                            Text(Calendar.current.shortStandaloneMonthSymbols[month - 1]).tag(month)
                        }
                    }

                    Picker("时长", selection: optionalSelection(\.duration)) {
                        Text("全部").tag("")
                        ForEach(SearchOption.durationOptions) { option in
                            Text(option.title).tag(option.value ?? "")
                        }
                    }
                }

                Section("标签") {
                    NavigationLink {
                        SearchOptionSelectionView(
                            title: String(localized: "标签"),
                            sections: SearchOptionCatalog.tagSections,
                            selectedValues: $draft.tags
                        )
                    } label: {
                        SearchSelectionSummaryRow(title: "已选择", count: draft.tags.count)
                    }
                }

                Section("厂商") {
                    NavigationLink {
                        SearchOptionSelectionView(
                            title: String(localized: "厂商"),
                            sections: SearchOptionCatalog.brandSections,
                            selectedValues: $draft.brands
                        )
                    } label: {
                        SearchSelectionSummaryRow(title: "已选择", count: draft.brands.count)
                    }
                }
            }
            .hanaSheetChrome(title: String(localized: "筛选"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetActionButton(title: "取消", systemImage: "xmark", role: .cancel) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .destructiveAction) {
                    SheetActionButton(title: "重置", systemImage: "eraser", role: .destructive) {
                        draft = SearchCriteria.empty.applyingLockedQuery(lockedQuery)
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    SheetActionButton(title: "完成", systemImage: "checkmark") {
                        criteria = draft.applyingLockedQuery(lockedQuery)
                        dismiss()
                        onSearch()
                    }
                }
            }
        }
    }

    private func optionalSelection(_ keyPath: WritableKeyPath<SearchCriteria, String?>) -> Binding<String> {
        Binding {
            draft[keyPath: keyPath] ?? ""
        } set: { value in
            draft[keyPath: keyPath] = value.isEmpty ? nil : value
        }
    }

    private var datePresetSelection: Binding<String> {
        Binding {
            draft.date ?? ""
        } set: { value in
            draft.date = value.isEmpty ? nil : value
            if !value.isEmpty {
                draft.releaseYear = nil
                draft.releaseMonth = nil
            }
        }
    }

    private var releaseYearSelection: Binding<Int> {
        Binding {
            draft.releaseYear ?? 0
        } set: { value in
            draft.releaseYear = value == 0 ? nil : value
            if value == 0 {
                draft.releaseMonth = nil
            } else {
                draft.date = nil
            }
        }
    }

    private var releaseMonthSelection: Binding<Int> {
        Binding {
            draft.releaseMonth ?? 0
        } set: { value in
            draft.releaseMonth = value == 0 ? nil : value
            if value != 0 {
                draft.releaseYear = draft.releaseYear ?? Calendar.current.component(.year, from: .now)
                draft.date = nil
            }
        }
    }

    private var releaseYearOptions: [Int] {
        let currentYear = Calendar.current.component(.year, from: .now)
        return Array((1990...(currentYear + 1)).reversed())
    }
}

extension View {
    @ViewBuilder
    func searchFilterSheet(
        isPresented: Binding<Bool>,
        criteria: Binding<SearchCriteria>,
        lockedQuery: String?,
        onSearch: @escaping () -> Void
    ) -> some View {
#if os(macOS)
        self
#else
        sheet(isPresented: isPresented) {
            SearchFilterSheet(criteria: criteria, lockedQuery: lockedQuery, onSearch: onSearch)
        }
#endif
    }
}

struct SearchSelectionSummaryRow: View {
    let title: LocalizedStringKey
    let count: Int

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(count == 0 ? "无" : "\(count)")
                .foregroundStyle(.secondary)
        }
    }
}

struct SearchOptionSelectionView: View {
    let title: String
    let sections: [SearchOptionSection]
    @Binding var selectedValues: [String]
    @State private var query = ""

    private var selectedSet: Set<String> {
        Set(selectedValues)
    }

    private var displayedSections: [SearchOptionSection] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return sections.compactMap { section in
            let options = section.options.filter { option in
                if let value = option.value, selectedSet.contains(value) {
                    return false
                }
                guard !text.isEmpty else { return true }
                return option.title.localizedCaseInsensitiveContains(text)
                    || (option.value?.localizedCaseInsensitiveContains(text) == true)
            }
            guard !options.isEmpty else { return nil }
            return SearchOptionSection(title: section.title, options: options)
        }
    }

    var body: some View {
        List {
            Section("已选择") {
                if selectedValues.isEmpty {
                    Text("未选择")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(selectedValues, id: \.self) { value in
                        Button {
                            remove(value)
                        } label: {
                            HStack {
                                Text(displayTitle(for: value))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Button(role: .destructive) {
                        selectedValues = []
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                }
            }

            if sections.isEmpty {
                ContentUnavailableView("选项不可用", systemImage: "exclamationmark.triangle")
                    .listRowBackground(Color.clear)
            } else if displayedSections.isEmpty {
                ContentUnavailableView(emptyOptionsTitle, systemImage: "magnifyingglass")
                    .listRowBackground(Color.clear)
            } else {
                ForEach(displayedSections) { section in
                    Section(section.title) {
                        ForEach(section.options) { option in
                            Button {
                                toggle(option)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(option.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $query, prompt: "搜索以筛选")
    }

    private var emptyOptionsTitle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(localized: "所有选项都已选择") : String(localized: "没有匹配选项")
    }

    private func toggle(_ option: SearchOption) {
        guard let value = option.value, !value.isEmpty else { return }
        if selectedSet.contains(value) {
            remove(value)
        } else {
            selectedValues.append(value)
            selectedValues = normalized(selectedValues)
        }
    }

    private func remove(_ value: String) {
        selectedValues.removeAll { $0 == value }
    }

    private func displayTitle(for value: String) -> String {
        SearchOptionCatalog.title(for: value, in: sections)
    }

    private func normalized(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}
