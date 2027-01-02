import SwiftUI

/// A horizontal row whose ends fade only where it cuts content off. At rest the
/// leading fade waits just outside the edge, so the first item is never dimmed
/// in place; it slides in as the row scrolls, following the scroll distance
/// rather than a timed animation, and the trailing one slides out the same way
/// over the last stretch. The row is cut at the safe area (the iPhone Duo's status column and
/// vertical bar) rather than running under it.
struct EdgeFadingScrollView<Content: View>: View {
    /// Space between the cut edge and the first and last item at rest.
    let margin: CGFloat
    var fadeWidth: CGFloat = 20
    @ViewBuilder let content: Content

    @State private var edges = ScrollEdges()

    var body: some View {
        ScrollView(.horizontal) {
            content
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .onScrollGeometryChange(for: ScrollEdges.self) { geometry in
            ScrollEdges(geometry, margin: margin, fadeWidth: fadeWidth)
        } action: { _, edges in
            self.edges = edges
        }
        .mask {
            EdgeFadeMask(edges: edges, fadeWidth: fadeWidth)
        }
    }
}

private struct ScrollEdges: Equatable {
    /// The safe area the scroll view reaches into on each side.
    var leadingCut: CGFloat = 0
    var trailingCut: CGFloat = 0
    /// How far each fade has slid in, up to the fade width.
    var leadingFade: CGFloat = 0
    var trailingFade: CGFloat = 0

    init() {}

    init(_ geometry: ScrollGeometry, margin: CGFloat, fadeWidth: CGFloat) {
        // The content insets are the safe area plus the content margin.
        let insets = geometry.contentInsets
        leadingCut = max(insets.leading - margin, 0)
        trailingCut = max(insets.trailing - margin, 0)
        let scrolled = geometry.contentOffset.x + insets.leading
        let remaining = geometry.contentSize.width + insets.trailing
            - geometry.containerSize.width - geometry.contentOffset.x
        leadingFade = min(max(scrolled, 0), fadeWidth)
        trailingFade = min(max(remaining, 0), fadeWidth)
    }
}

private struct EdgeFadeMask: View {
    let edges: ScrollEdges
    let fadeWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: edges.leadingCut)
            ramp(slidIn: edges.leadingFade, from: .leading, to: .trailing)
            Color.black
            ramp(slidIn: edges.trailingFade, from: .trailing, to: .leading)
            Color.clear.frame(width: edges.trailingCut)
        }
        .ignoresSafeArea()
    }

    /// The part of a fade-wide ramp, clear to opaque, that has slid in past the edge.
    private func ramp(slidIn width: CGFloat, from start: UnitPoint, to end: UnitPoint) -> some View {
        LinearGradient(
            colors: [.black.opacity(1 - width / fadeWidth), .black],
            startPoint: start,
            endPoint: end
        )
        .frame(width: width)
    }
}
