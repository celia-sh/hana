import Testing
@testable import Hana

@Suite("Horizontal fade metrics")
struct HorizontalFadeMetricsTests {
    @Test("compact viewports use a shorter and lighter fade")
    func compactViewport() {
        let compact = HorizontalFadeMetrics.resolve(viewportWidth: 375)
        let regular = HorizontalFadeMetrics.resolve(viewportWidth: 720)

        #expect(compact.width < regular.width)
        #expect(compact.strength < regular.strength)
    }

    @Test("fade dimensions stop changing outside their responsive bounds")
    func responsiveBounds() {
        let tiny = HorizontalFadeMetrics.resolve(viewportWidth: 60)
        let narrow = HorizontalFadeMetrics.resolve(viewportWidth: 120)
        let wide = HorizontalFadeMetrics.resolve(viewportWidth: 1_200)
        let huge = HorizontalFadeMetrics.resolve(viewportWidth: 4_000)

        #expect(tiny.width == narrow.width)
        #expect(wide.width == huge.width)
        #expect(wide.width <= 72)
        #expect(narrow.strength > 0)
        #expect(wide.strength == 1)
    }
}
