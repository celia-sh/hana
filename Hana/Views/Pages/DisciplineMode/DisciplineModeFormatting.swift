import Foundation

/// Day numbers here run 1 (Monday) through 7 (Sunday).
enum DisciplineModeFormatting {
    /// "2027年1月2日 14:30" in Chinese, "Jan 2, 2027 at 2:30 PM" in English.
    nonisolated static func dateTimeText(for date: Date) -> String {
        date.formatted(.dateTime.year().month().day().hour().minute())
    }

    /// One character per day for the day grid: "一", "M".
    nonisolated static func weekdayShortText(for weekdayNumber: Int) -> String {
        symbol(for: weekdayNumber, in: \.veryShortStandaloneWeekdaySymbols)
    }

    /// "周一", "Mon".
    nonisolated static func weekdayText(for weekdayNumber: Int) -> String {
        symbol(for: weekdayNumber, in: \.shortStandaloneWeekdaySymbols)
    }

    /// "星期一", "Monday".
    nonisolated static func weekdayFullText(for weekdayNumber: Int) -> String {
        symbol(for: weekdayNumber, in: \.standaloneWeekdaySymbols)
    }

    nonisolated static func weekdayListText(for weekdayNumbers: Set<Int>) -> String {
        weekdayNumbers.sorted().map(weekdayText).joined(separator: listSeparator)
    }

    nonisolated static var listSeparator: String {
        String(localized: "、", comment: "Separator between list items")
    }

    private nonisolated static func symbol(
        for weekdayNumber: Int,
        in symbols: KeyPath<Calendar, [String]>
    ) -> String {
        guard (1...7).contains(weekdayNumber) else { return "\(weekdayNumber)" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        // Calendar symbols start on Sunday.
        return calendar[keyPath: symbols][weekdayNumber % 7]
    }
}
