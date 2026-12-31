import Foundation

nonisolated struct BackupArchive: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var appVersion: String
    var buildNumber: String
    var settings: BackupSettings
    var watchHistory: [BackupWatchHistory]
    var searchHistory: [BackupSearchHistory]
    var advancedSearchHistory: [BackupAdvancedSearchHistory]
    var favorites: [BackupFavorite]
    var watchLater: [BackupWatchLater]
    var playlists: [BackupPlaylist]
    var playlistItems: [BackupPlaylistItem]
    var downloadQueue: [BackupDownload]
    var downloadGroups: [BackupDownloadGroup]
    var hKeyframes: [BackupHKeyframe]

    static func encode(_ archive: BackupArchive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(iso8601String(from: date))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(archive)
    }

    static func decode(_ data: Data) throws -> BackupArchive {
        do {
            let header = try JSONDecoder().decode(BackupHeader.self, from: data)
            guard header.schemaVersion == currentSchemaVersion else {
                throw BackupError.unsupportedSchemaVersion(header.schemaVersion)
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                let value = try container.decode(String.self)
                guard let date = date(fromISO8601: value) else {
                    throw DecodingError.dataCorruptedError(
                        in: container,
                        debugDescription: "Invalid ISO 8601 date: \(value)"
                    )
                }
                return date
            }
            return try decoder.decode(BackupArchive.self, from: data)
        } catch let error as BackupError {
            throw error
        } catch {
            throw BackupError.invalidArchive(error.localizedDescription)
        }
    }

    private static func iso8601String(from date: Date) -> String {
        let interval = date.timeIntervalSince1970
        var wholeSeconds = floor(interval)
        var nanoseconds = Int(((interval - wholeSeconds) * 1_000_000_000).rounded())
        if nanoseconds == 1_000_000_000 {
            wholeSeconds += 1
            nanoseconds = 0
        }

        let base = iso8601Formatter().string(
            from: Date(timeIntervalSince1970: wholeSeconds)
        )
        return "\(base.dropLast()).\(String(format: "%09d", nanoseconds))Z"
    }

    private static func date(fromISO8601 value: String) -> Date? {
        let formatter = iso8601Formatter()
        guard let separator = value.lastIndex(of: ".") else {
            return formatter.date(from: value)
        }

        let fractionStart = value.index(after: separator)
        guard
            let zoneStart = value[fractionStart...].firstIndex(where: {
                "Z+-".contains($0)
            })
        else {
            return nil
        }
        let fractionText = value[fractionStart..<zoneStart]
        guard !fractionText.isEmpty,
              fractionText.allSatisfy(\.isNumber),
              let fraction = Double("0.\(fractionText)") else {
            return nil
        }

        let wholeSecondsText = String(value[..<separator]) + String(value[zoneStart...])
        guard let wholeSecondsDate = formatter.date(from: wholeSecondsText) else {
            return nil
        }
        return wholeSecondsDate.addingTimeInterval(fraction)
    }

    private static func iso8601Formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }
}

nonisolated private struct BackupHeader: Decodable {
    let schemaVersion: Int
}

nonisolated struct BackupSettings: Codable, Equatable, Sendable {
    var siteBaseURL: String
    var appearanceMode: String
    var themeColor: String
    var demoModeEnabled: Bool
    var defaultVideoQuality: String
    var allowResumePlayback: Bool
    var showPlayedIndicator: Bool
    var videoLanguage: String
    var pictureInPictureEnabled: Bool
    var loopPlaybackEnabled: Bool
    var playerLongPressRate: Double
    var hKeyframesEnabled: Bool
    var hKeyframeCountdownSeconds: Int
    var hKeyframeShowPrompt: Bool
    var sharedHKeyframesEnabled: Bool
    var sharedHKeyframesPreferred: Bool
    var defaultDownloadQuality: String
    var downloadConcurrency: Int
    var warnBeforeMobileDataDownload: Bool
    var autoCheckForUpdates: Bool
    var updateLinkDestination: String
    var disciplineModeConfiguration: DisciplineModeConfiguration?
}

nonisolated struct BackupWatchHistory: Codable, Equatable, Sendable {
    var videoCode: String
    var title: String
    var coverURLString: String?
    var releaseDate: Date?
    var watchDate: Date
    var progress: TimeInterval
    var duration: TimeInterval?
    var watchedAt: Date?
}

nonisolated struct BackupSearchHistory: Codable, Equatable, Sendable {
    var query: String
    var createdAt: Date
}

nonisolated struct BackupAdvancedSearchHistory: Codable, Equatable, Sendable {
    var criteriaKey: String
    var summary: String
    var criteriaJSON: String
    var createdAt: Date
}

nonisolated struct BackupFavorite: Codable, Equatable, Sendable {
    var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date
}

nonisolated struct BackupWatchLater: Codable, Equatable, Sendable {
    var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date
}

nonisolated struct BackupPlaylist: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var detail: String
    var coverURLString: String?
    var createdAt: Date
    var updatedAt: Date
}

nonisolated struct BackupPlaylistItem: Codable, Equatable, Sendable {
    var playlistID: String
    var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date

    var identity: String {
        "\(playlistID)-\(videoCode)"
    }
}

nonisolated struct BackupDownload: Codable, Equatable, Sendable {
    var videoCode: String
    var title: String
    var coverURLString: String?
    var quality: String
    var downloadGroupName: String
    var createdAt: Date

    var identity: String {
        "\(videoCode)\u{1F}\(quality)"
    }
}

nonisolated struct BackupDownloadGroup: Codable, Equatable, Sendable {
    var name: String
    var createdAt: Date
}

nonisolated struct BackupHKeyframe: Codable, Equatable, Sendable {
    var videoCode: String
    var title: String
    var groupTitle: String?
    var episode: Int
    var author: String?
    var keyframes: [HKeyframeEntry]
    var createdAt: Date
    var updatedAt: Date
}

enum BackupError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int)
    case invalidArchive(String)
    case invalidField(String)
    case duplicateRecord(String)
    case invalidReference(String)
    case missingFileData
    case activeDownloads

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            "不支持备份版本 \(version)，请更新 Hana 后重试。"
        case .invalidArchive(let detail):
            "备份文件无法解析：\(detail)"
        case .invalidField(let field):
            "备份中的 \(field) 无效。"
        case .duplicateRecord(let record):
            "备份中存在重复记录：\(record)。"
        case .invalidReference(let reference):
            "备份中的引用无效：\(reference)。"
        case .missingFileData:
            "备份文件没有可读取的数据。"
        case .activeDownloads:
            "有下载正在进行，请完成或取消后再恢复备份。"
        }
    }
}

extension BackupArchive {
    @MainActor
    func validated() throws -> BackupArchive {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw BackupError.unsupportedSchemaVersion(schemaVersion)
        }

        var archive = self
        archive.settings = try settings.validated()

        guard !appVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackupError.invalidField("应用版本")
        }
        guard !buildNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackupError.invalidField("构建号")
        }

        try validateUnique(watchHistory, label: "观看历史", identity: \BackupWatchHistory.videoCode)
        try validateUnique(searchHistory, label: "搜索历史", identity: \BackupSearchHistory.query)
        try validateUnique(
            advancedSearchHistory, label: "高级搜索历史", identity: \BackupAdvancedSearchHistory.criteriaKey
        )
        try validateUnique(favorites, label: "收藏", identity: \BackupFavorite.videoCode)
        try validateUnique(watchLater, label: "稍后观看", identity: \BackupWatchLater.videoCode)
        try validateUnique(playlists, label: "播放清单", identity: \BackupPlaylist.id)
        try validateUnique(playlistItems, label: "播放清单项目", identity: \BackupPlaylistItem.identity)
        try validateUnique(downloadQueue, label: "下载记录", identity: \BackupDownload.identity)
        try validateUnique(downloadGroups, label: "下载分组", identity: \BackupDownloadGroup.name)
        try validateUnique(hKeyframes, label: "HKeyframes", identity: \BackupHKeyframe.videoCode)

        for record in watchHistory {
            try validateRequired(record.videoCode, field: "观看历史视频编号")
            try validateRequired(record.title, field: "观看历史标题")
            guard record.progress.isFinite, record.progress >= 0 else {
                throw BackupError.invalidField("观看进度")
            }
            if let duration = record.duration, !duration.isFinite || duration < 0 {
                throw BackupError.invalidField("视频时长")
            }
        }

        for record in searchHistory {
            try validateRequired(record.query, field: "搜索词")
        }

        for record in advancedSearchHistory {
            try validateRequired(record.criteriaKey, field: "高级搜索身份")
            guard let criteria = SearchCriteria.decoded(from: record.criteriaJSON),
                criteria.historyKey == record.criteriaKey
            else {
                throw BackupError.invalidField("高级搜索条件")
            }
        }

        for record in favorites {
            try validateRequired(record.videoCode, field: "收藏视频编号")
            try validateRequired(record.title, field: "收藏标题")
        }
        for record in watchLater {
            try validateRequired(record.videoCode, field: "稍后观看视频编号")
            try validateRequired(record.title, field: "稍后观看标题")
        }
        for record in playlists {
            try validateRequired(record.id, field: "播放清单身份")
            try validateRequired(record.title, field: "播放清单标题")
        }

        let playlistIDs = Set(playlists.map(\.id))
        for item in playlistItems {
            try validateRequired(item.playlistID, field: "播放清单引用")
            try validateRequired(item.videoCode, field: "播放清单视频编号")
            try validateRequired(item.title, field: "播放清单项目标题")
            guard playlistIDs.contains(item.playlistID) else {
                throw BackupError.invalidReference("播放清单 \(item.playlistID)")
            }
        }

        for record in downloadQueue {
            try validateRequired(record.videoCode, field: "下载视频编号")
            try validateRequired(record.title, field: "下载标题")
            try validateRequired(record.quality, field: "下载清晰度")
        }
        for group in downloadGroups {
            try validateRequired(group.name, field: "下载分组名称")
        }

        for record in hKeyframes {
            try validateRequired(record.videoCode, field: "HKeyframe 视频编号")
            try validateRequired(record.title, field: "HKeyframe 标题")
            guard record.episode >= 0 else {
                throw BackupError.invalidField("HKeyframe 集数")
            }
            var keyframeIDs = Set<String>()
            for keyframe in record.keyframes {
                guard keyframe.positionMilliseconds >= 0 else {
                    throw BackupError.invalidField("HKeyframe 时间")
                }
                guard keyframeIDs.insert(keyframe.id).inserted else {
                    throw BackupError.duplicateRecord("\(record.videoCode) 的 HKeyframe")
                }
            }
        }

        return archive
    }

    @MainActor
    private func validateUnique<Item>(
        _ items: [Item],
        label: String,
        identity: KeyPath<Item, String>
    ) throws {
        var identities = Set<String>()
        for item in items {
            let value = item[keyPath: identity]
            guard identities.insert(value).inserted else {
                throw BackupError.duplicateRecord("\(label) \(value)")
            }
        }
    }

    @MainActor
    private func validateRequired(_ value: String, field: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackupError.invalidField(field)
        }
    }
}

extension BackupSettings {
    @MainActor
    fileprivate func validated() throws -> BackupSettings {
        var settings = self

        guard let normalizedURL = SiteBaseURL.normalized(siteBaseURL) else {
            throw BackupError.invalidField("站点地址")
        }
        settings.siteBaseURL = normalizedURL

        guard AppearanceMode(rawValue: appearanceMode) != nil else {
            throw BackupError.invalidField("外观模式")
        }
        guard ThemeColor(rawValue: themeColor) != nil else {
            throw BackupError.invalidField("主题色")
        }
        guard VideoQualityPreference(rawValue: defaultVideoQuality) != nil else {
            throw BackupError.invalidField("默认播放清晰度")
        }
        settings.videoLanguage = VideoLanguagePreference.normalizedRawValue(videoLanguage)
        guard VideoLanguagePreference(rawValue: settings.videoLanguage) != nil else {
            throw BackupError.invalidField("字幕语言")
        }
        guard playerLongPressRate.isFinite, playerLongPressRate > 1, playerLongPressRate <= 4 else {
            throw BackupError.invalidField("长按倍速")
        }
        settings.playerLongPressRate = PlaybackSpeedCatalog.normalizedLongPressRate(
            playerLongPressRate)
        guard (5...30).contains(hKeyframeCountdownSeconds), hKeyframeCountdownSeconds.isMultiple(of: 5)
        else {
            throw BackupError.invalidField("HKeyframe 倒计时")
        }
        guard VideoQualityPreference(rawValue: defaultDownloadQuality) != nil else {
            throw BackupError.invalidField("默认下载清晰度")
        }
        guard (1...5).contains(downloadConcurrency) else {
            throw BackupError.invalidField("下载并发数")
        }
        guard UpdateLinkDestination(rawValue: updateLinkDestination) != nil else {
            throw BackupError.invalidField("更新链接目标")
        }
        if let configuration = disciplineModeConfiguration {
            try configuration.validateForBackup()
        }
        return settings
    }
}

extension DisciplineModeConfiguration {
    fileprivate func validateForBackup() throws {
        switch mode {
        case .single:
            break
        case .recurring(let configuration):
            guard configuration.isValid else {
                throw BackupError.invalidField("Discipline Mode 循环配置")
            }
        case .weekly(let configuration):
            guard configuration.isValid else {
                throw BackupError.invalidField("Discipline Mode 每周配置")
            }
        }
    }
}
