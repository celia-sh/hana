import Nuke
import NukeUI
import SwiftData
import SwiftUI

struct VideoMetadataItem: Hashable {
    let text: String
    let systemImage: String?

    init(_ text: String, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }
}

struct VideoGridCardStyle: Hashable {
    enum Background: Hashable {
        case none
        case thinMaterial
        case secondaryFill
    }

    var coverAspectRatio: CGFloat = 16.0 / 9.0
    var coverCornerRadius: CGFloat = 10
    var cardCornerRadius: CGFloat = 10
    var spacing: CGFloat = 8
    var contentPadding: CGFloat = 0
    var titleFont: Font = .subheadline.weight(.semibold)
    var titleLineLimit: Int = 2
    var metadataSpacing: CGFloat = 8
    var background: Background = .none
    var showsPlayedIndicator: Bool = true
    /// Rings the cover in the accent colour with a play badge (the video on screen).
    var marksCurrentVideo: Bool = false

    static let portrait = VideoGridCardStyle(coverAspectRatio: 120.0 / 176.0)
    static let plain = VideoGridCardStyle(contentPadding: 0, background: .none)
}

struct VideoListRowStyle: Hashable {
    var coverSize: CGSize = CGSize(width: 128, height: 72)
    var coverCornerRadius: CGFloat = 6
    var spacing: CGFloat = 12
    var textSpacing: CGFloat = 4
    var titleFont: Font = .headline
    var titleLineLimit: Int = 2
    var metadataSpacing: CGFloat = 8
    var verticalPadding: CGFloat = 0
    var showsPlayedIndicator: Bool = true

    static let compact = VideoListRowStyle(coverSize: CGSize(width: 72, height: 44), titleLineLimit: 1)
}

struct VideoGridCard: View {
    @AppStorage(SettingsKey.showPlayedIndicator) private var showPlayedIndicator = false

    let title: String
    let videoCode: String
    let coverURL: URL?
    let metadataItems: [VideoMetadataItem]
    let style: VideoGridCardStyle

    init(info: VideoItem, style: VideoGridCardStyle? = nil) {
        self.init(
            title: info.title,
            videoCode: info.videoCode,
            coverURL: info.coverURL,
            metadataItems: Self.metadataItems(for: info),
            style: style ?? Self.style(for: info)
        )
    }

    static func preferredWidth(for info: VideoItem, normal: CGFloat = 180, portrait: CGFloat = 132) -> CGFloat {
        switch info.style {
        case .normal:
            normal
        case .compact:
            portrait
        }
    }

    init(
        title: String,
        videoCode: String,
        coverURL: URL?,
        metadataItems: [VideoMetadataItem] = [],
        style: VideoGridCardStyle = VideoGridCardStyle()
    ) {
        self.title = title
        self.videoCode = videoCode
        self.coverURL = coverURL
        self.metadataItems = metadataItems
        self.style = style
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style.spacing) {
            VideoCoverBox(
                url: coverURL,
                watchedBadgeVideoCode: watchedBadgeVideoCode,
                cornerRadius: style.coverCornerRadius,
                aspectRatio: style.coverAspectRatio,
                marksCurrentVideo: style.marksCurrentVideo
            )

            // Reserving the lines keeps covers and metadata level across a row.
            Text(title)
                .font(style.titleFont)
                .lineLimit(style.titleLineLimit, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            VideoMetadata(items: metadataItems, spacing: style.metadataSpacing)
        }
        .padding(style.contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(VideoCardBackgroundModifier(background: style.background, cornerRadius: style.cardCornerRadius))
    }

    /// Nil when the badge is off, so no watch history is queried.
    private var watchedBadgeVideoCode: String? {
        style.showsPlayedIndicator && showPlayedIndicator ? videoCode : nil
    }

    private static func metadataItems(for info: VideoItem) -> [VideoMetadataItem] {
        var items: [VideoMetadataItem] = []
        if let duration = info.duration {
            items.append(VideoMetadataItem(duration, systemImage: "clock"))
        }
        if let views = info.views {
            items.append(VideoMetadataItem(views, systemImage: "eye"))
        }
        return items
    }

    private static func style(for info: VideoItem) -> VideoGridCardStyle {
        switch info.style {
        case .normal:
            VideoGridCardStyle()
        case .compact:
            .portrait
        }
    }
}

struct VideoGridLinks: View {
    let videos: [VideoItem]
    var normalMinimumWidth: CGFloat = Self.normalMinimumWidth
    var portraitMinimumWidth: CGFloat = Self.portraitMinimumWidth
    var onVideoAppear: (VideoItem) -> Void = { _ in }

    static let columnSpacing: CGFloat = 12
    static let normalMinimumWidth: CGFloat = 150
    static let portraitMinimumWidth: CGFloat = 108

    static func minimumCardWidth(
        for videos: [VideoItem],
        normal: CGFloat = normalMinimumWidth,
        portrait: CGFloat = portraitMinimumWidth
    ) -> CGFloat {
        videos.first?.style == .compact ? portrait : normal
    }

    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: Self.minimumCardWidth(for: videos, normal: normalMinimumWidth, portrait: portraitMinimumWidth)),
                spacing: Self.columnSpacing,
                alignment: .top
            )
        ]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(videos) { video in
                NavigationLink(value: Route.video(video.videoCode)) {
                    VideoGridCard(info: video)
                }
                .buttonStyle(.plain)
                // Inside a List every link gets its own chevron otherwise.
                .navigationLinkIndicatorVisibility(.hidden)
                .onAppear {
                    onVideoAppear(video)
                }
            }
        }
    }
}

/// How many items of an adaptive grid to show so that no row is left half empty.
/// Matches `GridItem(.adaptive(minimum:))` column counting. A single incomplete
/// first row stays visible; later incomplete rows are dropped.
struct CompleteGridRows {
    static func columnCount(availableWidth: CGFloat, minimumItemWidth: CGFloat, spacing: CGFloat) -> Int {
        let minimumItemWidth = max(minimumItemWidth, 1)
        let spacing = max(spacing, 0)
        return max(Int((max(availableWidth, 0) + spacing) / (minimumItemWidth + spacing)), 1)
    }

    static func visibleItemCount(
        totalCount: Int,
        availableWidth: CGFloat,
        minimumItemWidth: CGFloat,
        spacing: CGFloat,
        maximumRows: Int? = nil
    ) -> Int {
        guard totalCount > 0 else { return 0 }

        let columnCount = columnCount(
            availableWidth: availableWidth,
            minimumItemWidth: minimumItemWidth,
            spacing: spacing
        )
        var count = totalCount
        if let maximumRows {
            count = min(count, columnCount * max(maximumRows, 1))
        }
        guard count > columnCount else { return count }

        return count - count % columnCount
    }
}

struct VideoListRow: View {
    @AppStorage(SettingsKey.showPlayedIndicator) private var showPlayedIndicator = false

    let title: String
    let videoCode: String
    let coverURL: URL?
    let metadataItems: [VideoMetadataItem]
    let style: VideoListRowStyle

    init(info: VideoItem, style: VideoListRowStyle = VideoListRowStyle()) {
        self.init(
            title: info.title,
            videoCode: info.videoCode,
            coverURL: info.coverURL,
            metadataItems: Self.metadataItems(for: info),
            style: style
        )
    }

    init(
        title: String,
        videoCode: String,
        coverURL: URL?,
        metadataItems: [VideoMetadataItem] = [],
        style: VideoListRowStyle = VideoListRowStyle()
    ) {
        self.title = title
        self.videoCode = videoCode
        self.coverURL = coverURL
        self.metadataItems = metadataItems
        self.style = style
    }

    var body: some View {
        HStack(spacing: style.spacing) {
            VideoCoverWithStatus(
                url: coverURL,
                watchedBadgeVideoCode: watchedBadgeVideoCode,
                cornerRadius: style.coverCornerRadius
            )
            .frame(width: style.coverSize.width, height: style.coverSize.height)

            VStack(alignment: .leading, spacing: style.textSpacing) {
                Text(title)
                    .font(style.titleFont)
                    .lineLimit(style.titleLineLimit)

                VideoMetadata(items: metadataItems, spacing: style.metadataSpacing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, style.verticalPadding)
    }

    /// Nil when the badge is off, so no watch history is queried.
    private var watchedBadgeVideoCode: String? {
        style.showsPlayedIndicator && showPlayedIndicator ? videoCode : nil
    }

    private static func metadataItems(for info: VideoItem) -> [VideoMetadataItem] {
        var items: [VideoMetadataItem] = []
        if let duration = info.duration {
            items.append(VideoMetadataItem(duration, systemImage: "clock"))
        }
        if let views = info.views {
            items.append(VideoMetadataItem(views, systemImage: "eye"))
        }
        return items
    }
}

struct CoverView: View {
    @Environment(AppServices.self) private var services
    @AppStorage(SettingsKey.demoModeEnabled) private var demoModeEnabled = false
    let url: URL?
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center
    var fallbackSystemImage = "play.rectangle"
    var placeholderCornerRadius: CGFloat = 8
    var blurInDemoMode = true

    var body: some View {
        LazyImage(request: imageRequest) { state in
            ZStack {
                RoundedRectangle(cornerRadius: placeholderCornerRadius)
                    .fill(.secondary.opacity(0.16))

                if let image = state.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                        .blur(radius: imageBlurRadius, opaque: true)
                } else if url == nil || state.error != nil {
                    Image(systemName: fallbackSystemImage)
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .pipeline(services.imagePipeline)
        .clipped()
    }

    private var imageBlurRadius: CGFloat {
        demoModeEnabled && blurInDemoMode ? 16 : 0
    }

    private var imageRequest: Nuke.ImageRequest? {
        guard let url else { return nil }
        let urlRequest = services.httpClient.imageURLRequest(
            for: url,
            cachePolicy: .returnCacheDataElseLoad,
            timeoutInterval: 12
        )
        return Nuke.ImageRequest(urlRequest: urlRequest)
    }
}

private struct VideoCoverWithStatus: View {
    let url: URL?
    let watchedBadgeVideoCode: String?
    let cornerRadius: CGFloat

    var body: some View {
        CoverView(url: url)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if let watchedBadgeVideoCode {
                    WatchedBadge(videoCode: watchedBadgeVideoCode)
                }
            }
    }
}

/// A check on covers of videos watched to the end (`WatchHistoryRecord.isWatched`).
/// Owns its query so covers without the badge don't fetch anything.
private struct WatchedBadge: View {
    @Query private var records: [WatchHistoryRecord]

    init(videoCode: String) {
        var descriptor = FetchDescriptor<WatchHistoryRecord>(
            predicate: #Predicate { record in
                record.videoCode == videoCode
            }
        )
        descriptor.fetchLimit = 1
        _records = Query(descriptor)
    }

    var body: some View {
        if records.first?.isWatched == true {
            Image(systemName: "checkmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.black.opacity(0.6), in: Circle())
                .padding(6)
                .accessibilityLabel("已看")
        }
    }
}

private struct VideoCoverBox: View {
    let url: URL?
    let watchedBadgeVideoCode: String?
    let cornerRadius: CGFloat
    let aspectRatio: CGFloat
    var marksCurrentVideo = false

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.16)
            VideoCoverWithStatus(
                url: url,
                watchedBadgeVideoCode: watchedBadgeVideoCode,
                cornerRadius: cornerRadius
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspectRatio, contentMode: .fit)
        // The height always follows the width. A lazy horizontal stack fixes
        // its height from the first cards it builds and then proposes less to
        // cards with longer titles, which squeezed their covers.
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            if marksCurrentVideo {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            if marksCurrentVideo {
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.accentColor, in: Circle())
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct VideoMetadata: View {
    let items: [VideoMetadataItem]
    let spacing: CGFloat

    var body: some View {
        if !items.isEmpty {
            HStack(spacing: spacing) {
                ForEach(items, id: \.self) { item in
                    if let systemImage = item.systemImage {
                        Label(item.text, systemImage: systemImage)
                            .labelStyle(CompactMetadataLabelStyle(spacing: 3))
                    } else {
                        Text(item.text)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

private struct VideoCardBackgroundModifier: ViewModifier {
    let background: VideoGridCardStyle.Background
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        switch background {
        case .none:
            content
        case .thinMaterial:
            content.background(.thinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .secondaryFill:
            content.background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

private struct CompactMetadataLabelStyle: LabelStyle {
    let spacing: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
                .imageScale(.small)
            configuration.title
        }
    }
}

extension Date {
    var hanaChineseDateText: String {
        formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day())
    }

    var hanaChineseDateTimeText: String {
        formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day().hour().minute())
    }
}
