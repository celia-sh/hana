import Foundation

/// The bundled localization the app's UI came up in. Other system languages get English.
nonisolated enum InterfaceLanguage: Sendable {
    case simplifiedChinese
    case traditionalChinese
    case english

    static let current = InterfaceLanguage(localization: Bundle.main.preferredLocalizations.first ?? "en")

    init(localization: String) {
        if localization.hasPrefix("zh-Hant") {
            self = .traditionalChinese
        } else if localization.hasPrefix("zh") {
            self = .simplifiedChinese
        } else {
            self = .english
        }
    }
}

/// Site text with a fixed shape (view counts, "2個月前"), rewritten for the UI language.
/// Text that doesn't match stays exactly as the site wrote it, so a site wording change
/// shows the original text rather than breaking.
nonisolated enum SiteDisplayText {
    /// "22.7万次" / "5501次" / "24.1萬次觀看".
    static func views(_ text: String, in language: InterfaceLanguage = .current) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.wholeMatch(of: viewsPattern) else { return text }
        switch language {
        case .simplifiedChinese:
            return trimmed.replacingOccurrences(of: "萬", with: "万").replacingOccurrences(of: "觀看", with: "观看")
        case .traditionalChinese:
            return trimmed.replacingOccurrences(of: "万", with: "萬").replacingOccurrences(of: "观看", with: "觀看")
        case .english:
            guard let number = Double(match.output.1.replacingOccurrences(of: ",", with: "")) else { return text }
            let count = Int((number * (match.output.2 == nil ? 1 : 10_000)).rounded())
            let compact = count.formatted(.number.notation(.compactName).locale(Locale(identifier: "en")))
            return count == 1 ? "1 view" : "\(compact) views"
        }
    }

    /// "2個月前" / "3 天前".
    static func relativeTime(_ text: String, in language: InterfaceLanguage = .current) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.wholeMatch(of: relativeTimePattern),
              let amount = Int(match.output.1),
              let unit = RelativeUnit(siteText: String(match.output.2)) else {
            return text
        }
        switch language {
        case .simplifiedChinese:
            return "\(amount)\(unit.simplifiedChinese)前"
        case .traditionalChinese:
            return "\(amount)\(unit.traditionalChinese)前"
        case .english:
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "en")
            formatter.unitsStyle = .full
            return formatter.localizedString(from: unit.components(-amount))
        }
    }

    /// A line of site metadata joined with "•", such as the home banner's
    /// "作者 • 24.1万次觀看 • 1個月前". Each part is rewritten on its own.
    static func metadataLine(_ text: String, in language: InterfaceLanguage = .current) -> String {
        let parts = text.components(separatedBy: "•")
        guard parts.count > 1 else { return relativeTime(views(text, in: language), in: language) }
        return parts.map { part in
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            let rewritten = relativeTime(views(trimmed, in: language), in: language)
            return part.replacingOccurrences(of: trimmed, with: rewritten)
        }
        .joined(separator: "•")
    }

    private nonisolated(unsafe) static let viewsPattern = /([0-9][0-9.,]*)\s*([万萬])?\s*次\s*(?:观看|觀看)?/
    private nonisolated(unsafe) static let relativeTimePattern = /([0-9]+)\s*(分钟|分鐘|小时|小時|天|周|週|个月|個月|年)\s*前/

    private enum RelativeUnit {
        case minute, hour, day, week, month, year

        init?(siteText: String) {
            switch siteText {
            case "分钟", "分鐘": self = .minute
            case "小时", "小時": self = .hour
            case "天": self = .day
            case "周", "週": self = .week
            case "个月", "個月": self = .month
            case "年": self = .year
            default: return nil
            }
        }

        var simplifiedChinese: String {
            switch self {
            case .minute: "分钟"
            case .hour: "小时"
            case .day: "天"
            case .week: "周"
            case .month: "个月"
            case .year: "年"
            }
        }

        var traditionalChinese: String {
            switch self {
            case .minute: "分鐘"
            case .hour: "小時"
            case .day: "天"
            case .week: "週"
            case .month: "個月"
            case .year: "年"
            }
        }

        func components(_ value: Int) -> DateComponents {
            switch self {
            case .minute: DateComponents(minute: value)
            case .hour: DateComponents(hour: value)
            case .day: DateComponents(day: value)
            case .week: DateComponents(weekOfMonth: value)
            case .month: DateComponents(month: value)
            case .year: DateComponents(year: value)
            }
        }
    }
}
