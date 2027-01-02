import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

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
