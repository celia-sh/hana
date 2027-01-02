import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
enum MacOSSearchFilterPane: CaseIterable, Identifiable {
    case basic
    case tags
    case brands

    var id: Self { self }

    var title: String {
        switch self {
        case .basic: String(localized: "基础")
        case .tags: String(localized: "标签")
        case .brands: String(localized: "厂商")
        }
    }
}

struct MacOSSearchFilterPopover: View {
    @Binding var isPresented: Bool
    @Binding var criteria: SearchCriteria
    let lockedQuery: String?
    let onSearch: () -> Void

    @State private var draft: SearchCriteria
    @State private var pane: MacOSSearchFilterPane = .basic

    init(
        isPresented: Binding<Bool>,
        criteria: Binding<SearchCriteria>,
        lockedQuery: String?,
        onSearch: @escaping () -> Void
    ) {
        _isPresented = isPresented
        _criteria = criteria
        self.lockedQuery = lockedQuery
        self.onSearch = onSearch
        _draft = State(initialValue: criteria.wrappedValue.applyingLockedQuery(lockedQuery))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("筛选类别", selection: $pane) {
                ForEach(MacOSSearchFilterPane.allCases) { pane in
                    Text(paneTitle(pane)).tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()

            footer
        }
        .frame(width: 400, height: pane == .basic ? 360 : 500)
        .onAppear {
            draft = criteria.applyingLockedQuery(lockedQuery)
        }
    }

    /// Segment titles carry the number of picked options, so the counts stay visible
    /// without a separate summary line.
    private func paneTitle(_ pane: MacOSSearchFilterPane) -> String {
        let count: Int
        switch pane {
        case .basic:
            count = draft.activeFilters.count - draft.tags.count - draft.brands.count
        case .tags:
            count = draft.tags.count
        case .brands:
            count = draft.brands.count
        }
        return count > 0 ? "\(pane.title) \(count)" : pane.title
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .basic:
            MacOSSearchBasicFilterPane(
                draft: $draft,
                datePresetSelection: datePresetSelection,
                releaseYearSelection: releaseYearSelection,
                releaseMonthSelection: releaseMonthSelection,
                releaseYearOptions: releaseYearOptions
            )
        case .tags:
            MacOSSearchOptionPane(
                title: String(localized: "标签"),
                sections: SearchOptionCatalog.tagSections,
                selectedValues: $draft.tags
            )
        case .brands:
            MacOSSearchOptionPane(
                title: String(localized: "厂商"),
                sections: SearchOptionCatalog.brandSections,
                selectedValues: $draft.brands
            )
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("重置") {
                draft = SearchCriteria.empty.applyingLockedQuery(lockedQuery)
            }
            .disabled(!draft.hasNonQueryFilters)

            Spacer()

            Button("取消") {
                isPresented = false
            }
            .keyboardShortcut(.cancelAction)

            Button("搜索") {
                criteria = draft.applyingLockedQuery(lockedQuery)
                isPresented = false
                onSearch()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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

struct MacOSSearchBasicFilterPane: View {
    @Binding var draft: SearchCriteria
    let datePresetSelection: Binding<String>
    let releaseYearSelection: Binding<Int>
    let releaseMonthSelection: Binding<Int>
    let releaseYearOptions: [Int]

    var body: some View {
        Form {
            Section {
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

            Section {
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
        }
        .pickerStyle(.menu)
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func optionalSelection(_ keyPath: WritableKeyPath<SearchCriteria, String?>) -> Binding<String> {
        Binding {
            draft[keyPath: keyPath] ?? ""
        } set: { value in
            draft[keyPath: keyPath] = value.isEmpty ? nil : value
        }
    }
}

struct MacOSSearchOptionPane: View {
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("搜索\(title)", text: $query)
                    .textFieldStyle(.roundedBorder)

                if !selectedValues.isEmpty {
                    Button("清空") {
                        selectedValues = []
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !selectedValues.isEmpty {
                        optionGroup(Text("已选择")) {
                            ForEach(selectedValues, id: \.self) { value in
                                MacOSSearchOptionChip(title: displayTitle(for: value), isSelected: true) {
                                    remove(value)
                                }
                            }
                        }
                    }

                    if sections.isEmpty {
                        ContentUnavailableView("选项不可用", systemImage: "exclamationmark.triangle")
                    } else if displayedSections.isEmpty {
                        ContentUnavailableView(emptyOptionsTitle, systemImage: "magnifyingglass")
                    } else {
                        ForEach(displayedSections) { section in
                            optionGroup(sections.count > 1 ? Text(section.title) : nil) {
                                ForEach(section.options) { option in
                                    MacOSSearchOptionChip(title: option.title, isSelected: false) {
                                        toggle(option)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

    private func optionGroup<Chips: View>(_ title: Text?, @ViewBuilder chips: () -> Chips) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                title
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            FlowTagLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                chips()
            }
        }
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

/// A toggleable option in the macOS filter popover. Selected chips are filled with
/// the accent colour and show a remove mark.
struct MacOSSearchOptionChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                if isSelected {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                }
            }
            .font(.callout)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSelected ? "移除" : "选择")
    }
}
#endif
