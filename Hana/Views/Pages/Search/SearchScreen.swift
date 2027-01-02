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

    init(initialCriteria: SearchCriteria = .empty, locksQueryEditing: Bool = false) {
        let normalizedCriteria = initialCriteria.normalized()
        self.locksQueryEditing = locksQueryEditing
        self.lockedQuery = locksQueryEditing ? normalizedCriteria.query.nilIfEmpty : nil
        self.recordsHistory = normalizedCriteria.isEmpty && !locksQueryEditing
        _criteria = State(initialValue: normalizedCriteria)
    }

    var body: some View {
        Group {
            switch state {
            case .idle:
                SearchIdleView(histories: Array(advancedSearchHistory.prefix(12))) { history in
                    apply(history)
                } onDelete: { offsets in
                    deleteHistories(at: offsets, from: Array(advancedSearchHistory.prefix(12)))
                }
            case .loading:
                ProgressView("搜索中")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let videos):
                if videos.isEmpty {
                    ContentUnavailableView("没有结果", systemImage: "magnifyingglass")
                } else {
                    VideoList { layout in
                        VideoSections(
                            videos: videos,
                            layout: layout,
                            showsHeader: !visibleFilterTags.isEmpty
                        ) { video in
                            preloadNextSearchPageIfNeeded(after: video, in: videos)
                        } header: {
                            SearchFilterSummary(tags: visibleFilterTags)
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
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label(message, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("重试") {
                        Task { await search(reset: true) }
                    }
                }
            }
        }
        .navigationTitle(navigationTitleText)
        .hanaNavigationSubtitle(navigationSubtitleText)
        .hanaSearchInput(text: $criteria.query, isEnabled: !locksQueryEditing)
        .onSubmit(of: .search) {
            Task { await search(reset: true) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                SearchFilterToolbarButton(
                    isPresented: $isFilterPresented,
                    criteria: $criteria,
                    lockedQuery: lockedQuery
                ) {
                    Task { await search(reset: true) }
                }

                if isShowingSearchHistory {
                    ToolbarIconButton(title: "清理搜索历史", systemImage: "trash", role: .destructive) {
                        clearAllHistories()
                    }
                }
            }
        }
        .hanaToast($toastMessage)
        .searchFilterSheet(
            isPresented: $isFilterPresented,
            criteria: $criteria,
            lockedQuery: lockedQuery
        ) {
            Task { await search(reset: true) }
        }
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

    private var navigationSubtitleText: String? {
        criteria.hasNonQueryFilters ? String(localized: "已筛选") : nil
    }

    private var hasSearchHistories: Bool {
        !searchHistory.isEmpty || !advancedSearchHistory.isEmpty
    }

    private var visibleFilterTags: [String] {
        var visibleCriteria = criteria
        if lockedQuery != nil {
            visibleCriteria.query = ""
        }
        return visibleCriteria.activeFilters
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

struct SearchIdleView: View {
    let histories: [AdvancedSearchHistoryRecord]
    let onSelect: (AdvancedSearchHistoryRecord) -> Void
    let onDelete: (IndexSet) -> Void

    var body: some View {
        if histories.isEmpty {
            ContentUnavailableView("输入关键词或筛选条件", systemImage: "magnifyingglass")
        } else {
            List {
                Section("最近搜索") {
                    ForEach(histories) { history in
                        Button {
                            onSelect(history)
                        } label: {
                            AdvancedSearchHistoryRow(history: history)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: onDelete)
                }
            }
        }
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

struct SearchFilterSummary: View {
    let tags: [String]

    var body: some View {
        FlowTags(tags: tags)
    }
}
