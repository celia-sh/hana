import Foundation

struct SiteEndpoint: Hashable, Sendable {
    var path: String
    var queryItems: [URLQueryItem] = []

    static func home() -> SiteEndpoint {
        SiteEndpoint(path: "/")
    }

    static func search(query: String?, page: Int = 1) -> SiteEndpoint {
        search(criteria: SearchCriteria(query: query ?? ""), page: page)
    }

    static func search(criteria: SearchCriteria, page: Int = 1) -> SiteEndpoint {
        let criteria = criteria.normalized()
        var items = [URLQueryItem(name: "page", value: String(page))]
        if !criteria.query.isEmpty {
            items.append(URLQueryItem(name: "query", value: criteria.query))
        }
        if let genre = criteria.genre {
            items.append(URLQueryItem(name: "genre", value: genre))
        }
        if let sort = criteria.sort {
            items.append(URLQueryItem(name: "sort", value: sort))
        }
        if let date = criteria.dateQueryValue {
            items.append(URLQueryItem(name: "date", value: date))
        }
        if let duration = criteria.duration {
            items.append(URLQueryItem(name: "duration", value: duration))
        }
        for tag in criteria.tags {
            items.append(URLQueryItem(name: "tags[]", value: tag))
        }
        for brand in criteria.brands {
            items.append(URLQueryItem(name: "brands[]", value: brand))
        }
        return SiteEndpoint(path: "search", queryItems: items)
    }

    static func video(code: String) -> SiteEndpoint {
        SiteEndpoint(path: "watch", queryItems: [
            URLQueryItem(name: "v", value: code)
        ])
    }

    static func accountList(userID: String, kind: MyListKind, page: Int = 1) -> SiteEndpoint {
        SiteEndpoint(path: "user/\(userID)/\(kind.rawValue)", queryItems: [
            URLQueryItem(name: "page", value: String(page))
        ])
    }

    static func playlists(userID: String, page: Int = 1) -> SiteEndpoint {
        SiteEndpoint(path: "user/\(userID)/playlists", queryItems: [
            URLQueryItem(name: "page", value: String(page))
        ])
    }

    static func playlistItems(listCode: String, page: Int = 1) -> SiteEndpoint {
        SiteEndpoint(path: "playlist", queryItems: [
            URLQueryItem(name: "list", value: listCode),
            URLQueryItem(name: "page", value: String(page))
        ])
    }

    static func subscriptions(page: Int = 1) -> SiteEndpoint {
        SiteEndpoint(path: "subscriptions", queryItems: [
            URLQueryItem(name: "page", value: String(page))
        ])
    }

    static func comments(type: String = "video", code: String, offset: Int? = nil) -> SiteEndpoint {
        var queryItems = [
            URLQueryItem(name: "type", value: type),
            URLQueryItem(name: "id", value: code)
        ]
        if let offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        return SiteEndpoint(path: "loadComment", queryItems: queryItems)
    }

    static func commentReplies(commentID: String) -> SiteEndpoint {
        SiteEndpoint(path: "loadReplies", queryItems: [
            URLQueryItem(name: "id", value: commentID)
        ])
    }

    static func likeVideo() -> SiteEndpoint {
        SiteEndpoint(path: "like")
    }

    static func saveVideoToList() -> SiteEndpoint {
        SiteEndpoint(path: "save")
    }

    static func createPlaylist() -> SiteEndpoint {
        SiteEndpoint(path: "createPlaylist")
    }

    static func modifyPlaylist(listCode: String) -> SiteEndpoint {
        SiteEndpoint(path: "playlist/\(listCode)")
    }

    static func playlistItem(id: String) -> SiteEndpoint {
        SiteEndpoint(path: "playlist/items/\(id)")
    }

    static func deleteUserTabItem(videoCode: String) -> SiteEndpoint {
        SiteEndpoint(path: "user/tab-item/\(videoCode)")
    }

    static func subscribeArtist() -> SiteEndpoint {
        SiteEndpoint(path: "subscribe")
    }

    static func createComment() -> SiteEndpoint {
        SiteEndpoint(path: "createComment")
    }

    static func replyComment() -> SiteEndpoint {
        SiteEndpoint(path: "replyComment")
    }

    static func commentLike() -> SiteEndpoint {
        SiteEndpoint(path: "commentLike")
    }

    static func report(userID: String) -> SiteEndpoint {
        SiteEndpoint(path: "user/\(userID)/report")
    }

    func url(relativeTo baseURL: URL) throws -> URL {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw NetworkError.invalidURL
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else {
            throw NetworkError.invalidURL
        }
        return url
    }
}
