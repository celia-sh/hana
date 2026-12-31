import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct VideoDetailScreen: View {
    @Environment(HanaServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage(HanaSettingsKey.defaultVideoQuality) private var defaultVideoQuality = HanaVideoQualityPreference.defaultValue.rawValue
    @AppStorage(HanaSettingsKey.defaultDownloadQuality) private var defaultDownloadQuality = HanaVideoQualityPreference.defaultValue.rawValue
    @AppStorage(HanaSettingsKey.startDownloadsImmediately) private var startDownloadsImmediately = true
    @AppStorage(HanaSettingsKey.warnBeforeMobileDataDownload) private var warnBeforeMobileDataDownload = true
    let videoCode: String
    var isNavigationTop = true
    @State private var state: LoadableState<HanimeVideo> = .idle
    @State private var loadingVideoCode: String?
    @State private var selectedTopTab: HanaVideoDetailTopTab = .details
    @State private var selectedPlaybackLinkID = ""
    @State private var activePlayer: AVPlayer?
    @State private var isPlayerFullscreenPresented = false
    @State private var addedDownloadLinkID: String?
    @State private var pendingAutomaticDownload: DownloadQueueRecord?
    @State private var toastMessage: HanaToastMessage?
    /// Owned here so a layout change, which moves the comments to the other
    /// column, keeps the loaded comments and sort instead of fetching again.
    @State private var commentsModel = HanimeCommentsModel()

    private var displayVideo: HanimeVideo? {
        switch state {
        case .loaded(let video):
            video
        case .idle, .loading, .failed:
            services.repository.cachedVideo(code: videoCode)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = HanaVideoDetailAdaptiveLayout(
                containerWidth: proxy.size.width,
                containerHeight: proxy.size.height,
                horizontalSizeClass: horizontalSizeClass,
                verticalFoldX: HanaVideoDetailAdaptiveLayout.verticalFoldX(in: proxy)
            )
            // Decided here rather than in the loaded view so the loading and
            // failed states lose the title too.
            content(layout: layout)
                .sideBySideNavigationBar(layout.usesSideBySideLayout)
        }
        .navigationTitle("详情")
        .hanaInlineNavigationTitleDisplayMode()
        .hanaToast($toastMessage)
        .toolbar {
            videoQualityToolbar
        }
        .task(id: videoCode) {
            await loadVideoIfNeeded()
        }
        .onChange(of: videoCode) {
            loadingVideoCode = nil
            selectedTopTab = .details
            selectedPlaybackLinkID = ""
            activePlayer = nil
            isPlayerFullscreenPresented = false
            addedDownloadLinkID = nil
            pendingAutomaticDownload = nil
            commentsModel = HanimeCommentsModel()
            Task { await loadVideoIfNeeded() }
        }
        .onChange(of: services.siteSession.lastCookieSyncAt) {
            Task { await reloadAfterCookieSyncIfNeeded() }
        }
        .onChange(of: services.repository.favoriteRevision) { _, _ in
            syncFavoriteStateFromRepository()
        }
        .alert("当前网络可能按流量计费", isPresented: automaticDownloadMobileDataAlertBinding) {
            Button("继续下载") {
                continueAutomaticDownload()
            }
            Button("稍后下载", role: .cancel) {
                pendingAutomaticDownload = nil
            }
        } message: {
            Text("设置里开启了蜂窝网络下载前提醒。")
        }
    }

    @ViewBuilder
    private func content(layout: HanaVideoDetailAdaptiveLayout) -> some View {
        if let video = displayVideo {
            loadedView(video, layout: layout)
        } else if case .failed(let message) = state {
            ContentUnavailableView {
                Label(message, systemImage: "exclamationmark.triangle")
            } actions: {
                Button("重试") {
                    Task { await loadVideo(forceRefresh: true) }
                }
            }
        } else {
            ProgressView("加载视频")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadedView(_ video: HanimeVideo, layout: HanaVideoDetailAdaptiveLayout) -> some View {
        let isSideBySide = layout.usesSideBySideLayout
        // One tree for both layouts: the first scroll view and the player in it keep
        // their place when the screen rotates or unfolds, so playback and expanded
        // text survive. Each column scrolls edge to edge so its indicator sits on the
        // column edge; the page padding lives in the scroll content margins instead.
        return HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    primaryColumn(video)
                    if !isSideBySide {
                        topSwitchBar
                        secondaryColumn(video)
                    }
                }
            }
            .contentMargins(.leading, layout.horizontalPadding, for: .scrollContent)
            .contentMargins(.trailing, isSideBySide ? layout.columnSpacing / 2 : layout.horizontalPadding, for: .scrollContent)
            .contentMargins(.top, layout.verticalPadding, for: .scrollContent)
            .contentMargins(.bottom, isSideBySide ? layout.bottomContentPadding : layout.verticalPadding, for: .scrollContent)
            .refreshable {
                await loadVideo(forceRefresh: true)
            }
            .frame(width: isSideBySide ? layout.horizontalPadding + layout.playerColumnWidth + layout.columnSpacing / 2 : nil)

            if isSideBySide {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        topSwitchBar
                        secondaryColumn(video)
                    }
                }
                .contentMargins(.leading, layout.columnSpacing / 2, for: .scrollContent)
                .contentMargins(.trailing, layout.horizontalPadding, for: .scrollContent)
                .contentMargins(.bottom, layout.bottomContentPadding, for: .scrollContent)
                .refreshable {
                    await loadVideo(forceRefresh: true)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .bottom) {
            VideoHKeyframeCountdownOverlay(
                videoCode: video.videoCode,
                player: activePlayer,
                isSuppressed: isPlayerFullscreenPresented,
                size: .compact
            )
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(10)
        }
    }

    private func primaryColumn(_ video: HanimeVideo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VideoPlayerPanel(
                video: video,
                selectedLinkID: $selectedPlaybackLinkID,
                activePlayer: $activePlayer,
                isFullscreenPresented: $isPlayerFullscreenPresented,
                isActive: isNavigationTop
            )
            VideoArtistSection(video: video)
            VideoDetailHeader(video: video)
            VideoIntroductionPreview(introduction: video.introduction)
            VideoLibraryActionsView(video: video)
            VideoTagStrip(tags: video.tags)
            detailSections(video)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func detailSections(_ video: HanimeVideo) -> some View {
        if let series = video.series {
            VideoSeriesSection(series: series)
        }

        if let originalComicURL = video.originalComicURL {
            DetailSection(title: "原作漫画") {
                Link(destination: originalComicURL) {
                    Label("打开原作漫画", systemImage: "book")
                }
                .buttonStyle(.bordered)
            }
        }

    }

    @ToolbarContentBuilder
    private var videoQualityToolbar: some ToolbarContent {
        if let video = displayVideo, !video.resolutions.isEmpty {
            ToolbarItemGroup(placement: .primaryAction) {
                VideoHKeyframeControls(video: video, player: activePlayer)

                Menu {
                    Picker("播放清晰度", selection: $selectedPlaybackLinkID) {
                        ForEach(video.resolutions) { link in
                            Text(link.quality).tag(link.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "play.rectangle")
                }
                .accessibilityLabel("播放清晰度：\(playbackQualityTitle(for: video))")

                // A tap downloads the quality set in 下载偏好; holding offers the others.
                Menu {
                    Section("下载清晰度") {
                        ForEach(video.resolutions) { link in
                            Button {
                                download(video: video, link: link)
                            } label: {
                                Label(
                                    link.quality,
                                    systemImage: addedDownloadLinkID == link.id ? "checkmark.circle.fill" : "arrow.down.circle"
                                )
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.down.circle")
                } primaryAction: {
                    if let link = preferredLink(in: video, preferenceRawValue: defaultDownloadQuality) {
                        download(video: video, link: link)
                    }
                }
                .accessibilityLabel("下载")
                .accessibilityHint("按下载偏好的清晰度下载，长按可选择其他清晰度")
            }
        }
    }

    private func reloadAfterCookieSyncIfNeeded() async {
        switch state {
        case .failed:
            await loadVideo(forceRefresh: true)
        case .idle, .loading:
            await loadVideoIfNeeded()
        case .loaded:
            return
        }
    }

    private func syncFavoriteStateFromRepository() {
        guard case .loaded(let current) = state,
              let cached = services.repository.cachedVideo(code: videoCode),
              cached != current else {
            return
        }
        syncPlaybackSelection(for: cached)
        state = .loaded(cached)
    }

    @ViewBuilder
    private func secondaryColumn(_ video: HanimeVideo) -> some View {
        switch selectedTopTab {
        case .details:
            RelatedVideosSection(videos: video.relatedVideos, showsTitle: false)
        case .comments:
            HanimeCommentsSection(model: commentsModel, videoCode: video.videoCode, title: video.title, showsTitle: false)
        }
    }

    /// The switcher carries the section title beside it, so the sections below
    /// start without a heading of their own.
    private var topSwitchBar: some View {
        HStack(spacing: 12) {
            Picker("内容", selection: $selectedTopTab) {
                ForEach(HanaVideoDetailTopTab.allCases) { tab in
                    Image(systemName: tab.systemImage)
                        .accessibilityLabel(tab.title)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text(selectedTopTab.title)
                .font(.headline)
            Spacer(minLength: 0)
        }
    }

    private func loadVideoIfNeeded() async {
        guard loadingVideoCode != videoCode else { return }
        switch state {
        case .idle, .loading:
            if restoreCachedVideoIfAvailable() { return }
            await loadVideo(forceRefresh: false)
        case .loaded(let video) where video.videoCode != videoCode:
            if restoreCachedVideoIfAvailable() { return }
            await loadVideo(forceRefresh: false)
        case .loaded, .failed:
            return
        }
    }

    private func restoreCachedVideoIfAvailable() -> Bool {
        guard let cached = services.repository.cachedVideo(code: videoCode) else {
            return false
        }
        syncPlaybackSelection(for: cached)
        state = .loaded(cached)
        loadingVideoCode = nil
        return true
    }

    private func loadVideo(forceRefresh: Bool = true, retriesAfterCancellation: Int = 1) async {
        let requestedCode = videoCode
        guard loadingVideoCode != requestedCode else { return }
        loadingVideoCode = requestedCode
        let previousState = state
        state = .loading
        do {
            let video = try await services.repository.video(
                code: requestedCode,
                cachePolicy: forceRefresh ? .reloadIgnoringCache : .returnCacheDataElseLoad
            )
            guard loadingVideoCode == requestedCode else { return }
            syncPlaybackSelection(for: video)
            state = .loaded(video)
            loadingVideoCode = nil
        } catch {
            guard loadingVideoCode == requestedCode else { return }
            if isCancellation(error) {
                state = stateAfterCancelledLoad(previousState)
                loadingVideoCode = nil
                if !Task.isCancelled, retriesAfterCancellation > 0 {
                    await loadVideo(
                        forceRefresh: forceRefresh,
                        retriesAfterCancellation: retriesAfterCancellation - 1
                    )
                }
                return
            }

            if services.siteSession.handle(error) {
                state = .failed("需要 Cloudflare 验证")
            } else {
                state = .failed(error.localizedDescription)
            }
            loadingVideoCode = nil
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private func stateAfterCancelledLoad(_ previousState: LoadableState<HanimeVideo>) -> LoadableState<HanimeVideo> {
        switch previousState {
        case .loaded:
            previousState
        case .idle, .loading, .failed:
            .idle
        }
    }

    private func syncPlaybackSelection(for video: HanimeVideo) {
        guard !video.resolutions.isEmpty else {
            selectedPlaybackLinkID = ""
            return
        }
        if video.resolutions.contains(where: { $0.id == selectedPlaybackLinkID }) {
            return
        }
        selectedPlaybackLinkID = preferredPlaybackLink(in: video)?.id ?? video.resolutions.first?.id ?? ""
    }

    private func preferredPlaybackLink(in video: HanimeVideo) -> ResolutionLink? {
        preferredLink(in: video, preferenceRawValue: defaultVideoQuality)
    }

    private func preferredLink(in video: HanimeVideo, preferenceRawValue: String) -> ResolutionLink? {
        let normalizedPreference = HanaVideoQualityPreference.normalizedRawValue(preferenceRawValue)
        guard let preference = HanaVideoQualityPreference(rawValue: normalizedPreference) else {
            return video.resolutions.first
        }
        // 没有偏好的清晰度时取不高于偏好的最高一档，避免默认 1080P 时退到 4K。
        return video.resolutions.first { $0.height == preference.height }
            ?? video.resolutions.first { ($0.height ?? .max) <= preference.height }
            ?? video.resolutions.first
    }

    private func playbackQualityTitle(for video: HanimeVideo) -> String {
        video.resolutions.first { $0.id == selectedPlaybackLinkID }?.quality ?? "播放"
    }

    private func download(video: HanimeVideo, link: ResolutionLink) {
        enqueueDownload(video: video, link: link)
        addedDownloadLinkID = link.id
        toastMessage = .success("已加入下载 · \(link.quality)")
    }

    private func enqueueDownload(video: HanimeVideo, link: ResolutionLink) {
        let record = DownloadQueueRecord(
            videoCode: video.videoCode,
            title: video.title,
            coverURLString: video.coverURL?.absoluteString,
            quality: link.quality,
            mediaURLString: link.url.absoluteString
        )
        let videoCode = video.videoCode
        let quality = link.quality
        try? modelContext.delete(
            model: DownloadQueueRecord.self,
            where: #Predicate<DownloadQueueRecord> { item in
                item.videoCode == videoCode && item.quality == quality
            }
        )
        modelContext.insert(record)
        try? modelContext.save()

        guard startDownloadsImmediately else { return }
        startAutomaticDownload(record)
    }

    private func startAutomaticDownload(_ record: DownloadQueueRecord) {
        if warnBeforeMobileDataDownload && services.networkMonitor.shouldTreatAsMetered {
            pendingAutomaticDownload = record
            return
        }
        Task { await startDownload(record) }
    }

    private func continueAutomaticDownload() {
        guard let record = pendingAutomaticDownload else { return }
        pendingAutomaticDownload = nil
        Task { await startDownload(record) }
    }

    private func startDownload(_ record: DownloadQueueRecord) async {
        await HanaDownloadStarter.start(
            record,
            downloadClient: services.downloadClient,
            siteSession: services.siteSession,
            modelContext: modelContext
        )
    }

    private var automaticDownloadMobileDataAlertBinding: Binding<Bool> {
        Binding {
            pendingAutomaticDownload != nil
        } set: { isPresented in
            if !isPresented {
                pendingAutomaticDownload = nil
            }
        }
    }
}

private enum HanaVideoDetailTopTab: String, CaseIterable, Identifiable, Hashable {
    case details
    case comments

    var id: String { rawValue }

    var title: String {
        switch self {
        case .details: "相关影片"
        case .comments: "评论"
        }
    }

    var systemImage: String {
        switch self {
        case .details: "play.rectangle.on.rectangle"
        case .comments: "text.bubble"
        }
    }
}

private extension View {
    /// With two columns side by side the player already says what the page is,
    /// so the title goes. The bar spans both columns but would only follow
    /// whichever scroll view the system picked (the right one), so neither moves it.
    /// Neither modifier branches around the page, so switching layouts keeps its state.
    func sideBySideNavigationBar(_ isSideBySide: Bool) -> some View {
#if os(iOS)
        background {
            if isSideBySide {
                Color.clear.toolbar(removing: .title)
            }
        }
        .navigationBarMinimizationDisabled(isSideBySide)
#else
        self
#endif
    }

#if os(iOS)
    @ViewBuilder
    func navigationBarMinimizationDisabled(_ isDisabled: Bool) -> some View {
        if #available(iOS 27.0, *) {
            toolbarMinimizationBehavior(isDisabled ? .never : .automatic, for: .navigationBar)
        } else {
            self
        }
    }
#endif
}

private struct HanaVideoDetailAdaptiveLayout {
    let containerWidth: CGFloat
    let containerHeight: CGFloat
    let horizontalSizeClass: UserInterfaceSizeClass?
    /// Where a vertical fold crosses the view (iPhone Duo's inner display held
    /// sideways). The column gutter sits on it so neither column spans the fold.
    let verticalFoldX: CGFloat?

    private let compactHorizontalPadding: CGFloat = 20
    private let sideHorizontalPadding: CGFloat = 24
    private let sideColumnSpacing: CGFloat = 28
    private let minimumPlayerWidth: CGFloat = 620
    /// The player may get this narrow when the area is wider than tall: a
    /// full-width player there fills the height and pushes the details off screen.
    private let minimumLandscapePlayerWidth: CGFloat = 400
    private let minimumSideColumnWidth: CGFloat = 300
    private let maximumSideColumnWidth: CGFloat = 520

    var usesSideBySideLayout: Bool {
        guard horizontalSizeClass != .compact else { return false }
        if sideBySideDecisionWidth >= minimumPlayerWidth + minimumSideColumnWidth {
            return true
        }
        return containerWidth > containerHeight
            && sideBySideDecisionWidth >= minimumLandscapePlayerWidth + minimumSideColumnWidth
    }

    static func verticalFoldX(in proxy: GeometryProxy) -> CGFloat? {
#if os(iOS)
        if #available(iOS 27.1, *) {
            // Inactive folds count too, so the columns don't jump while folding.
            let fold = proxy.reservedRegions(kind: .division, options: .includeInactive)
                .first { $0.frame.height > $0.frame.width }
            return fold?.frame.midX
        }
#endif
        return nil
    }

    var horizontalPadding: CGFloat {
        usesSideBySideLayout ? sideHorizontalPadding : compactHorizontalPadding
    }

    var verticalPadding: CGFloat {
        usesSideBySideLayout ? 0 : 16
    }

    var bottomContentPadding: CGFloat {
        usesSideBySideLayout ? 24 : 0
    }

    var columnSpacing: CGFloat {
        usesSideBySideLayout ? sideColumnSpacing : 0
    }

    var contentWidth: CGFloat {
        max(containerWidth - horizontalPadding * 2, 0)
    }

    var playerColumnWidth: CGFloat {
        guard usesSideBySideLayout else { return contentWidth }
        return sideBySideColumnWidths.player
    }

    var sideColumnWidth: CGFloat {
        guard usesSideBySideLayout else { return contentWidth }
        return sideBySideColumnWidths.side
    }

    private var sideBySideAvailableWidth: CGFloat {
        max(containerWidth - horizontalPadding * 2 - columnSpacing, 0)
    }

    private var sideBySideColumnWidths: (player: CGFloat, side: CGFloat) {
        if let foldX = verticalFoldX {
            let player = foldX - horizontalPadding - columnSpacing / 2
            let side = containerWidth - foldX - columnSpacing / 2 - horizontalPadding
            if player >= minimumLandscapePlayerWidth * 0.75, side >= minimumSideColumnWidth * 0.9 {
                return (player, side)
            }
        }
        let sideWidth = min(
            max(sideBySideAvailableWidth * 0.34, minimumSideColumnWidth),
            maximumSideColumnWidth
        )
        return (max(sideBySideAvailableWidth - sideWidth, 0), sideWidth)
    }

    private var sideBySideDecisionWidth: CGFloat {
        max(containerWidth - sideHorizontalPadding * 2 - sideColumnSpacing, 0)
    }
}
