import Foundation
import Observation

enum VideoCachePolicy: Equatable {
    case returnCacheDataElseLoad
    case reloadIgnoringCache
}

@Observable
final class SiteRepository {
    private struct CachedVideo {
        let video: Video
        var lastAccessedAt: Date
    }

    private static let maximumVideoCacheCount = 12

    @ObservationIgnored private let httpClient: HTTPClient
    @ObservationIgnored private let parser: SiteHTMLParser
    @ObservationIgnored private var videoCache: [String: CachedVideo] = [:]
    private(set) var favoriteRevision = 0

    init(httpClient: HTTPClient, parser: SiteHTMLParser) {
        self.httpClient = httpClient
        self.parser = parser
    }

    /// Parsing a whole page takes tens of milliseconds (the 235 KB home page:
    /// 38–63 ms in the simulator), which froze scrolling when a list loaded its
    /// next page, so it runs off the main actor.
    private func parsed<Value: Sendable>(
        _ html: String,
        _ parse: @escaping @Sendable (SiteHTMLParser, String) throws -> Value
    ) async throws -> Value {
        try await Self.parsed(html, with: parser, parse)
    }

    @concurrent
    private nonisolated static func parsed<Value: Sendable>(
        _ html: String,
        with parser: SiteHTMLParser,
        _ parse: @Sendable (SiteHTMLParser, String) throws -> Value
    ) async throws -> Value {
        try parse(parser, html)
    }

    func homePage() async throws -> HomePage {
        let html = try await httpClient.html(for: .home())
        return try await parsed(html) { try $0.parseHome($1) }
    }

    func currentUser(
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> UserProfile? {
        let html = try await httpClient.html(
            for: .home(),
            cachePolicy: .reloadIgnoringLocalCacheData,
            automaticallyResolvesCloudflareChallenges: automaticallyResolvesCloudflareChallenges
        )
        return try await parsed(html) { try $0.parseCurrentUser($1) }
    }

    func search(query: String, page: Int = 1) async throws -> [VideoItem] {
        try await search(criteria: SearchCriteria(query: query), page: page)
    }

    func search(criteria: SearchCriteria, page: Int = 1) async throws -> [VideoItem] {
        let html = try await httpClient.html(for: .search(criteria: criteria, page: page))
        return try await parsed(html) { try $0.parseSearch($1) }
    }

    func cachedVideo(code: String) -> Video? {
        guard var cached = videoCache[code] else { return nil }
        cached.lastAccessedAt = .now
        videoCache[code] = cached
        return cached.video
    }

    func video(
        code: String,
        cachePolicy: VideoCachePolicy = .returnCacheDataElseLoad
    ) async throws -> Video {
        if cachePolicy == .returnCacheDataElseLoad, let cached = cachedVideo(code: code) {
            return cached
        }
        let html = try await httpClient.html(for: .video(code: code))
        let video = try await parsed(html) { try $0.parseVideo($1, videoCode: code) }
        storeCachedVideo(video, code: code)
        return video
    }

    func clearVideoCache() {
        videoCache.removeAll()
    }

    private func storeCachedVideo(_ video: Video, code: String) {
        videoCache[code] = CachedVideo(video: video, lastAccessedAt: .now)
        removeOldCachedVideosIfNeeded(excluding: code)
    }

    private func removeOldCachedVideosIfNeeded(excluding currentCode: String) {
        while videoCache.count > Self.maximumVideoCacheCount {
            guard let oldest = videoCache
                .filter({ $0.key != currentCode })
                .min(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })?
                .key else {
                return
            }
            videoCache.removeValue(forKey: oldest)
        }
    }

    func accountVideos(kind: MyListKind, userID: String, page: Int = 1) async throws -> AccountVideoList {
        let html = try await httpClient.html(
            for: .accountList(userID: userID, kind: kind, page: page),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parseAccountVideoList($1) }
    }

    func playlists(userID: String, page: Int = 1) async throws -> PlaylistsPage {
        let html = try await httpClient.html(
            for: .playlists(userID: userID, page: page),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parsePlaylists($1) }
    }

    func playlistItems(listCode: String, page: Int = 1) async throws -> AccountVideoList {
        let html = try await httpClient.html(
            for: .playlistItems(listCode: listCode, page: page),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parsePlaylistItems($1) }
    }

    func subscriptions(page: Int = 1) async throws -> SubscriptionsPage {
        let html = try await httpClient.html(
            for: .subscriptions(page: page),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parseSubscriptions($1) }
    }

    func comments(type: String = "video", code: String) async throws -> CommentsPage {
        let html = try await httpClient.html(
            for: .comments(type: type, code: code),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parseComments($1) }
    }

    func moreComments(type: String = "video", code: String, offset: Int) async throws -> CommentsPage {
        let json = try await httpClient.html(
            for: .comments(type: type, code: code, offset: offset),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(json) { try $0.parseMoreComments($1) }
    }

    func comments(videoCode: String) async throws -> CommentsPage {
        try await comments(type: "video", code: videoCode)
    }

    func commentReplies(commentID: String) async throws -> CommentsPage {
        let html = try await httpClient.html(
            for: .commentReplies(commentID: commentID),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await parsed(html) { try $0.parseCommentReplies($1) }
    }

    func setVideoFavorite(video: Video, shouldFavorite: Bool) async throws {
        let currentUserID = video.currentUserID ?? ""
        _ = try await httpClient.postForm(
            to: .likeVideo(),
            fields: [
                "like-foreign-id": video.videoCode,
                "like-status": shouldFavorite ? "" : "1",
                "_token": video.csrfToken,
                "like-user-id": currentUserID,
                "like-is-positive": "1"
            ],
            csrfToken: video.csrfToken
        )
        updateCachedFavorite(video: video, shouldFavorite: shouldFavorite)
    }

    private func updateCachedFavorite(video: Video, shouldFavorite: Bool) {
        let source = videoCache[video.videoCode]?.video ?? video
        let updatedCount = source.favoriteCount.map { count in
            guard source.isFavorite != shouldFavorite else { return count }
            return max(count + (shouldFavorite ? 1 : -1), 0)
        }
        storeCachedVideo(
            source.updatingFavorite(
                isFavorite: shouldFavorite,
                favoriteCount: updatedCount
            ),
            code: source.videoCode
        )
        favoriteRevision &+= 1
    }

    func setVideoWatchLater(video: Video, shouldSave: Bool) async throws {
        let listCode = video.listState?.watchLaterCode ?? MyListKind.watchLater.rawValue
        try await saveVideoToList(
            videoCode: video.videoCode,
            listCode: listCode,
            isSelected: shouldSave,
            userID: video.currentUserID ?? "",
            csrfToken: video.csrfToken
        )
    }

    func setVideoPlaylist(video: Video, listCode: String, shouldAdd: Bool) async throws {
        try await saveVideoToList(
            videoCode: video.videoCode,
            listCode: listCode,
            isSelected: shouldAdd,
            userID: video.currentUserID ?? "",
            csrfToken: video.csrfToken
        )
    }

    func createPlaylist(videoCode: String = "", title: String, description: String, csrfToken: String?) async throws {
        _ = try await httpClient.postForm(
            to: .createPlaylist(),
            fields: [
                "_token": csrfToken,
                "create-playlist-video-id": videoCode,
                "playlist-title": title,
                "playlist-description": description
            ],
            csrfToken: csrfToken,
            additionalSuccessStatusCodes: [500]
        )
    }

    func createPlaylist(video: Video, title: String, description: String) async throws {
        try await createPlaylist(
            videoCode: video.videoCode,
            title: title,
            description: description,
            csrfToken: video.csrfToken
        )
    }

    func modifyPlaylist(
        listCode: String,
        title: String,
        description: String,
        delete: Bool,
        csrfToken: String?
    ) async throws {
        _ = try await httpClient.postForm(
            to: .modifyPlaylist(listCode: listCode),
            fields: [
                "playlist-title": title,
                "playlist-description": description,
                "playlist-delete": delete ? "on" : nil,
                "_token": csrfToken,
                "_method": "PUT"
            ],
            csrfToken: csrfToken,
            additionalSuccessStatusCodes: [302]
        )
    }

    func deletePlaylistItem(listCode: String, video: VideoItem, csrfToken: String?) async throws {
        // 2026-08 起自定义清单按条目 ID 删除；页面没给条目 ID 时退回旧接口。
        guard let itemID = video.playlistItemID else {
            try await deletePlaylistItem(listCode: listCode, videoCode: video.videoCode, csrfToken: csrfToken)
            return
        }
        let data = try await httpClient.deleteJSON(to: .playlistItem(id: itemID), body: nil, csrfToken: csrfToken)
        guard let response = try? JSONDecoder().decode(DeletePlaylistItemResponse.self, from: data),
              response.success else {
            throw NetworkError.invalidResponse
        }
    }

    func deletePlaylistItem(listCode: String, videoCode: String, csrfToken: String?) async throws {
        let data = try await httpClient.deleteJSON(
            to: .deleteUserTabItem(videoCode: videoCode),
            body: ["tab": listCode],
            csrfToken: csrfToken
        )
        guard let response = try? JSONDecoder().decode(DeletePlaylistItemResponse.self, from: data),
              response.success else {
            throw NetworkError.invalidResponse
        }
    }

    func deleteAccountVideo(kind: MyListKind, videoCode: String, csrfToken: String?) async throws {
        try await deletePlaylistItem(listCode: kind.rawValue, videoCode: videoCode, csrfToken: csrfToken)
        guard kind == .favorites else { return }
        if let cached = cachedVideo(code: videoCode) {
            updateCachedFavorite(video: cached, shouldFavorite: false)
        } else {
            favoriteRevision &+= 1
        }
    }

    func setArtistSubscribed(artist: Artist, shouldSubscribe: Bool, csrfToken: String?) async throws {
        guard let subscription = artist.subscription else {
            throw NetworkError.invalidResponse
        }
        try await setArtistSubscribed(
            userID: subscription.userID,
            artistID: subscription.artistID,
            shouldSubscribe: shouldSubscribe,
            csrfToken: csrfToken
        )
    }

    func setArtistSubscribed(
        userID: String,
        artistID: String,
        shouldSubscribe: Bool,
        csrfToken: String?
    ) async throws {
        _ = try await httpClient.postForm(
            to: .subscribeArtist(),
            fields: [
                "_token": csrfToken,
                "subscribe-user-id": userID,
                "subscribe-artist-id": artistID,
                "subscribe-status": shouldSubscribe ? "" : "1"
            ],
            csrfToken: csrfToken
        )
    }

    private func saveVideoToList(
        videoCode: String,
        listCode: String,
        isSelected: Bool,
        userID: String,
        csrfToken: String?
    ) async throws {
        _ = try await httpClient.postForm(
            to: .saveVideoToList(),
            fields: [
                "_token": csrfToken,
                "input_id": listCode,
                "video_id": videoCode,
                "is_checked": isSelected ? "true" : "false",
                "user_id": userID
            ],
            csrfToken: csrfToken
        )
    }

    func postComment(type: String = "video", code: String, text: String, commentsPage: CommentsPage) async throws {
        guard let currentUserID = commentsPage.currentUserID else {
            throw NetworkError.invalidResponse
        }
        _ = try await httpClient.postForm(
            to: .createComment(),
            fields: [
                "_token": commentsPage.csrfToken,
                "comment-user-id": currentUserID,
                "comment-type": type,
                "comment-foreign-id": code,
                "comment-text": text,
                "comment-count": "1",
                "comment-is-political": "0"
            ],
            csrfToken: commentsPage.csrfToken
        )
    }

    func postComment(videoCode: String, text: String, commentsPage: CommentsPage) async throws {
        try await postComment(type: "video", code: videoCode, text: text, commentsPage: commentsPage)
    }

    func postCommentReply(commentID: String, text: String, csrfToken: String?) async throws {
        _ = try await httpClient.postForm(
            to: .replyComment(),
            fields: [
                "_token": csrfToken,
                "reply-comment-id": commentID,
                "reply-comment-text": text
            ],
            csrfToken: csrfToken
        )
    }

    func setCommentLike(_ comment: Comment, isPositive: Bool, csrfToken: String?) async throws {
        _ = try await httpClient.postForm(
            to: .commentLike(),
            fields: [
                "_token": csrfToken,
                "foreign_type": comment.isChildComment ? "reply" : "comment",
                "foreign_id": comment.post.foreignID,
                "is_positive": isPositive ? "1" : "0",
                "comment-like-user-id": comment.post.likeUserID,
                "comment-likes-count": String(comment.post.commentLikesCount ?? comment.thumbUp ?? 0),
                "comment-likes-sum": String(comment.post.commentLikesSum ?? 0),
                "like-comment-status": comment.post.likeCommentStatus ? "1" : "0",
                "unlike-comment-status": comment.post.unlikeCommentStatus ? "1" : "0"
            ],
            csrfToken: csrfToken
        )
    }

    func reportComment(
        _ comment: Comment,
        reason: String,
        currentUserID: String,
        redirectURL: String,
        csrfToken: String?
    ) async throws {
        _ = try await httpClient.postForm(
            to: .report(userID: currentUserID),
            fields: [
                "_token": csrfToken,
                "redirect-url": redirectURL,
                "reportable-id": comment.reportableID,
                "reportable-type": comment.reportableType,
                "reason": reason
            ],
            csrfToken: csrfToken
        )
    }
}

private struct DeletePlaylistItemResponse: Decodable {
    let success: Bool
}
