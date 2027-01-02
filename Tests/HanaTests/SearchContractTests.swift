import Testing

@testable import Hana

@Suite("Search contract")
struct SearchContractTests {
    @Test("tag catalog uses current site keys and Chinese labels")
    func currentTagKeys() {
        let options = SearchOptionCatalog.tagSections.flatMap(\.options)
        let valuesByTitle = Dictionary(
            options.compactMap { option in
                option.value.map { (option.title, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        #expect(valuesByTitle["同人作品"] == "同人作品")
        #expect(valuesByTitle["Furry"] == "福瑞")
        #expect(valuesByTitle["丸子头"] == "丸子頭")
        #expect(valuesByTitle["哥特萝莉塔"] == "哥德")
        #expect(valuesByTitle["背后位"] == "背後位")
        #expect(valuesByTitle["颜面骑乘"] == "顏面騎乘")
        #expect(valuesByTitle["雷火剑"] == nil)
    }

    @Test("2026-12 site filter sync: 4K tag, new tags, preview genre, sort order")
    func december2026FilterSync() {
        let tagValues = Set(SearchOptionCatalog.tagSections.flatMap(\.options).compactMap(\.value))
        #expect(tagValues.contains("4K"))
        #expect(!tagValues.contains("1080p"))
        #expect(tagValues.isSuperset(of: ["大屁股", "黑屌", "體育倉庫", "看護手交", "臀浪"]))

        #expect(SearchOptionCatalog.genres.last?.value == "新番預告")
        #expect(SearchOptionCatalog.sortOptions.suffix(2).compactMap(\.value) == ["時長最長", "他們在看"])
    }

    @Test("option lists drop their own All entry, which has no site value")
    func noBuiltInAllOption() {
        for options in [SearchOptionCatalog.genres, SearchOptionCatalog.sortOptions,
                        SearchOptionCatalog.dateOptions, SearchOptionCatalog.durationOptions] {
            #expect(!options.isEmpty)
            #expect(!options.contains { $0.value == nil || $0.value == "全部" || $0.value == "All" })
        }
        #expect(SearchOptionCatalog.genres.first?.value == "裏番")
        #expect(SearchOptionCatalog.dateOptions.first?.value == "過去 24 小時")
        #expect(SearchOptionCatalog.durationOptions.first?.value == "1 分鐘 +")
    }

    @Test("detail tags and endpoints send catalog search keys")
    func tagRequestValues() {
        #expect(SearchOptionCatalog.tagSearchKey(matching: "丸子头") == "丸子頭")
        #expect(SearchOptionCatalog.tagSearchKey(matching: "哥特萝莉塔") == "哥德")

        let endpoint = SiteEndpoint.search(
            criteria: SearchCriteria(tags: ["丸子頭", "哥德"]),
            page: 3
        )
        #expect(endpoint.queryItems.first { $0.name == "page" }?.value == "3")
        #expect(
            endpoint.queryItems
                .filter { $0.name == "tags[]" }
                .compactMap(\.value) == ["丸子頭", "哥德"]
        )
    }

    @Test("release date filter sends the site's label whatever the UI language")
    func releaseDateRequestValue() {
        func dateValue(year: Int, month: Int?) -> String? {
            SiteEndpoint.search(criteria: SearchCriteria(releaseYear: year, releaseMonth: month))
                .queryItems.first { $0.name == "date" }?.value
        }
        #expect(dateValue(year: 2024, month: 5) == "2024 年 5 月")
        #expect(dateValue(year: 2024, month: nil) == "2024 年")
    }
}

struct SiteDisplayTextTests {
    // Strings as the site showed them on 2027-01-02.
    @Test("view counts follow the UI language")
    func viewCounts() {
        #expect(SiteDisplayText.views("22.7万次", in: .english) == "227K views")
        #expect(SiteDisplayText.views("220.3万次", in: .english) == "2.2M views")
        #expect(SiteDisplayText.views("5501次", in: .english) == "5.5K views")
        #expect(SiteDisplayText.views("1次", in: .english) == "1 view")
        #expect(SiteDisplayText.views("22.7萬次", in: .simplifiedChinese) == "22.7万次")
        #expect(SiteDisplayText.views("22.7万次", in: .traditionalChinese) == "22.7萬次")
        #expect(SiteDisplayText.views("unknown", in: .english) == "unknown")
    }

    @Test("relative times follow the UI language")
    func relativeTimes() {
        #expect(SiteDisplayText.relativeTime("2個月前", in: .english) == "2 months ago")
        #expect(SiteDisplayText.relativeTime("1個月前", in: .english) == "1 month ago")
        #expect(SiteDisplayText.relativeTime("3天前", in: .english) == "3 days ago")
        #expect(SiteDisplayText.relativeTime("2個月前", in: .simplifiedChinese) == "2个月前")
        #expect(SiteDisplayText.relativeTime("5分钟前", in: .traditionalChinese) == "5分鐘前")
        #expect(SiteDisplayText.relativeTime("2026-10-03", in: .english) == "2026-10-03")
    }

    @Test("banner metadata rewrites each part and keeps the author")
    func bannerLine() {
        #expect(
            SiteDisplayText.metadataLine("MaTen • 29.2万次觀看 • 2個月前", in: .english)
                == "MaTen • 292K views • 2 months ago"
        )
        #expect(
            SiteDisplayText.metadataLine("MaTen • 29.2万次觀看 • 2個月前", in: .simplifiedChinese)
                == "MaTen • 29.2万次观看 • 2个月前"
        )
    }

    @Test("video tags in either Chinese show the same title; unknown tags stay")
    func tagLabels() {
        #expect(SearchOptionCatalog.displayLabel(forSiteLabel: "裏番") == SearchOptionCatalog.displayLabel(forSiteLabel: "里番"))
        #expect(SearchOptionCatalog.displayLabel(forSiteLabel: "丸子頭") == SearchOptionCatalog.displayLabel(forSiteLabel: "丸子头"))
        #expect(SearchOptionCatalog.displayLabel(forSiteLabel: "不存在的标签") == "不存在的标签")
    }
}
