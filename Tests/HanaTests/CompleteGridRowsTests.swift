import CoreGraphics
import Testing
@testable import Hana

@Suite("Complete grid rows")
struct HanaCompleteGridRowsTests {
    @Test("an incomplete first row remains visible")
    func incompleteFirstRow() {
        #expect(visibleCount(total: 1, width: 312) == 1)
        #expect(visibleCount(total: 2, width: 474) == 2)
    }

    @Test("an incomplete final row is hidden after the first row")
    func incompleteFinalRow() {
        #expect(visibleCount(total: 3, width: 312) == 2)
        #expect(visibleCount(total: 5, width: 312) == 4)
        #expect(visibleCount(total: 4, width: 474) == 3)
        #expect(visibleCount(total: 7, width: 474) == 6)
    }

    @Test("complete rows keep every video")
    func completeRows() {
        #expect(visibleCount(total: 4, width: 312) == 4)
        #expect(visibleCount(total: 6, width: 474) == 6)
    }

    @Test("a row limit keeps whole rows only")
    func rowLimit() {
        // 474pt fits three 150pt columns.
        #expect(visibleCount(total: 12, width: 474, maximumRows: 2) == 6)
        #expect(visibleCount(total: 5, width: 474, maximumRows: 2) == 3)
        #expect(visibleCount(total: 2, width: 474, maximumRows: 2) == 2)
        #expect(visibleCount(total: 12, width: 474, maximumRows: 1) == 3)
    }

    @Test("the row count follows the width")
    func widthChangesColumns() {
        #expect(visibleCount(total: 24, width: 312, maximumRows: 2) == 4)
        #expect(visibleCount(total: 24, width: 1_000, maximumRows: 2) == 12)
    }

    private func visibleCount(total: Int, width: CGFloat, maximumRows: Int? = nil) -> Int {
        HanaCompleteGridRows.visibleItemCount(
            totalCount: total,
            availableWidth: width,
            minimumItemWidth: 150,
            spacing: 12,
            maximumRows: maximumRows
        )
    }
}
