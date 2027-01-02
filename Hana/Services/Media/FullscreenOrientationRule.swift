import CoreGraphics

/// Which videos turn the interface to landscape in full screen.
nonisolated enum FullscreenOrientationRule {
    /// Width over height at or above which a video is shown in landscape.
    /// Square and near-square videos stay portrait: turning would only make
    /// them a little larger (the area grows with the square of the ratio).
    static let landscapeAspectRatio: CGFloat = 1.2

    /// A zero size means the video hasn't loaded, and the page doesn't say which
    /// way it is. That counts as landscape; a portrait video turns back once its
    /// size is known.
    static func turnsToLandscape(videoSize: CGSize) -> Bool {
        let width = abs(videoSize.width)
        let height = abs(videoSize.height)
        guard width > 0, height > 0 else { return true }
        return width / height >= landscapeAspectRatio
    }
}
