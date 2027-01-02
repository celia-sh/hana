import Foundation

@MainActor
protocol CloudflareChallengeResolving: AnyObject {
    var cloudflareVerificationGeneration: UInt64 { get }

    func resolveCloudflareChallenge(
        at url: URL,
        requestGeneration: UInt64
    ) async -> Bool
    func cloudflareVerificationDidFail()
}

enum NetworkError: LocalizedError {
    case invalidURL
    case invalidResponse
    case authenticationFailed
    case httpStatus(Int, URL?)
    case cloudflareChallenge(URL)
    case cloudflareVerificationCancelled
    case cloudflareVerificationFailed
    case invalidTextEncoding

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            String(localized: "URL 无效")
        case .invalidResponse:
            String(localized: "服务器响应无效")
        case .authenticationFailed:
            String(localized: "登录失败，请检查账号和密码")
        case .httpStatus(let statusCode, _):
            "HTTP \(statusCode)"
        case .cloudflareChallenge:
            String(localized: "需要 Cloudflare 验证")
        case .cloudflareVerificationCancelled:
            String(localized: "已取消站点验证")
        case .cloudflareVerificationFailed:
            String(localized: "站点验证未生效，请重试或更换网络")
        case .invalidTextEncoding:
            String(localized: "页面编码解析失败")
        }
    }
}

final class HTTPClient {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    let baseURL: URL

    private let session: URLSession
    private let sessionCookieStore: SessionCookieStore
    private weak var cloudflareChallengeResolver: (any CloudflareChallengeResolving)?

    init(
        baseURL: URL,
        sessionCookieStore: SessionCookieStore,
        cloudflareChallengeResolver: (any CloudflareChallengeResolving)? = nil,
        session: URLSession? = nil
    ) {
        self.baseURL = baseURL
        self.sessionCookieStore = sessionCookieStore
        self.cloudflareChallengeResolver = cloudflareChallengeResolver
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.httpShouldSetCookies = true
            configuration.httpCookieAcceptPolicy = .always
            configuration.httpCookieStorage = .shared
            configuration.requestCachePolicy = .useProtocolCachePolicy
            configuration.connectionProxyDictionary = NetworkProxySettings.current().connectionProxyDictionary
            configuration.urlCache = URLCache(
                memoryCapacity: 24 * 1024 * 1024,
                diskCapacity: 96 * 1024 * 1024
            )
            self.session = URLSession(configuration: configuration)
        }
    }

    func html(
        for endpoint: SiteEndpoint,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> String {
        let data = try await data(
            for: endpoint,
            cachePolicy: cachePolicy,
            automaticallyResolvesCloudflareChallenges: automaticallyResolvesCloudflareChallenges
        )
        guard let html = String(data: data, encoding: .utf8) else {
            throw NetworkError.invalidTextEncoding
        }
        return html
    }

    func data(
        for endpoint: SiteEndpoint,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> Data {
        let url = try endpoint.url(relativeTo: baseURL)
        return try await data(
            from: url,
            cachePolicy: cachePolicy,
            automaticallyResolvesCloudflareChallenges: automaticallyResolvesCloudflareChallenges
        )
    }

    func data(
        from url: URL,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        timeoutInterval: TimeInterval = 20,
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        request.cachePolicy = cachePolicy
        pageHeaders(for: url).forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, httpResponse) = try await responseData(
            for: request,
            automaticallyResolvesCloudflareChallenges: automaticallyResolvesCloudflareChallenges
        )

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw NetworkError.httpStatus(httpResponse.statusCode, url)
        }

        return data
    }

    func postForm(
        to endpoint: SiteEndpoint,
        fields: [String: String?],
        csrfToken: String? = nil,
        additionalSuccessStatusCodes: Set<Int> = [],
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> Data {
        let url = try endpoint.url(relativeTo: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        pageHeaders(for: url).forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        if let csrfToken {
            request.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-TOKEN")
        }
        request.httpBody = formBody(from: fields)

        let (data, httpResponse) = try await responseData(
            for: request,
            automaticallyResolvesCloudflareChallenges: automaticallyResolvesCloudflareChallenges
        )

        let isSuccess = (200..<300).contains(httpResponse.statusCode)
            || additionalSuccessStatusCodes.contains(httpResponse.statusCode)
        guard isSuccess else {
            throw NetworkError.httpStatus(httpResponse.statusCode, url)
        }

        return data
    }

    func deleteJSON(
        to endpoint: SiteEndpoint,
        body: [String: String]?,
        csrfToken: String? = nil
    ) async throws -> Data {
        let url = try endpoint.url(relativeTo: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        pageHeaders(for: url).forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        if let csrfToken {
            request.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-TOKEN")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, httpResponse) = try await responseData(for: request)

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw NetworkError.httpStatus(httpResponse.statusCode, url)
        }

        return data
    }

    func pageHeaders(for url: URL? = nil) -> [String: String] {
        var headers = [
            "User-Agent": Self.userAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ",")
        ]
        if let url, let cookie = cookieHeader(for: url) {
            headers["Cookie"] = cookie
        }
        return headers
    }

    func imageURLRequest(
        for url: URL,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        timeoutInterval: TimeInterval = 20
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        request.cachePolicy = cachePolicy
        imageHeaders(for: url).forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    func imageHeaders(for url: URL) -> [String: String] {
        var headers = [
            "User-Agent": Self.userAgent,
            "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
            "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ","),
            "Referer": baseURL.absoluteString
        ]
        if let cookie = cookieHeader(for: url) {
            headers["Cookie"] = cookie
        }
        return headers
    }

    func mediaHeaders(for url: URL) -> [String: String] {
        var headers = [
            "User-Agent": Self.userAgent,
            "Accept": "video/mp4,video/*;q=0.9,*/*;q=0.8",
            "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ","),
            "Referer": baseURL.absoluteString
        ]
        if let cookie = cookieHeader(for: url) {
            headers["Cookie"] = cookie
        }
        return headers
    }

    private func cookieHeader(for url: URL) -> String? {
        var names: Set<String> = []
        var pairs: [String] = []

        for cookie in HTTPCookieStorage.shared.cookies(for: url) ?? [] where cookie.name != VideoLanguagePreference.cookieName {
            names.insert(cookie.name)
            pairs.append("\(cookie.name)=\(cookie.value)")
        }

        if isSiteURL(url),
           let storedCookieHeader = sessionCookieStore.cookieHeader(for: baseURL) {
            for pair in cookiePairs(from: storedCookieHeader)
            where pair.name != VideoLanguagePreference.cookieName && !names.contains(pair.name) {
                names.insert(pair.name)
                pairs.append("\(pair.name)=\(pair.value)")
            }
        }

        if isSiteURL(url),
           let language = VideoLanguagePreference.cookieValue(
            for: UserDefaults.standard.string(forKey: SettingsKey.videoLanguage)
           ) {
            pairs.append("\(VideoLanguagePreference.cookieName)=\(language)")
        }

        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private func cookiePairs(from header: String) -> [(name: String, value: String)] {
        header.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            return (name: parts[0], value: parts[1])
        }
    }

    private func isSiteURL(_ url: URL) -> Bool {
        guard let requestHost = url.host(),
              let siteHost = baseURL.host() else {
            return false
        }
        return requestHost == siteHost || requestHost.hasSuffix(".\(siteHost)")
    }

    private func responseData(
        for request: URLRequest,
        automaticallyResolvesCloudflareChallenges: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        let requestGeneration = cloudflareChallengeResolver?.cloudflareVerificationGeneration
        let initial = try await execute(request)
        guard isCloudflareChallenge(initial.response) else {
            return initial
        }
        guard request.url != nil else {
            throw NetworkError.invalidURL
        }
        guard let challengeURL = initial.response.url,
              isCloudflareRecoveryURL(challengeURL) else {
            return initial
        }
        guard automaticallyResolvesCloudflareChallenges,
              let cloudflareChallengeResolver else {
            throw NetworkError.cloudflareChallenge(challengeURL)
        }

        let didVerify = await cloudflareChallengeResolver.resolveCloudflareChallenge(
            at: challengeURL,
            requestGeneration: requestGeneration
                ?? cloudflareChallengeResolver.cloudflareVerificationGeneration
        )
        guard didVerify else {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw NetworkError.cloudflareVerificationCancelled
        }

        let retried = try await execute(requestRefreshingCookieHeader(request))
        if isCloudflareChallenge(retried.response),
           let retryURL = retried.response.url,
           isCloudflareRecoveryURL(retryURL) {
            cloudflareChallengeResolver.cloudflareVerificationDidFail()
            throw NetworkError.cloudflareVerificationFailed
        }
        return retried
    }

    private func execute(_ request: URLRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            // URLSession reports a cancelled task as URLError.cancelled. Callers skip
            // CancellationError; this one reached the user as an alert reading
            // "cancelled" when 收藏 was left mid-refresh.
            throw CancellationError()
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidResponse
        }
        return (data, httpResponse)
    }

    private func requestRefreshingCookieHeader(_ request: URLRequest) -> URLRequest {
        guard let url = request.url else { return request }
        var refreshed = request
        refreshed.setValue(cookieHeader(for: url), forHTTPHeaderField: "Cookie")
        return refreshed
    }

    private func isCloudflareChallenge(_ response: HTTPURLResponse) -> Bool {
        response.statusCode == 403
            && response.value(forHTTPHeaderField: "cf-mitigated") == "challenge"
    }

    private func isCloudflareRecoveryURL(_ url: URL) -> Bool {
        guard let requestHost = url.host()?.lowercased(),
              let siteHost = baseURL.host()?.lowercased() else {
            return false
        }
        return requestHost == siteHost
    }

    private func formBody(from fields: [String: String?]) -> Data? {
        var components = URLComponents()
        components.queryItems = fields.compactMap { key, value in
            guard let value else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        return components.percentEncodedQuery?.data(using: .utf8)
    }
}
