import Foundation

enum Route: Hashable {
    case video(String)
    case homeSection(HomeSection)
    case search(SearchCriteria)
    case lockedSearch(SearchCriteria)
    case watchHistory
    case watchLater
    case playlists
    case remotePlaylist(PlaylistSummary)
    case downloads
    case settings
}

struct SearchOption: Identifiable, Hashable, Sendable {
    var id: String { value ?? title }

    let title: String
    let value: String?
}

struct SearchCriteria: Hashable, Codable, Sendable {
    var query: String = ""
    var genre: String?
    var sort: String?
    var date: String?
    var releaseYear: Int?
    var releaseMonth: Int?
    var duration: String?
    var tags: [String] = []
    var brands: [String] = []

    static let empty = SearchCriteria()

    static func tag(_ tag: String) -> SearchCriteria {
        SearchCriteria(tags: [tag])
    }

    static func artist(name: String, genre: String?) -> SearchCriteria {
        SearchCriteria(query: name, genre: genre)
    }

    static func genre(_ genre: String) -> SearchCriteria {
        SearchCriteria(genre: genre)
    }

    /// A date range preset replaces a chosen year and month.
    mutating func setDatePreset(_ value: String?) {
        date = value
        if value != nil {
            releaseYear = nil
            releaseMonth = nil
        }
    }

    /// A year replaces a date range preset; clearing it clears the month too.
    mutating func setReleaseYear(_ year: Int?) {
        releaseYear = year
        if year == nil {
            releaseMonth = nil
        } else {
            date = nil
        }
    }

    /// A month needs a year: without one it takes the current year.
    mutating func setReleaseMonth(_ month: Int?) {
        releaseMonth = month
        if month != nil {
            releaseYear = releaseYear ?? Calendar.current.component(.year, from: .now)
            date = nil
        }
    }

    static var releaseYearOptions: [Int] {
        let currentYear = Calendar.current.component(.year, from: .now)
        return Array((1990...(currentYear + 1)).reversed())
    }

    var isEmpty: Bool {
        normalized().query.isEmpty
            && normalized().genre == nil
            && normalized().sort == nil
            && normalized().date == nil
            && normalized().duration == nil
            && normalized().tags.isEmpty
            && normalized().brands.isEmpty
    }

    var summary: String {
        let items = activeFilters
        if items.isEmpty {
            return String(localized: "搜索")
        }
        return items.joined(separator: " · ")
    }

    var historyKey: String {
        encodedJSONString() ?? summary
    }

    var activeFilters: [String] {
        let criteria = normalized()
        var items: [String] = []
        if !criteria.query.isEmpty {
            items.append(criteria.query)
        }
        if let genre = criteria.genre {
            items.append(String(localized: "类型：\(SearchOptionCatalog.title(for: genre, in: SearchOption.genres))"))
        }
        if let sort = criteria.sort {
            items.append(String(localized: "排序：\(SearchOptionCatalog.title(for: sort, in: SearchOption.sortOptions))"))
        }
        if let date = criteria.date {
            items.append(String(localized: "日期：\(SearchOptionCatalog.title(for: date, in: SearchOption.dateOptions))"))
        } else if let releaseDateText = criteria.releaseDateText {
            items.append(String(localized: "日期：\(releaseDateText)"))
        }
        if let duration = criteria.duration {
            items.append(String(localized: "时长：\(SearchOptionCatalog.title(for: duration, in: SearchOption.durationOptions))"))
        }
        let visibleTags = criteria.tags.filter { tag in
            criteria.query.isEmpty || !SearchOptionCatalog.tagSearchKey(tag, matches: criteria.query)
        }
        if !visibleTags.isEmpty {
            items.append(String(localized: "标签：\(visibleTags.map { SearchOptionCatalog.title(for: $0, in: SearchOptionCatalog.tagSections) }.joined(separator: String(localized: "、", comment: "Separator between list items")))"))
        }
        if !criteria.brands.isEmpty {
            items.append(String(localized: "厂商：\(criteria.brands.map { SearchOptionCatalog.title(for: $0, in: SearchOptionCatalog.brandSections) }.joined(separator: String(localized: "、", comment: "Separator between list items")))"))
        }
        return items
    }

    var hasNonQueryFilters: Bool {
        let criteria = normalized()
        return criteria.genre != nil
            || criteria.sort != nil
            || criteria.date != nil
            || criteria.releaseYear != nil
            || criteria.releaseMonth != nil
            || criteria.duration != nil
            || !criteria.tags.isEmpty
            || !criteria.brands.isEmpty
    }

    func applyingLockedQuery(_ lockedQuery: String?) -> SearchCriteria {
        guard let lockedQuery else { return normalized() }
        var criteria = normalized()
        criteria.query = lockedQuery
        return criteria.normalized()
    }

    func normalized() -> SearchCriteria {
        SearchCriteria(
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            genre: normalizedOptional(genre),
            sort: normalizedOptional(sort),
            date: normalizedOptional(date),
            releaseYear: normalizedReleaseYear(date: date, year: releaseYear),
            releaseMonth: normalizedReleaseMonth(date: date, year: releaseYear, month: releaseMonth),
            duration: normalizedOptional(duration),
            tags: normalizedList(tags),
            brands: normalizedList(brands)
        )
    }

    var dateQueryValue: String? {
        let criteria = normalized()
        if let date = criteria.date {
            return date
        }
        return criteria.releaseDateQueryValue
    }

    /// The site's own date label, sent as `date=`; never localize it.
    private var releaseDateQueryValue: String? {
        guard let releaseYear else { return nil }
        if let releaseMonth {
            return "\(releaseYear) 年 \(releaseMonth) 月"
        }
        return "\(releaseYear) 年"
    }

    /// The same date for display, in the UI language.
    var releaseDateText: String? {
        guard let releaseYear else { return nil }
        if let releaseMonth,
           let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: releaseYear, month: releaseMonth)) {
            return date.formatted(.dateTime.year().month())
        }
        return String(localized: "\(String(releaseYear)) 年") // String: no digit grouping ("2,025")
    }

    private func normalizedOptional(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              text != "全部" else {
            return nil
        }
        return text
    }

    private func normalizedList(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seen.insert(text).inserted else { return nil }
            return text
        }
    }

    private func normalizedReleaseYear(date: String?, year: Int?) -> Int? {
        guard normalizedOptional(date) == nil else { return nil }
        guard let year, (1990...Calendar.current.component(.year, from: .now) + 1).contains(year) else {
            return nil
        }
        return year
    }

    private func normalizedReleaseMonth(date: String?, year: Int?, month: Int?) -> Int? {
        guard normalizedReleaseYear(date: date, year: year) != nil else { return nil }
        guard let month, (1...12).contains(month) else { return nil }
        return month
    }

    func encodedJSONString() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(normalized()) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decoded(from json: String) -> SearchCriteria? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SearchCriteria.self, from: data).normalized()
    }
}

extension SearchOption {
    static let genres: [SearchOption] = SearchOptionCatalog.genres
    static let sortOptions: [SearchOption] = SearchOptionCatalog.sortOptions
    static let dateOptions: [SearchOption] = SearchOptionCatalog.dateOptions
    static let durationOptions: [SearchOption] = SearchOptionCatalog.durationOptions
}

struct HomeBanner: Identifiable, Hashable, Sendable {
    var id: String { videoCode ?? title }

    let title: String
    let description: String?
    let coverURL: URL?
    let videoCode: String?
}

struct HomeSection: Identifiable, Hashable, Sendable {
    var id: String { key }

    let key: String
    let title: String
    let videos: [VideoItem]
}

struct HomePage: Hashable, Sendable {
    let banner: HomeBanner?
    let sections: [HomeSection]
}

struct UserProfile: Hashable, Sendable {
    let id: String
    let username: String
    let avatarURL: URL?
}

enum MyListKind: String, Hashable, Sendable {
    case favorites = "likes"
    case watchLater = "saves"
}

struct VideoItem: Identifiable, Hashable, Sendable {
    enum Style: String, Codable, Sendable {
        case normal
        case compact
    }

    var id: String { videoCode }

    let title: String
    let coverURL: URL?
    let videoCode: String
    let duration: String?
    let views: String?
    let uploadTime: String?
    let artist: String?
    let style: Style
    /// 自定义播放清单里的条目 ID（卡片 id="playlist-item-<ID>"），删除条目时使用。
    var playlistItemID: String? = nil

    static let placeholders: [VideoItem] = [
        VideoItem(
            title: String(localized: "等待首页解析"),
            coverURL: nil,
            videoCode: "placeholder-home",
            duration: nil,
            views: nil,
            uploadTime: nil,
            artist: nil,
            style: .normal
        )
    ]
}

nonisolated extension Sequence where Element == VideoItem {
    func deduplicatedByVideoCode() -> [VideoItem] {
        var seen = Set<String>()
        return filter { seen.insert($0.videoCode).inserted }
    }
}

struct AccountVideoList: Hashable, Sendable {
    let videos: [VideoItem]
    let description: String?
    let csrfToken: String?
    let maxPage: Int
}

struct PlaylistSummary: Identifiable, Hashable, Sendable {
    var id: String { listCode }

    let listCode: String
    let title: String
    let total: Int
    let coverURL: URL?
}

struct PlaylistsPage: Hashable, Sendable {
    let playlists: [PlaylistSummary]
    let csrfToken: String?
    let maxPage: Int
}

struct SubscriptionArtist: Identifiable, Hashable, Sendable {
    var id: String { artistID ?? name }

    let name: String
    let avatarURL: URL?
    let userID: String?
    let artistID: String?

    var canManageSubscription: Bool {
        userID?.isEmpty == false && artistID?.isEmpty == false
    }
}

struct SubscriptionsPage: Hashable, Sendable {
    let artists: [SubscriptionArtist]
    let videos: [VideoItem]
    let csrfToken: String?
    let maxPage: Int
}

struct Artist: Identifiable, Hashable, Sendable {
    struct Subscription: Hashable, Sendable {
        let userID: String
        let artistID: String
        var isSubscribed: Bool
    }

    var id: String { name }

    let name: String
    let avatarURL: URL?
    let genre: String
    var subscription: Subscription?

    var isSubscribed: Bool {
        subscription?.isSubscribed == true
    }
}

struct VideoListState: Hashable, Sendable {
    struct Playlist: Identifiable, Hashable, Sendable {
        var id: String { code }

        let code: String
        let title: String
        var isSelected: Bool
    }

    var isWatchLater: Bool
    var watchLaterCode: String?
    var playlists: [Playlist]
}

struct VideoSeries: Hashable, Sendable {
    let title: String?
    let videos: [SeriesVideo]

    var currentVideoCode: String? {
        videos.first(where: \.isCurrent)?.videoCode
    }
}

struct SeriesVideo: Identifiable, Hashable, Sendable {
    var id: String { videoCode }

    let videoCode: String
    let title: String
    let coverURL: URL?
    let duration: String?
    let views: String?
    let rating: String?
    let author: String?
    let category: String?
    let uploadTime: String?
    let isCurrent: Bool
}

struct ResolutionLink: Identifiable, Hashable, Sendable {
    var id: String { "\(quality)-\(url.absoluteString)" }

    let quality: String
    let url: URL
    let mimeType: String?

    /// 清晰度对应的视频高度：「4K」→ 2160，「1080P」→ 1080；无法识别为 nil。
    var height: Int? {
        switch quality.uppercased() {
        case "4K": 2160
        case "8K": 4320
        default: Int(quality.uppercased().prefix { $0.isNumber })
        }
    }
}

struct Video: Identifiable, Hashable, Sendable {
    var id: String { videoCode }

    let videoCode: String
    let title: String
    let coverURL: URL?
    let chineseTitle: String?
    let introduction: String?
    let uploadTime: Date?
    let views: String?
    let tags: [String]
    let resolutions: [ResolutionLink]
    let relatedVideos: [VideoItem]
    let series: VideoSeries?
    let originalComicURL: URL?
    let favoriteCount: Int?
    let isFavorite: Bool
    let csrfToken: String?
    let currentUserID: String?
    let artist: Artist?
    let listState: VideoListState?
}

extension Video {
    func updatingFavorite(isFavorite: Bool, favoriteCount: Int?) -> Video {
        Video(
            videoCode: videoCode,
            title: title,
            coverURL: coverURL,
            chineseTitle: chineseTitle,
            introduction: introduction,
            uploadTime: uploadTime,
            views: views,
            tags: tags,
            resolutions: resolutions,
            relatedVideos: relatedVideos,
            series: series,
            originalComicURL: originalComicURL,
            favoriteCount: favoriteCount,
            isFavorite: isFavorite,
            csrfToken: csrfToken,
            currentUserID: currentUserID,
            artist: artist,
            listState: listState
        )
    }
}

struct CommentPost: Hashable, Sendable {
    let foreignID: String?
    let isPositive: Bool
    let likeUserID: String?
    let commentLikesCount: Int?
    let commentLikesSum: Int?
    var likeCommentStatus: Bool
    var unlikeCommentStatus: Bool
}

struct Comment: Identifiable, Hashable, Sendable {
    var id: String {
        commentID ?? post.foreignID ?? "\(username)-\(date)-\(content)"
    }

    let avatarURL: URL?
    let username: String
    let date: String
    let content: String
    var thumbUp: Int?
    let isChildComment: Bool
    let hasMoreReplies: Bool
    let replyCount: Int?
    var commentID: String?
    var post: CommentPost
    let reportableID: String?
    let reportableType: String?

    var isLiked: Bool { post.likeCommentStatus }
    var isDisliked: Bool { post.unlikeCommentStatus }

    func toggledLike() -> Comment {
        toggledReaction(isPositive: true)
    }

    func toggledDislike() -> Comment {
        toggledReaction(isPositive: false)
    }

    private func toggledReaction(isPositive: Bool) -> Comment {
        var copy = self
        let count = copy.thumbUp ?? 0
        if isPositive {
            if copy.post.likeCommentStatus {
                copy.post.likeCommentStatus = false
                copy.thumbUp = count - 1
            } else {
                copy.post.likeCommentStatus = true
                copy.post.unlikeCommentStatus = false
                copy.thumbUp = count + 1
            }
        } else {
            if copy.post.unlikeCommentStatus {
                copy.post.unlikeCommentStatus = false
                copy.thumbUp = count + 1
            } else {
                copy.post.likeCommentStatus = false
                copy.post.unlikeCommentStatus = true
                copy.thumbUp = count - 1
            }
        }
        return copy
    }
}

struct CommentsPage: Hashable, Sendable {
    var comments: [Comment]
    let currentUserID: String?
    let csrfToken: String?
    /// 网站分批返回评论（每批 100 条）；非 nil 表示还有下一批，值为请求用的 offset。
    var nextOffset: Int? = nil

    var hasMore: Bool { nextOffset != nil }

    /// 追加下一批评论，按 id 去重并保留先出现的那条。
    func appending(_ next: CommentsPage) -> CommentsPage {
        var copy = self
        var seen = Set(comments.map(\.id))
        let added = next.comments.filter { seen.insert($0.id).inserted }
        copy.comments += added
        // 一批里没有新评论就停止翻页，避免服务器重复返回同一批时无限加载。
        copy.nextOffset = added.isEmpty ? nil : next.nextOffset
        return copy
    }
}

enum LoadableState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)
}
