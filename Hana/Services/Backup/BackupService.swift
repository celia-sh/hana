import Foundation
import SwiftData

nonisolated struct BackupImportSummary: Equatable, Sendable {
    var added = 0
    var updated = 0
    var skipped = 0
    var failed = 0
    var settingsRestored = false

    var message: String {
        let records = String(localized: "新增 \(added)，更新 \(updated)，跳过 \(skipped)，失败 \(failed)")
        return settingsRestored ? String(localized: "\(records)，设置已恢复") : records
    }
}

@MainActor
enum BackupService {
    static let restoredDownloadMediaURL = "file://hana-backup/refresh-required"
    static let restoredDownloadMessage = String(localized: "请打开视频详情重新加入下载队列，以获取当前下载地址。")

    static func makeArchive(
        modelContext: ModelContext,
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        exportedAt: Date = .now
    ) throws -> BackupArchive {
        let archive = BackupArchive(
            schemaVersion: BackupArchive.currentSchemaVersion,
            exportedAt: exportedAt,
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                ?? "unknown",
            buildNumber: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            settings: makeSettings(defaults: defaults),
            watchHistory: try modelContext.fetch(FetchDescriptor<WatchHistoryRecord>())
                .map(BackupWatchHistory.init)
                .sorted { $0.videoCode < $1.videoCode },
            searchHistory: try modelContext.fetch(FetchDescriptor<SearchHistoryRecord>())
                .map(BackupSearchHistory.init)
                .sorted { $0.query < $1.query },
            advancedSearchHistory: try modelContext.fetch(FetchDescriptor<AdvancedSearchHistoryRecord>())
                .map(BackupAdvancedSearchHistory.init)
                .sorted { $0.criteriaKey < $1.criteriaKey },
            favorites: try modelContext.fetch(FetchDescriptor<FavoriteVideoRecord>())
                .map(BackupFavorite.init)
                .sorted { $0.videoCode < $1.videoCode },
            watchLater: try modelContext.fetch(FetchDescriptor<WatchLaterRecord>())
                .map(BackupWatchLater.init)
                .sorted { $0.videoCode < $1.videoCode },
            playlists: try modelContext.fetch(FetchDescriptor<PlaylistRecord>())
                .map(BackupPlaylist.init)
                .sorted { $0.id < $1.id },
            playlistItems: try modelContext.fetch(FetchDescriptor<PlaylistItemRecord>())
                .map(BackupPlaylistItem.init)
                .sorted { $0.identity < $1.identity },
            downloadQueue: try modelContext.fetch(FetchDescriptor<DownloadQueueRecord>())
                .map(BackupDownload.init)
                .sorted { $0.identity < $1.identity },
            downloadGroups: try modelContext.fetch(FetchDescriptor<DownloadGroupRecord>())
                .map(BackupDownloadGroup.init)
                .sorted { $0.name < $1.name },
            hKeyframes: try modelContext.fetch(FetchDescriptor<HKeyframeRecord>())
                .map(BackupHKeyframe.init)
                .sorted { $0.videoCode < $1.videoCode }
        )
        return try archive.validated()
    }

    static func importArchive(
        _ unvalidatedArchive: BackupArchive,
        modelContext: ModelContext,
        defaults: UserDefaults = .standard,
        beforeTransactionCompletion: () throws -> Void = {}
    ) throws -> BackupImportSummary {
        let archive = try unvalidatedArchive.validated()
        let disciplineModeData = try archive.settings.disciplineModeConfiguration.map {
            try JSONEncoder().encode($0)
        }
        if modelContext.hasChanges {
            try modelContext.save()
        }

        var watchHistoryByID = try dictionary(
            modelContext.fetch(FetchDescriptor<WatchHistoryRecord>()),
            identity: \WatchHistoryRecord.videoCode
        )
        var searchHistoryByID = try dictionary(
            modelContext.fetch(FetchDescriptor<SearchHistoryRecord>()),
            identity: \SearchHistoryRecord.query
        )
        var advancedSearchHistoryByID = try dictionary(
            modelContext.fetch(FetchDescriptor<AdvancedSearchHistoryRecord>()),
            identity: \AdvancedSearchHistoryRecord.criteriaKey
        )
        var favoritesByID = try dictionary(
            modelContext.fetch(FetchDescriptor<FavoriteVideoRecord>()),
            identity: \FavoriteVideoRecord.videoCode
        )
        var watchLaterByID = try dictionary(
            modelContext.fetch(FetchDescriptor<WatchLaterRecord>()),
            identity: \WatchLaterRecord.videoCode
        )
        var playlistsByID = try dictionary(
            modelContext.fetch(FetchDescriptor<PlaylistRecord>()),
            identity: \PlaylistRecord.id
        )
        var playlistItemsByID = try dictionary(
            modelContext.fetch(FetchDescriptor<PlaylistItemRecord>()),
            identity: \PlaylistItemRecord.id
        )
        var downloadGroupsByID = try dictionary(
            modelContext.fetch(FetchDescriptor<DownloadGroupRecord>()),
            identity: \DownloadGroupRecord.name
        )
        var hKeyframesByID = try dictionary(
            modelContext.fetch(FetchDescriptor<HKeyframeRecord>()),
            identity: \HKeyframeRecord.videoCode
        )
        let existingDownloads = try modelContext.fetch(FetchDescriptor<DownloadQueueRecord>())
        var downloadsByID: [String: DownloadQueueRecord] = [:]
        for record in existingDownloads {
            let identity = downloadIdentity(videoCode: record.videoCode, quality: record.quality)
            guard downloadsByID.updateValue(record, forKey: identity) == nil else {
                throw BackupError.duplicateRecord(String(localized: "本机下载数据 \(record.videoCode) \(record.quality)"))
            }
        }

        let archiveGroupNames = Set(archive.downloadGroups.map(\.name))
        let existingGroupNames = Set(downloadGroupsByID.keys)
        let availableGroupNames = archiveGroupNames.union(existingGroupNames)
        let advancedSearchSummaries = Set(archive.advancedSearchHistory.map(\.summary))
        var summary = BackupImportSummary()

        do {
            try modelContext.transaction {
                for item in archive.watchHistory {
                    if let existing = watchHistoryByID[item.videoCode] {
                        guard item.watchDate > existing.watchDate else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        watchHistoryByID[item.videoCode] = record
                        summary.added += 1
                    }
                }

                for item in archive.searchHistory {
                    let shouldCountInSummary = !advancedSearchSummaries.contains(item.query)
                    if let existing = searchHistoryByID[item.query] {
                        guard item.createdAt > existing.createdAt else {
                            if shouldCountInSummary {
                                summary.skipped += 1
                            }
                            continue
                        }
                        item.apply(to: existing)
                        if shouldCountInSummary {
                            summary.updated += 1
                        }
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        searchHistoryByID[item.query] = record
                        if shouldCountInSummary {
                            summary.added += 1
                        }
                    }
                }

                for item in archive.advancedSearchHistory {
                    if let existing = advancedSearchHistoryByID[item.criteriaKey] {
                        guard item.createdAt > existing.createdAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = try item.makeRecord()
                        modelContext.insert(record)
                        advancedSearchHistoryByID[item.criteriaKey] = record
                        summary.added += 1
                    }
                }

                for item in archive.favorites {
                    if let existing = favoritesByID[item.videoCode] {
                        guard item.createdAt > existing.createdAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        favoritesByID[item.videoCode] = record
                        summary.added += 1
                    }
                }

                for item in archive.watchLater {
                    if let existing = watchLaterByID[item.videoCode] {
                        guard item.createdAt > existing.createdAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        watchLaterByID[item.videoCode] = record
                        summary.added += 1
                    }
                }

                for item in archive.playlists {
                    if let existing = playlistsByID[item.id] {
                        guard item.updatedAt > existing.updatedAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        playlistsByID[item.id] = record
                        summary.added += 1
                    }
                }

                for item in archive.playlistItems {
                    if let existing = playlistItemsByID[item.identity] {
                        guard item.createdAt > existing.createdAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        playlistItemsByID[item.identity] = record
                        summary.added += 1
                    }
                }

                for item in archive.downloadGroups {
                    if downloadGroupsByID[item.name] != nil {
                        summary.skipped += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        downloadGroupsByID[item.name] = record
                        summary.added += 1
                    }
                }

                for item in archive.downloadQueue {
                    if downloadsByID[item.identity] != nil {
                        summary.skipped += 1
                    } else {
                        let record = item.makeRecord(
                            groupName: availableGroupNames.contains(item.downloadGroupName)
                                ? item.downloadGroupName
                                : defaultDownloadGroupName
                        )
                        modelContext.insert(record)
                        downloadsByID[item.identity] = record
                        summary.added += 1
                    }
                }

                for item in archive.hKeyframes {
                    if let existing = hKeyframesByID[item.videoCode] {
                        guard item.updatedAt > existing.updatedAt else {
                            summary.skipped += 1
                            continue
                        }
                        item.apply(to: existing)
                        summary.updated += 1
                    } else {
                        let record = item.makeRecord()
                        modelContext.insert(record)
                        hKeyframesByID[item.videoCode] = record
                        summary.added += 1
                    }
                }

                try beforeTransactionCompletion()
            }
        } catch {
            modelContext.rollback()
            throw error
        }

        applySettings(archive.settings, disciplineModeData: disciplineModeData, defaults: defaults)
        summary.settingsRestored = true
        return summary
    }

    private static func makeSettings(defaults: UserDefaults) -> BackupSettings {
        let disciplineModeConfiguration = defaults.data(
            forKey: SettingsKey.disciplineModeConfiguration
        )
        .flatMap { try? JSONDecoder().decode(DisciplineModeConfiguration.self, from: $0) }

        return BackupSettings(
            siteBaseURL: SiteBaseURL.normalized(
                string(defaults, SettingsKey.siteBaseURL, SiteBaseURL.defaultValue))
                ?? SiteBaseURL.defaultValue,
            appearanceMode: string(
                defaults, SettingsKey.appearanceMode, AppearanceMode.system.rawValue),
            themeColor: string(defaults, SettingsKey.themeColor, ThemeColor.defaultValue),
            demoModeEnabled: bool(defaults, SettingsKey.demoModeEnabled, false),
            defaultVideoQuality: string(
                defaults, SettingsKey.defaultVideoQuality,
                VideoQualityPreference.defaultValue.rawValue),
            allowResumePlayback: bool(defaults, SettingsKey.allowResumePlayback, true),
            showPlayedIndicator: bool(defaults, SettingsKey.showPlayedIndicator, false),
            videoLanguage: VideoLanguagePreference.normalizedRawValue(
                string(defaults, SettingsKey.videoLanguage, VideoLanguagePreference.zhHans.rawValue)
            ),
            pictureInPictureEnabled: bool(defaults, SettingsKey.pictureInPictureEnabled, true),
            loopPlaybackEnabled: bool(defaults, SettingsKey.loopPlaybackEnabled, false),
            playerLongPressRate: double(
                defaults, SettingsKey.playerLongPressRate, PlaybackSpeedCatalog.defaultLongPressRate
            ),
            hKeyframesEnabled: bool(defaults, SettingsKey.hKeyframesEnabled, true),
            hKeyframeCountdownSeconds: integer(defaults, SettingsKey.hKeyframeCountdownSeconds, 10),
            hKeyframeShowPrompt: bool(defaults, SettingsKey.hKeyframeShowPrompt, true),
            sharedHKeyframesEnabled: bool(defaults, SettingsKey.sharedHKeyframesEnabled, true),
            sharedHKeyframesPreferred: bool(defaults, SettingsKey.sharedHKeyframesPreferred, false),
            defaultDownloadQuality: string(
                defaults, SettingsKey.defaultDownloadQuality,
                VideoQualityPreference.defaultValue.rawValue),
            downloadConcurrency: integer(defaults, SettingsKey.downloadConcurrency, 2),
            warnBeforeMobileDataDownload: bool(
                defaults, SettingsKey.warnBeforeMobileDataDownload, true),
            autoCheckForUpdates: bool(defaults, SettingsKey.autoCheckForUpdates, true),
            updateLinkDestination: string(
                defaults, SettingsKey.updateLinkDestination, UpdateLinkDestination.defaultValue),
            disciplineModeConfiguration: disciplineModeConfiguration
        )
    }

    private static func applySettings(
        _ settings: BackupSettings,
        disciplineModeData: Data?,
        defaults: UserDefaults
    ) {
        defaults.set(settings.siteBaseURL, forKey: SettingsKey.siteBaseURL)
        defaults.set(settings.appearanceMode, forKey: SettingsKey.appearanceMode)
        defaults.set(settings.themeColor, forKey: SettingsKey.themeColor)
        defaults.set(settings.demoModeEnabled, forKey: SettingsKey.demoModeEnabled)
        defaults.set(settings.defaultVideoQuality, forKey: SettingsKey.defaultVideoQuality)
        defaults.set(settings.allowResumePlayback, forKey: SettingsKey.allowResumePlayback)
        defaults.set(settings.showPlayedIndicator, forKey: SettingsKey.showPlayedIndicator)
        defaults.set(settings.videoLanguage, forKey: SettingsKey.videoLanguage)
        defaults.set(settings.pictureInPictureEnabled, forKey: SettingsKey.pictureInPictureEnabled)
        defaults.set(settings.loopPlaybackEnabled, forKey: SettingsKey.loopPlaybackEnabled)
        defaults.set(settings.playerLongPressRate, forKey: SettingsKey.playerLongPressRate)
        defaults.set(settings.hKeyframesEnabled, forKey: SettingsKey.hKeyframesEnabled)
        defaults.set(
            settings.hKeyframeCountdownSeconds, forKey: SettingsKey.hKeyframeCountdownSeconds)
        defaults.set(settings.hKeyframeShowPrompt, forKey: SettingsKey.hKeyframeShowPrompt)
        defaults.set(settings.sharedHKeyframesEnabled, forKey: SettingsKey.sharedHKeyframesEnabled)
        defaults.set(
            settings.sharedHKeyframesPreferred, forKey: SettingsKey.sharedHKeyframesPreferred)
        defaults.set(settings.defaultDownloadQuality, forKey: SettingsKey.defaultDownloadQuality)
        defaults.set(settings.downloadConcurrency, forKey: SettingsKey.downloadConcurrency)
        defaults.set(
            settings.warnBeforeMobileDataDownload, forKey: SettingsKey.warnBeforeMobileDataDownload)
        defaults.set(settings.autoCheckForUpdates, forKey: SettingsKey.autoCheckForUpdates)
        defaults.set(settings.updateLinkDestination, forKey: SettingsKey.updateLinkDestination)
        if let disciplineModeData {
            defaults.set(disciplineModeData, forKey: SettingsKey.disciplineModeConfiguration)
        } else {
            defaults.removeObject(forKey: SettingsKey.disciplineModeConfiguration)
        }
    }

    private static func dictionary<Model>(
        _ models: [Model],
        identity: KeyPath<Model, String>
    ) throws -> [String: Model] {
        var result: [String: Model] = [:]
        for model in models {
            let key = model[keyPath: identity]
            guard result.updateValue(model, forKey: key) == nil else {
                throw BackupError.duplicateRecord(String(localized: "本机数据 \(key)"))
            }
        }
        return result
    }

    private static func downloadIdentity(videoCode: String, quality: String) -> String {
        "\(videoCode)\u{1F}\(quality)"
    }

    private static func string(_ defaults: UserDefaults, _ key: String, _ fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    private static func bool(_ defaults: UserDefaults, _ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private static func integer(_ defaults: UserDefaults, _ key: String, _ fallback: Int) -> Int {
        defaults.object(forKey: key) as? Int ?? fallback
    }

    private static func double(_ defaults: UserDefaults, _ key: String, _ fallback: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? fallback
    }
}

extension BackupWatchHistory {
    fileprivate init(_ record: WatchHistoryRecord) {
        self.init(
            videoCode: record.videoCode,
            title: record.title,
            coverURLString: record.coverURLString,
            releaseDate: record.releaseDate,
            watchDate: record.watchDate,
            progress: record.progress,
            duration: record.duration,
            watchedAt: record.watchedAt
        )
    }

    fileprivate func makeRecord() -> WatchHistoryRecord {
        WatchHistoryRecord(
            videoCode: videoCode,
            title: title,
            coverURLString: coverURLString,
            releaseDate: releaseDate,
            watchDate: watchDate,
            progress: progress,
            duration: duration,
            watchedAt: watchedAt
        )
    }

    fileprivate func apply(to record: WatchHistoryRecord) {
        record.title = title
        record.coverURLString = coverURLString
        record.releaseDate = releaseDate
        record.watchDate = watchDate
        record.progress = progress
        record.duration = duration
        record.watchedAt = watchedAt
    }
}

extension BackupSearchHistory {
    fileprivate init(_ record: SearchHistoryRecord) {
        self.init(query: record.query, createdAt: record.createdAt)
    }

    fileprivate func makeRecord() -> SearchHistoryRecord {
        SearchHistoryRecord(query: query, createdAt: createdAt)
    }

    fileprivate func apply(to record: SearchHistoryRecord) {
        record.createdAt = createdAt
    }
}

extension BackupAdvancedSearchHistory {
    fileprivate init(_ record: AdvancedSearchHistoryRecord) {
        self.init(
            criteriaKey: record.criteriaKey,
            summary: record.summary,
            criteriaJSON: record.criteriaJSON,
            createdAt: record.createdAt
        )
    }

    fileprivate func makeRecord() throws -> AdvancedSearchHistoryRecord {
        guard let criteria = SearchCriteria.decoded(from: criteriaJSON) else {
            throw BackupError.invalidField(String(localized: "高级搜索条件"))
        }
        let record = AdvancedSearchHistoryRecord(criteria: criteria, createdAt: createdAt)
        apply(to: record)
        return record
    }

    fileprivate func apply(to record: AdvancedSearchHistoryRecord) {
        record.criteriaKey = criteriaKey
        record.summary = summary
        record.criteriaJSON = criteriaJSON
        record.createdAt = createdAt
    }
}

extension BackupFavorite {
    fileprivate init(_ record: FavoriteVideoRecord) {
        self.init(
            videoCode: record.videoCode,
            title: record.title,
            coverURLString: record.coverURLString,
            createdAt: record.createdAt
        )
    }

    fileprivate func makeRecord() -> FavoriteVideoRecord {
        FavoriteVideoRecord(
            videoCode: videoCode,
            title: title,
            coverURLString: coverURLString,
            createdAt: createdAt
        )
    }

    fileprivate func apply(to record: FavoriteVideoRecord) {
        record.title = title
        record.coverURLString = coverURLString
        record.createdAt = createdAt
    }
}

extension BackupWatchLater {
    fileprivate init(_ record: WatchLaterRecord) {
        self.init(
            videoCode: record.videoCode,
            title: record.title,
            coverURLString: record.coverURLString,
            createdAt: record.createdAt
        )
    }

    fileprivate func makeRecord() -> WatchLaterRecord {
        WatchLaterRecord(
            videoCode: videoCode,
            title: title,
            coverURLString: coverURLString,
            createdAt: createdAt
        )
    }

    fileprivate func apply(to record: WatchLaterRecord) {
        record.title = title
        record.coverURLString = coverURLString
        record.createdAt = createdAt
    }
}

extension BackupPlaylist {
    fileprivate init(_ record: PlaylistRecord) {
        self.init(
            id: record.id,
            title: record.title,
            detail: record.detail,
            coverURLString: record.coverURLString,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt
        )
    }

    fileprivate func makeRecord() -> PlaylistRecord {
        PlaylistRecord(
            id: id,
            title: title,
            detail: detail,
            coverURLString: coverURLString,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    fileprivate func apply(to record: PlaylistRecord) {
        record.title = title
        record.detail = detail
        record.coverURLString = coverURLString
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }
}

extension BackupPlaylistItem {
    fileprivate init(_ record: PlaylistItemRecord) {
        self.init(
            playlistID: record.playlistID,
            videoCode: record.videoCode,
            title: record.title,
            coverURLString: record.coverURLString,
            createdAt: record.createdAt
        )
    }

    fileprivate func makeRecord() -> PlaylistItemRecord {
        PlaylistItemRecord(
            playlistID: playlistID,
            videoCode: videoCode,
            title: title,
            coverURLString: coverURLString,
            createdAt: createdAt
        )
    }

    fileprivate func apply(to record: PlaylistItemRecord) {
        record.playlistID = playlistID
        record.videoCode = videoCode
        record.id = identity
        record.title = title
        record.coverURLString = coverURLString
        record.createdAt = createdAt
    }
}

extension BackupDownload {
    fileprivate init(_ record: DownloadQueueRecord) {
        self.init(
            videoCode: record.videoCode,
            title: record.title,
            coverURLString: record.coverURLString,
            quality: record.quality,
            downloadGroupName: record.downloadGroupName,
            createdAt: record.createdAt
        )
    }

    fileprivate func makeRecord(groupName: String) -> DownloadQueueRecord {
        let record = DownloadQueueRecord(
            videoCode: videoCode,
            title: title,
            coverURLString: coverURLString,
            quality: quality,
            mediaURLString: BackupService.restoredDownloadMediaURL,
            createdAt: createdAt,
            status: .waiting
        )
        record.downloadGroupName = groupName
        record.errorMessage = BackupService.restoredDownloadMessage
        return record
    }
}

extension BackupDownloadGroup {
    fileprivate init(_ record: DownloadGroupRecord) {
        self.init(name: record.name, createdAt: record.createdAt)
    }

    fileprivate func makeRecord() -> DownloadGroupRecord {
        DownloadGroupRecord(name: name, createdAt: createdAt)
    }
}

extension BackupHKeyframe {
    fileprivate init(_ record: HKeyframeRecord) {
        self.init(
            videoCode: record.videoCode,
            title: record.title,
            groupTitle: record.groupTitle,
            episode: record.episode,
            author: record.author,
            keyframes: record.keyframes,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt
        )
    }

    fileprivate func makeRecord() -> HKeyframeRecord {
        HKeyframeRecord(
            videoCode: videoCode,
            title: title,
            groupTitle: groupTitle,
            episode: episode,
            author: author,
            keyframes: keyframes,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    fileprivate func apply(to record: HKeyframeRecord) {
        record.title = title
        record.groupTitle = groupTitle
        record.episode = episode
        record.author = author
        record.keyframes = keyframes
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }
}
