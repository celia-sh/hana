import Foundation

struct SearchOptionSection: Identifiable, Hashable, Sendable {
    var id: String { title }

    let title: String
    let options: [SearchOption]
}

enum SearchOptionCatalog {
    static let genres: [SearchOption] = nonEmpty(loadOptions(named: "genre"), fallback: fallbackGenres)
    static let sortOptions: [SearchOption] = nonEmpty(loadOptions(named: "sort_option"), fallback: fallbackSortOptions)
    static let dateOptions: [SearchOption] = nonEmpty(loadOptions(named: "release_date"), fallback: fallbackDateOptions)
    static let durationOptions: [SearchOption] = nonEmpty(loadOptions(named: "duration"), fallback: fallbackDurationOptions)
    static let tagSections: [SearchOptionSection] = loadTagSections()
    static let brandSections: [SearchOptionSection] = [
        SearchOptionSection(title: String(localized: "厂商"), options: loadOptions(named: "brands"))
    ]

    /// The option's title in the UI language for a site value, or the value itself.
    static func title(for value: String, in options: [SearchOption]) -> String {
        options.first { $0.value == value }?.title ?? value
    }

    static func title(for value: String, in sections: [SearchOptionSection]) -> String {
        title(for: value, in: sections.flatMap(\.options))
    }

    /// A tag or genre as the site shows it on a video (in either Chinese), in the UI
    /// language. Labels the bundled lists don't know stay as they are.
    static func displayLabel(forSiteLabel label: String) -> String {
        siteLabelTitles[normalizedLookupText(label)] ?? label
    }

    private static let siteLabelTitles: [String: String] = {
        var titles: [String: String] = [:]
        let resources = loadTagResources() + loadResources(named: "genre") + loadResources(named: "genre_av")
        for resource in resources {
            guard let title = resource.option?.title else { continue }
            for name in resource.lookupNames {
                let key = normalizedLookupText(name)
                if titles[key] == nil {
                    titles[key] = title
                }
            }
        }
        return titles
    }()

    static func searchCriteria(forDetailTag label: String) -> SearchCriteria {
        let tag = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return .empty }

        if let searchKey = tagSearchKey(matching: tag) {
            return SearchCriteria(query: tag, tags: [searchKey])
        }
        return SearchCriteria(query: tag)
    }

    static func tagSearchKey(matching label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty,
              label != "全部" else {
            return nil
        }

        return loadTagResources().first { resource in
            resource.matches(label)
        }?.searchKey
    }

    static func tagSearchKey(_ searchKey: String, matches label: String) -> Bool {
        let normalizedSearchKey = normalizedLookupText(searchKey)
        let normalizedLabel = normalizedLookupText(label)
        guard !normalizedSearchKey.isEmpty, !normalizedLabel.isEmpty else { return false }
        if normalizedSearchKey == normalizedLabel {
            return true
        }
        if let matchedSearchKey = tagSearchKey(matching: label) {
            return normalizedLookupText(matchedSearchKey) == normalizedSearchKey
        }
        return false
    }

    private static func nonEmpty(_ options: [SearchOption], fallback: [SearchOption]) -> [SearchOption] {
        options.isEmpty ? fallback : options
    }

    private static func loadTagSections() -> [SearchOptionSection] {
        guard let data = data(named: "tags") else { return [] }
        do {
            let resource = try JSONDecoder().decode([String: [SearchOptionResource]].self, from: data)
            return tagSectionOrder.compactMap { key, title in
                guard let options = resource[key] else { return nil }
                return SearchOptionSection(title: title, options: options.compactMap(\.option))
            }
        } catch {
            return []
        }
    }

    private static func loadTagResources() -> [SearchOptionResource] {
        guard let data = data(named: "tags") else { return [] }
        do {
            let resource = try JSONDecoder().decode([String: [SearchOptionResource]].self, from: data)
            return resource.values.flatMap { $0 }
        } catch {
            return []
        }
    }

    private static func loadOptions(named name: String) -> [SearchOption] {
        loadResources(named: name).compactMap(\.option)
    }

    static func genreSearchKey(matching label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty,
              label != "全部" else {
            return nil
        }

        let resources = loadResources(named: "genre") + loadResources(named: "genre_av")
        if let match = resources.first(where: { $0.matches(label) }) {
            return match.searchKey ?? match.name
        }

        return (fallbackGenres + avFallbackGenres).first { option in
            option.title == label || option.value == label
        }?.value
    }

    private static func data(named name: String) -> Data? {
        let candidates = [
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Resources/SearchOptions"),
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "SearchOptions"),
            Bundle.main.url(forResource: name, withExtension: "json")
        ]
        guard let url = candidates.compactMap({ $0 }).first else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func loadResources(named name: String) -> [SearchOptionResource] {
        guard let data = data(named: name) else { return [] }
        do {
            return try JSONDecoder().decode([SearchOptionResource].self, from: data)
        } catch {
            return []
        }
    }

    private static let tagSectionOrder: [(key: String, title: String)] = [
        ("video_attributes", String(localized: "视频属性")),
        ("character_relationships", String(localized: "角色关系")),
        ("characteristics", String(localized: "角色特征")),
        ("appearance_and_figure", String(localized: "外观身形")),
        ("story_plot", String(localized: "故事剧情")),
        ("story_location", String(localized: "故事场景")),
        ("sex_positions", String(localized: "姿势"))
    ]

    // The fallbacks below stand in only when the bundled JSON is missing, and also
    // match site labels, so their titles stay in Chinese.

    private static let fallbackGenres: [SearchOption] = [
        SearchOption(title: "里番", value: "裏番"),
        SearchOption(title: "泡面番", value: "泡麵番"),
        SearchOption(title: "Motion Anime", value: "Motion Anime"),
        SearchOption(title: "3D 动画", value: "3DCG"),
        SearchOption(title: "2.5D", value: "2.5D"),
        SearchOption(title: "2D 动画", value: "2D動畫"),
        SearchOption(title: "AI 生成", value: "AI生成"),
        SearchOption(title: "MMD", value: "MMD"),
        SearchOption(title: "Cosplay", value: "Cosplay")
    ]

    private static let avFallbackGenres: [SearchOption] = [
        SearchOption(title: "日本AV", value: "日本AV"),
        SearchOption(title: "素人业余", value: "素人業餘"),
        SearchOption(title: "高清无码", value: "高清無碼"),
        SearchOption(title: "AI解码", value: "AI解碼"),
        SearchOption(title: "国产AV", value: "國產AV"),
        SearchOption(title: "国产素人", value: "國產素人")
    ]

    private static let fallbackSortOptions: [SearchOption] = [
        SearchOption(title: "最新上市", value: "最新上市"),
        SearchOption(title: "最新上传", value: "最新上傳"),
        SearchOption(title: "本日排行", value: "本日排行"),
        SearchOption(title: "本周排行", value: "本週排行"),
        SearchOption(title: "本月排行", value: "本月排行"),
        SearchOption(title: "观看次数", value: "觀看次數"),
        SearchOption(title: "点赞比例", value: "讚好比例"),
        SearchOption(title: "他们在看", value: "他們在看"),
        SearchOption(title: "时长最长", value: "時長最長")
    ]

    private static let fallbackDateOptions: [SearchOption] = [
        SearchOption(title: "过去 24 小时", value: "過去 24 小時"),
        SearchOption(title: "过去 2 天", value: "過去 2 天"),
        SearchOption(title: "过去 1 周", value: "過去 1 週"),
        SearchOption(title: "过去 1 个月", value: "過去 1 個月"),
        SearchOption(title: "过去 3 个月", value: "過去 3 個月"),
        SearchOption(title: "过去 1 年", value: "過去 1 年")
    ]

    private static let fallbackDurationOptions: [SearchOption] = [
        SearchOption(title: "1 分钟以上", value: "1 分鐘 +"),
        SearchOption(title: "5 分钟以上", value: "5 分鐘 +"),
        SearchOption(title: "10 分钟以上", value: "10 分鐘 +"),
        SearchOption(title: "20 分钟以上", value: "20 分鐘 +"),
        SearchOption(title: "30 分钟以上", value: "30 分鐘 +"),
        SearchOption(title: "60 分钟以上", value: "60 分鐘 +"),
        SearchOption(title: "0 到 10 分钟", value: "0 - 10 分鐘"),
        SearchOption(title: "0 到 20 分钟", value: "0 - 20 分鐘")
    ]

    fileprivate static func normalizedLookupText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

private struct SearchOptionResource: Decodable {
    let lang: Language?
    let name: String?
    let searchKey: String?

    enum CodingKeys: String, CodingKey {
        case lang
        case name
        case searchKey = "search_key"
    }

    /// Nil for a list's own "All" entry (no site value, or the value 全部): the filter
    /// UI shows its own "All", and falling back to the title would send a translated
    /// "All" to the site.
    var option: SearchOption? {
        guard let value = (searchKey ?? name)?.nilIfEmpty, value != "全部" else { return nil }
        let title = lang?.title(for: .current) ?? value
        return SearchOption(title: title, value: value)
    }

    /// Every name the site or the lists use for this option.
    var lookupNames: [String] {
        [lang?.simplifiedChinese, lang?.traditionalChinese, lang?.english, name, searchKey].compactMap { $0 }
    }

    func matches(_ value: String) -> Bool {
        let normalizedValue = SearchOptionCatalog.normalizedLookupText(value)
        return lookupNames.contains { candidate in
            SearchOptionCatalog.normalizedLookupText(candidate) == normalizedValue
        }
    }

    struct Language: Decodable {
        let simplifiedChinese: String?
        let traditionalChinese: String?
        let english: String?

        enum CodingKeys: String, CodingKey {
            case simplifiedChinese = "zh-rCN"
            case traditionalChinese = "zh-rTW"
            case english = "en"
        }

        func title(for language: InterfaceLanguage) -> String? {
            let ordered = switch language {
            case .simplifiedChinese: [simplifiedChinese, traditionalChinese, english]
            case .traditionalChinese: [traditionalChinese, simplifiedChinese, english]
            case .english: [english, simplifiedChinese, traditionalChinese]
            }
            return ordered.compactMap { $0?.nilIfEmpty }.first
        }
    }
}
