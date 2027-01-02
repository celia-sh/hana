import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SearchScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SearchHistoryRecord.createdAt, order: .reverse) private var searchHistory: [SearchHistoryRecord]
    @Query(sort: \AdvancedSearchHistoryRecord.createdAt, order: .reverse) private var advancedSearchHistory: [AdvancedSearchHistoryRecord]
    private let locksQueryEditing: Bool
    private let lockedQuery: String?
    /// Only searches typed or filtered on the search tab go into history; following
    /// a tag or an artist from a video page is browsing, not searching.
    private let recordsHistory: Bool
    @State private var criteria: SearchCriteria
    @State private var state: LoadableState<[VideoItem]> = .idle
    @State private var currentPage = 1
    @State private var canLoadMore = false
    @State private var isLoadingMore = false
    @State private var loadMoreError: String?
    @State private var isFilterPresented = false
    @State private var hasLoadedInitialCriteria = false
    @State private var toastMessage: ToastMessage?
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var listWidth: CGFloat = 0
#endif

    init(initialCriteria: SearchCriteria = .empty, locksQueryEditing: Bool = false) {
        let normalizedCriteria = initialCriteria.normalized()
        self.locksQueryEditing = locksQueryEditing
        self.lockedQuery = locksQueryEditing ? normalizedCriteria.query.nilIfEmpty : nil
        self.recordsHistory = normalizedCriteria.isEmpty && !locksQueryEditing
        _criteria = State(initialValue: normalizedCriteria)
    }

    var body: some View {
        content
        .navigationTitle(navigationTitleText)
        .hanaSearchInput(text: $criteria.query, isEnabled: !locksQueryEditing)
        .onSubmit(of: .search) {
            Task { await search(reset: true) }
        }
#if os(iOS)
        // In compact width the search tab has no bar: its field lives in the tab
        // bar, and a large title that collapsed when the field activated made the
        // page jump and flash. In regular width the field is in the bar, so it stays.
        // The history is cleared from its section header either way.
        .toolbarVisibility(
            recordsHistory && horizontalSizeClass == .compact ? .hidden : .automatic,
            for: .navigationBar
        )
#else
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SearchFilterToolbarButton(
                    isPresented: $isFilterPresented,
                    criteria: $criteria,
                    lockedQuery: lockedQuery
                ) {
                    Task { await search(reset: true) }
                }
            }

            if isShowingSearchHistory {
                ToolbarItem(placement: .primaryAction) {
                    ToolbarIconButton(title: "清理搜索历史", systemImage: "trash", role: .destructive) {
                        clearAllHistories()
                    }
                }
            }
        }
#endif
        .hanaToast($toastMessage)
        .task {
            guard !hasLoadedInitialCriteria else { return }
            hasLoadedInitialCriteria = true
            if !criteria.isEmpty {
                await search(reset: true)
            }
        }
        .onChange(of: services.siteSession.lastCookieSyncAt) {
            if !criteria.isEmpty {
                Task { await search(reset: true) }
            }
        }
    }

    private var navigationTitleText: String {
        lockedQuery ?? String(localized: "搜索")
    }

    private var hasSearchHistories: Bool {
        !searchHistory.isEmpty || !advancedSearchHistory.isEmpty
    }

    private var recentHistories: [AdvancedSearchHistoryRecord] {
        Array(advancedSearchHistory.prefix(12))
    }

    /// On iOS the filters are a row of glass chips at the top of the page instead
    /// of a toolbar button and a filter sheet. They sit in a
    /// `safeAreaBar` of the content column (beside a sidebar, if there is one), so
    /// they stay on screen while the search tab hides the navigation bar, run to
    /// the safe area, and stay the same views while the results reload. macOS keeps
    /// the toolbar button and its popover.
    @ViewBuilder
    private var content: some View {
#if os(iOS)
        VideoList { layout in
            switch state {
            case .idle:
                SearchHistorySection(histories: recentHistories, onSelect: apply, onClear: clearAllHistories) { offsets in
                    deleteHistories(at: offsets, from: recentHistories)
                }
            case .loaded(let videos) where !videos.isEmpty:
                resultSections(videos, layout: layout)
            default:
                EmptyView()
            }
        }
        .overlay {
            switch state {
            case .idle:
                if recentHistories.isEmpty {
                    SearchPromptView()
                }
            case .loading:
                SearchLoadingView()
            case .loaded(let videos):
                if videos.isEmpty {
                    SearchNoResultsView()
                }
            case .failed(let message):
                failureView(message)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            // UIKit picks the margin from the whole width, safe area included
            // (the Duo's outer display is 466 pt, about 400 beside its status column).
            proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
        } action: { width in
            listWidth = width
        }
        // Pinned: with the automatic style, the edge effect behind the chips
        // dropped out whenever the chip row bounced past its start, so the
        // background flashed while the chips were dragged.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaBar(edge: .top) {
            SearchFilterChips(criteria: $criteria, sideMargin: sideMargin) {
                Task { await search(reset: true) }
            }
        }
#else
        switch state {
        case .idle:
            if recentHistories.isEmpty {
                SearchPromptView()
            } else {
                List {
                    SearchHistorySection(histories: recentHistories, onSelect: apply) { offsets in
                        deleteHistories(at: offsets, from: recentHistories)
                    }
                }
            }
        case .loading:
            SearchLoadingView()
        case .loaded(let videos):
            if videos.isEmpty {
                SearchNoResultsView()
            } else {
                VideoList { layout in
                    resultSections(videos, layout: layout)
                }
            }
        case .failed(let message):
            failureView(message)
        }
#endif
    }

#if os(iOS)
    /// The list's own inset-grouped side margin, which the chip row repeats. Both
    /// add it to the safe area, so the chips line up with the cards next to the
    /// iPhone Duo's status column and vertical bar. Setting the list's margin
    /// with `contentMargins` instead would pin it from the screen edge: section
    /// backgrounds and list rows would run under the vertical bar.
    ///
    /// The system margin is 16 on narrow iPhones and 20 from Plus/Max widths up
    /// and in regular width. Measured 2027-01-02: iPhone 18 Pro (402 pt) 16,
    /// 18 Pro Max (440 pt) 20, iPhone Duo outer display (466 pt) 20, inner
    /// display and iPad mini 20. The 414 boundary is UIKit's Plus width, not
    /// measured (iPhone Air, 420 pt, wasn't available).
    private var sideMargin: CGFloat {
        horizontalSizeClass == .regular || listWidth >= 414 ? 20 : 16
    }
#endif

    @ViewBuilder
    private func resultSections(_ videos: [VideoItem], layout: VideoListLayout) -> some View {
        VideoSections(videos: videos, layout: layout) { video in
            preloadNextSearchPageIfNeeded(after: video, in: videos)
        }

        Section {
            PagingFooter(
                hasMore: canLoadMore,
                isLoading: isLoadingMore,
                errorMessage: loadMoreError,
                pageID: currentPage,
                loadMore: loadNextSearchPageIfNeeded
            ) {
                loadMoreError = nil
                loadNextSearchPageIfNeeded()
            }
        }
    }

    private func failureView(_ message: String) -> some View {
        ContentUnavailableView {
            Label(message, systemImage: "exclamationmark.triangle")
        } actions: {
            Button("重试") {
                Task { await search(reset: true) }
            }
        }
    }

    private var isShowingSearchHistory: Bool {
        if case .idle = state {
            return hasSearchHistories
        }
        return false
    }

    private func search(reset: Bool) async {
        let nextCriteria = criteria.applyingLockedQuery(lockedQuery).normalized()
        guard !nextCriteria.isEmpty else {
            criteria = nextCriteria
            state = .idle
            return
        }

        criteria = nextCriteria
        let page = reset ? 1 : currentPage + 1
        if reset {
            state = .loading
            canLoadMore = false
            loadMoreError = nil
        } else {
            guard canLoadMore, !isLoadingMore else { return }
            isLoadingMore = true
        }
        defer { isLoadingMore = false }

        do {
            let videos = try await services.repository.search(criteria: nextCriteria, page: page)
            currentPage = page
            if recordsHistory, reset {
                saveSearch(nextCriteria)
            }
            if !reset, case .loaded(let currentVideos) = state {
                let merged = mergedVideos(currentVideos, videos)
                // A page of nothing but repeats also ends the list; asking again
                // would only fetch the same page.
                canLoadMore = merged.count > currentVideos.count
                state = .loaded(merged)
            } else {
                canLoadMore = !videos.isEmpty
                state = .loaded(videos)
            }
        } catch {
            if !reset, case .loaded = state {
                guard !(error is CancellationError) else { return }
                loadMoreError = InfiniteScrollPreload.failureMessage(for: error, session: services.siteSession)
            } else {
                let message = InfiniteScrollPreload.failureMessage(for: error, session: services.siteSession)
                state = .failed(message)
            }
        }
    }

    private func mergedVideos(_ current: [VideoItem], _ next: [VideoItem]) -> [VideoItem] {
        (current + next).deduplicatedByVideoCode()
    }

    private func loadNextSearchPageIfNeeded() {
        guard canLoadMore, !isLoadingMore, loadMoreError == nil else { return }
        Task { await search(reset: false) }
    }

    private func preloadNextSearchPageIfNeeded(after video: VideoItem, in videos: [VideoItem]) {
        guard InfiniteScrollPreload.shouldLoadNextPage(
            currentID: video.videoCode,
            orderedIDs: videos.map(\.videoCode)
        ) else {
            return
        }
        loadNextSearchPageIfNeeded()
    }

    private func saveSearch(_ criteria: SearchCriteria) {
        let criteria = criteria.normalized()
        guard !criteria.isEmpty else { return }
        let query = criteria.summary
        let key = criteria.historyKey
        try? modelContext.delete(
            model: SearchHistoryRecord.self,
            where: #Predicate<SearchHistoryRecord> { record in
                record.query == query
            }
        )
        try? modelContext.delete(
            model: AdvancedSearchHistoryRecord.self,
            where: #Predicate<AdvancedSearchHistoryRecord> { record in
                record.criteriaKey == key
            }
        )
        modelContext.insert(SearchHistoryRecord(query: query))
        modelContext.insert(AdvancedSearchHistoryRecord(criteria: criteria))
        try? modelContext.save()
    }

    private func apply(_ history: AdvancedSearchHistoryRecord) {
        criteria = history.criteria
        Task { await search(reset: true) }
    }

    private func deleteHistories(at offsets: IndexSet, from histories: [AdvancedSearchHistoryRecord]) {
        for index in offsets where histories.indices.contains(index) {
            let history = histories[index]
            let query = history.summary
            try? modelContext.delete(
                model: SearchHistoryRecord.self,
                where: #Predicate<SearchHistoryRecord> { record in
                    record.query == query
                }
            )
            modelContext.delete(history)
        }
        try? modelContext.save()
    }

    private func clearAllHistories() {
        searchHistory.forEach(modelContext.delete)
        advancedSearchHistory.forEach(modelContext.delete)
        do {
            try modelContext.save()
            toastMessage = .success(String(localized: "搜索历史已清理"))
        } catch {
            toastMessage = .info(String(localized: "清理搜索历史失败"))
        }
    }
}

struct SearchFilterToolbarButton: View {
    @Binding var isPresented: Bool
    @Binding var criteria: SearchCriteria
    let lockedQuery: String?
    let onSearch: () -> Void

    var body: some View {
        let button = Button {
            isPresented = true
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .tint(criteria.hasNonQueryFilters ? .accentColor : nil)
        .accessibilityLabel("筛选")

#if os(macOS)
        button
            .popover(isPresented: $isPresented, arrowEdge: .top) {
                MacOSSearchFilterPopover(
                    isPresented: $isPresented,
                    criteria: $criteria,
                    lockedQuery: lockedQuery,
                    onSearch: onSearch
                )
            }
#else
        button
#endif
    }
}

struct SearchHistorySection: View {
    let histories: [AdvancedSearchHistoryRecord]
    let onSelect: (AdvancedSearchHistoryRecord) -> Void
    /// Shown as a Clear button in the header when set.
    var onClear: (() -> Void)?
    let onDelete: (IndexSet) -> Void

    var body: some View {
        if !histories.isEmpty {
            Section {
                ForEach(histories) { history in
                    Button {
                        onSelect(history)
                    } label: {
                        AdvancedSearchHistoryRow(history: history)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: onDelete)
            } header: {
                HStack {
                    Text("最近搜索")
                    Spacer()
                    if let onClear {
                        Button("清除", action: onClear)
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("清理搜索历史"))
                    }
                }
            }
        }
    }
}

private struct SearchPromptView: View {
    var body: some View {
        ContentUnavailableView("输入关键词或筛选条件", systemImage: "magnifyingglass")
    }
}

private struct SearchLoadingView: View {
    var body: some View {
        ProgressView("搜索中")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SearchNoResultsView: View {
    var body: some View {
        ContentUnavailableView("没有结果", systemImage: "magnifyingglass")
    }
}

struct AdvancedSearchHistoryRow: View {
    let history: AdvancedSearchHistoryRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(history.summary)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)

            Text(history.createdAt.hanaDateTimeText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

#if os(iOS)
/// One glass chip per filter, in a list row lined up with the cards below. A chip
/// shows the chosen value (or a count for tags and brands) and is tinted while set.
/// Single choices open a menu and apply at once; tags and brands open a picker.
struct SearchFilterChips: View {
    @Binding var criteria: SearchCriteria
    /// The list's side margin; the first and last chip rest on the cards' edges.
    let sideMargin: CGFloat
    let onChange: () -> Void

    @State private var pickedSections: PickedSections?

    var body: some View {
        // The row runs to the safe area; its ends rest on the cards' edges.
        EdgeFadingScrollView(margin: sideMargin) {
            HStack(spacing: 8) {
                optionMenu(
                    category: String(localized: "类型"),
                    allTitle: String(localized: "全部"),
                    options: SearchOption.genres,
                    keyPath: \.genre
                )
                optionMenu(
                    category: String(localized: "排序"),
                    allTitle: String(localized: "默认"),
                    options: SearchOption.sortOptions,
                    keyPath: \.sort
                )
                dateMenu
                optionMenu(
                    category: String(localized: "时长"),
                    allTitle: String(localized: "全部"),
                    options: SearchOption.durationOptions,
                    keyPath: \.duration
                )
                pickerChip(.tags)
                pickerChip(.brands)
            }
            .padding(.vertical, 6)
            // A chip that changes width slides its neighbours along; the tint and
            // the title morph.
            .animation(.snappy, value: criteria)
        }
        .sheet(item: $pickedSections) { picked in
            SearchOptionPickerSheet(
                title: picked.title,
                sections: picked.sections,
                selectedValues: criteria[keyPath: picked.keyPath]
            ) { values in
                update { $0[keyPath: picked.keyPath] = values }
            }
        }
    }

    private func optionMenu(
        category: String,
        allTitle: String,
        options: [SearchOption],
        keyPath: WritableKeyPath<SearchCriteria, String?>
    ) -> some View {
        let value = criteria.normalized()[keyPath: keyPath]
        return Menu {
            Picker(category, selection: Binding {
                criteria.normalized()[keyPath: keyPath] ?? ""
            } set: { newValue in
                update { $0[keyPath: keyPath] = newValue.isEmpty ? nil : newValue }
            }) {
                Text(allTitle).tag("")
                ForEach(options) { option in
                    Text(option.title).tag(option.value ?? "")
                }
            }
        } label: {
            SearchFilterChipLabel(
                title: value.map { SearchOptionCatalog.title(for: $0, in: options) } ?? category,
                isActive: value != nil
            )
        }
        .buttonStyle(.plain)
    }

    private var dateMenu: some View {
        let normalized = criteria.normalized()
        let title = normalized.date.map { SearchOptionCatalog.title(for: $0, in: SearchOption.dateOptions) }
            ?? normalized.releaseDateText
        return Menu {
            // With a year chosen no range is ticked, and 全部 clears the year too.
            Picker("日期范围", selection: Binding {
                criteria.releaseYear == nil ? criteria.date ?? "" : Self.yearChosenTag
            } set: { value in
                update {
                    $0.setDatePreset(value.isEmpty ? nil : value)
                    if value.isEmpty { $0.setReleaseYear(nil) }
                }
            }) {
                Text("全部").tag("")
                ForEach(SearchOption.dateOptions) { option in
                    Text(option.title).tag(option.value ?? "")
                }
            }

            Picker("年份", selection: Binding {
                criteria.releaseYear ?? 0
            } set: { value in
                update { $0.setReleaseYear(value == 0 ? nil : value) }
            }) {
                Text("全部").tag(0)
                ForEach(SearchCriteria.releaseYearOptions, id: \.self) { year in
                    Text("\(String(year)) 年").tag(year) // String: no digit grouping ("2,025")
                }
            }
            .pickerStyle(.menu)

            Picker("月份", selection: Binding {
                criteria.releaseMonth ?? 0
            } set: { value in
                update { $0.setReleaseMonth(value == 0 ? nil : value) }
            }) {
                Text("全年").tag(0)
                ForEach(1...12, id: \.self) { month in
                    Text(Calendar.current.shortStandaloneMonthSymbols[month - 1]).tag(month)
                }
            }
            .pickerStyle(.menu)
        } label: {
            SearchFilterChipLabel(title: title ?? String(localized: "时间"), isActive: title != nil)
        }
        .buttonStyle(.plain)
    }

    private static let yearChosenTag = "year"

    /// Applies a change and searches again, unless the choice is the one already made.
    private func update(_ change: (inout SearchCriteria) -> Void) {
        var next = criteria
        change(&next)
        guard next.normalized() != criteria.normalized() else { return }
        criteria = next
        onChange()
    }

    private func pickerChip(_ picked: PickedSections) -> some View {
        let count = criteria.normalized()[keyPath: picked.keyPath].count
        return Button {
            pickedSections = picked
        } label: {
            SearchFilterChipLabel(title: picked.title, count: count > 0 ? count : nil, isActive: count > 0)
        }
        .buttonStyle(.plain)
    }

    enum PickedSections: String, Identifiable {
        case tags
        case brands

        var id: String { rawValue }

        var title: String {
            switch self {
            case .tags: String(localized: "标签")
            case .brands: String(localized: "厂商")
            }
        }

        var sections: [SearchOptionSection] {
            switch self {
            case .tags: SearchOptionCatalog.tagSections
            case .brands: SearchOptionCatalog.brandSections
            }
        }

        var keyPath: WritableKeyPath<SearchCriteria, [String]> {
            switch self {
            case .tags: \.tags
            case .brands: \.brands
            }
        }
    }
}

/// A capsule of Liquid Glass, filled with the accent color while its filter is set.
private struct SearchFilterChipLabel: View {
    let title: String
    var count: Int?
    let isActive: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .lineLimit(1)
                .contentTransition(.interpolate)
            if let count {
                Text(count, format: .number)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .font(.subheadline.weight(isActive ? .semibold : .regular))
        .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        // The tint is a fill over the glass rather than the glass's own tint, which
        // only caught up with a change a second or two later.
        .background(Color.accentColor.opacity(isActive ? 1 : 0), in: .capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
    }
}

/// Tags or brands: changes apply when the sheet is confirmed.
private struct SearchOptionPickerSheet: View {
    let title: String
    let sections: [SearchOptionSection]
    let onDone: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: [String]

    init(title: String, sections: [SearchOptionSection], selectedValues: [String], onDone: @escaping ([String]) -> Void) {
        self.title = title
        self.sections = sections
        self.onDone = onDone
        _draft = State(initialValue: selectedValues)
    }

    var body: some View {
        NavigationStack {
            SearchOptionSelectionView(title: title, sections: sections, selectedValues: $draft)
                .hanaSheetChrome(title: title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetActionButton(title: "取消", systemImage: "xmark", role: .cancel) {
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        SheetActionButton(title: "完成", systemImage: "checkmark") {
                            dismiss()
                            onDone(draft)
                        }
                    }
                }
        }
    }
}
#endif
