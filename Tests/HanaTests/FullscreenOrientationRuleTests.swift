import CoreGraphics
import Testing
@testable import Hana

struct FullscreenOrientationRuleTests {
    @Test(arguments: [
        (CGSize.zero, true), // not loaded yet
        (CGSize(width: 1920, height: 1080), true),
        (CGSize(width: 1080, height: 1920), false),
        (CGSize(width: 1100, height: 1000), false), // near square
    ])
    func turnsToLandscape(size: CGSize, expected: Bool) {
        #expect(FullscreenOrientationRule.turnsToLandscape(videoSize: size) == expected)
    }
}
