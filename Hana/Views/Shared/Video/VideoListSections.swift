import SwiftUI

/// How a remote video list lays itself out, decided from the list's own width.
struct VideoListLayout: Equatable {
    var width: CGFloat = 0

    /// Below this width landscape videos stay as list rows (slab iPhone, Duo outer
    /// display, narrow Mac windows); at or above it every video becomes a card.
    static let gridMinimumWidth: CGFloat = 600
    /// Inset-grouped section margins on both sides, which the card rows don't use.
    private static let sectionMargins: CGFloat = 40

    var showsLandscapeVideosAsGrid: Bool {
        width >= Self.gridMinimumWidth
    }

    func columnCount(for style: VideoItem.Style) -> Int {
        CompleteGridRows.columnCount(
            availableWidth: width - Self.sectionMargins,
            minimumItemWidth: style == .compact
                ? VideoGridLinks.portraitMinimumWidth
                : VideoGridLinks.normalMinimumWidth,
            spacing: VideoGridLinks.columnSpacing
        )
    }
}

/// A `List` that tells its content how wide it is, so `VideoSections` can pick
/// rows or cards.
struct VideoList<Content: View>: View {
    @State private var layout = VideoListLayout()
    @ViewBuilder let content: (VideoListLayout) -> Content

    var body: some View {
        List {
            content(layout)
        }
        // Lets the zero-height rows around card grids collapse.
        .environment(\.defaultMinListRowHeight, 0)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            layout.width = width
        }
    }
}

/// The video part of a remote video list: portrait posters as a card grid, then
/// landscape videos as rows (narrow) or as cards (wide). Card rows sit straight on
/// the list background; only list rows get the grouped background.
struct VideoSections<Header: View>: View {
    let videos: [VideoItem]
    let layout: VideoListLayout
    /// False when the header has nothing to show this time, so no blank header
    /// row is made (macOS pins it at the top of the list as an empty band).
    var showsHeader = true
    /// Set while the list is picking videos: the same rows and cards stay in
    /// place (so the scroll position holds) and a tap toggles instead of opening.
    var selection: VideoSelection? = nil
    var onVideoAppear: (VideoItem) -> Void = { _ in }
    /// Swipe to delete on landscape list rows. Cards have no swipe; lists that
    /// can delete also offer it through their selection mode.
    var onDelete: (([VideoItem]) -> Void)? = nil
    @ViewBuilder var header: () -> Header

    var body: some View {
        let portraitVideos = videos.filter { $0.style == .compact }
        let landscapeVideos = videos.filter { $0.style == .normal }

        if !portraitVideos.isEmpty {
            section(showsHeader: true) {
                cardRows(portraitVideos, columns: layout.columnCount(for: .compact))
            }
        }

        if !landscapeVideos.isEmpty {
            section(showsHeader: portraitVideos.isEmpty) {
                if layout.showsLandscapeVideosAsGrid {
                    cardRows(landscapeVideos, columns: layout.columnCount(for: .normal))
                } else {
                    ForEach(landscapeVideos) { video in
                        videoButton(video, isCard: false) { isSelected in
                            HStack(spacing: 12) {
                                if let isSelected {
                                    SelectionMark(isSelected: isSelected)
                                }
                                VideoListRow(info: video)
                            }
                        }
                        .onAppear {
                            onVideoAppear(video)
                        }
                    }
                    .onDelete(perform: selection != nil ? nil : onDelete.map { delete in
                        { offsets in
                            delete(offsets.compactMap { landscapeVideos.indices.contains($0) ? landscapeVideos[$0] : nil })
                        }
                    })
                }
            }
        }
    }

    /// A section that only gets a header when there is one to show. An empty or
    /// conditional header still makes a header, which macOS pinned at the top of
    /// the list as a blank blurred band.
    @ViewBuilder
    private func section<Rows: View>(showsHeader: Bool, @ViewBuilder rows: () -> Rows) -> some View {
        if showsHeader, self.showsHeader, Header.self != EmptyView.self {
            ListSection {
                rows()
            } header: {
                header()
            }
        } else {
            Section {
                rows()
            }
        }
    }

    /// One list row per grid row, so the list stays lazy and `onVideoAppear`
    /// fires as rows scroll in rather than for the whole grid at once.
    @ViewBuilder
    private func cardRows(_ videos: [VideoItem], columns: Int) -> some View {
        let columns = max(columns, 1)
        let rows = stride(from: 0, to: videos.count, by: columns).map { start in
            Array(videos[start..<min(start + columns, videos.count)])
        }

        // An inset-grouped list rounds the outer corners of a section's first and
        // last cells even with a clear background, which clips the corner cards.
        // Empty first and last rows take those corners instead.
        sectionCornerSpacer

        ForEach(Array(rows.enumerated()), id: \.element.first?.videoCode) { index, row in
            HStack(alignment: .top, spacing: VideoGridLinks.columnSpacing) {
                ForEach(row) { video in
                    videoButton(video, isCard: true) { isSelected in
                        VideoGridCard(info: video)
                            .overlay(alignment: .topLeading) {
                                if let isSelected {
                                    SelectionMark(isSelected: isSelected, isOverImage: true)
                                        .padding(8)
                                }
                            }
                    }
                }

                // Keep a short last row's cards the same width as the rows above.
                ForEach(row.count..<columns, id: \.self) { _ in
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .onAppear {
                // A grid row holds several videos, so look a few rows ahead to
                // ask for the next page about as early as list rows do.
                let ahead = rows[min(index + prefetchRowsAhead, rows.count - 1)]
                if let video = ahead.last {
                    onVideoAppear(video)
                }
            }
        }

        sectionCornerSpacer
    }

    private var prefetchRowsAhead: Int { 3 }

    /// Opens the video, or toggles it while selecting. `label` gets nil when not
    /// selecting, otherwise whether the video is selected.
    @ViewBuilder
    private func videoButton<Label: View>(
        _ video: VideoItem,
        isCard: Bool,
        @ViewBuilder label: (Bool?) -> Label
    ) -> some View {
        if let selection {
            let isSelected = selection.selectedCodes.contains(video.videoCode)
            Button {
                selection.toggle(video)
            } label: {
                label(isSelected)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(video.title)
            .accessibilityValue(isSelected ? "已选择" : "未选择")
        } else if isCard {
            NavigationLink(value: Route.video(video.videoCode)) {
                label(nil)
            }
            .buttonStyle(.plain)
            // Inside a List every link gets its own chevron otherwise.
            .navigationLinkIndicatorVisibility(.hidden)
        } else {
            NavigationLink(value: Route.video(video.videoCode)) {
                label(nil)
            }
        }
    }

    private var sectionCornerSpacer: some View {
        Color.clear
            .frame(height: 0)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityHidden(true)
    }
}

extension VideoSections where Header == EmptyView {
    init(
        videos: [VideoItem],
        layout: VideoListLayout,
        selection: VideoSelection? = nil,
        onVideoAppear: @escaping (VideoItem) -> Void = { _ in },
        onDelete: (([VideoItem]) -> Void)? = nil
    ) {
        self.init(videos: videos, layout: layout, selection: selection, onVideoAppear: onVideoAppear, onDelete: onDelete) {
            EmptyView()
        }
    }
}

struct VideoSelection {
    let selectedCodes: Set<String>
    let toggle: (VideoItem) -> Void
}

/// A list section whose title scrolls with its rows. macOS pins section headers
/// under the toolbar with a blurred fill and a full-width divider, which read as a
/// second toolbar band (and as a stray line under the first title); there the title
/// is the section's first row instead. iOS keeps the system header.
struct ListSection<Content: View, Header: View>: View {
    private let content: Content
    private let header: Header

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.content = content()
        self.header = header()
    }

    var body: some View {
#if os(macOS)
        Section {
            header
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 2, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .accessibilityAddTraits(.isHeader)
            content
        }
#else
        Section {
            content
        } header: {
            header
        }
#endif
    }
}
