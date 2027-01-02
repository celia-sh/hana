import Foundation
import SwiftData

@Model
final class WatchHistoryRecord {
    @Attribute(.unique) var videoCode: String
    var title: String
    var coverURLString: String?
    var releaseDate: Date?
    var watchDate: Date
    var progress: TimeInterval
    var duration: TimeInterval?
    var watchedAt: Date?

    init(
        videoCode: String,
        title: String,
        coverURLString: String? = nil,
        releaseDate: Date? = nil,
        watchDate: Date = .now,
        progress: TimeInterval = 0,
        duration: TimeInterval? = nil,
        watchedAt: Date? = nil
    ) {
        self.videoCode = videoCode
        self.title = title
        self.coverURLString = coverURLString
        self.releaseDate = releaseDate
        self.watchDate = watchDate
        self.progress = progress
        self.duration = duration
        self.watchedAt = watchedAt
    }
}

extension WatchHistoryRecord {
    static let historyEntryRatio = 0.10
    static let watchedRatio = 0.80

    var playbackRatio: Double {
        guard let duration, duration > 0 else { return 0 }
        return min(max(progress / duration, 0), 1)
    }

    var isHistoryEligible: Bool {
        playbackRatio >= Self.historyEntryRatio
    }

    var isWatched: Bool {
        watchedAt != nil || playbackRatio >= Self.watchedRatio
    }
}

@Model
final class SearchHistoryRecord {
    @Attribute(.unique) var query: String
    var createdAt: Date

    init(query: String, createdAt: Date = .now) {
        self.query = query
        self.createdAt = createdAt
    }
}

@Model
final class AdvancedSearchHistoryRecord {
    @Attribute(.unique) var criteriaKey: String
    var summary: String
    var criteriaJSON: String
    var createdAt: Date

    init(criteria: SearchCriteria, createdAt: Date = .now) {
        let criteria = criteria.normalized()
        self.criteriaKey = criteria.historyKey
        self.summary = criteria.summary
        self.criteriaJSON = criteria.encodedJSONString() ?? "{}"
        self.createdAt = createdAt
    }

    var criteria: SearchCriteria {
        SearchCriteria.decoded(from: criteriaJSON) ?? .empty
    }
}

@Model
final class FavoriteVideoRecord {
    @Attribute(.unique) var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date

    init(
        videoCode: String,
        title: String,
        coverURLString: String? = nil,
        createdAt: Date = .now
    ) {
        self.videoCode = videoCode
        self.title = title
        self.coverURLString = coverURLString
        self.createdAt = createdAt
    }
}

@Model
final class WatchLaterRecord {
    @Attribute(.unique) var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date

    init(
        videoCode: String,
        title: String,
        coverURLString: String? = nil,
        createdAt: Date = .now
    ) {
        self.videoCode = videoCode
        self.title = title
        self.coverURLString = coverURLString
        self.createdAt = createdAt
    }
}

@Model
final class PlaylistRecord {
    @Attribute(.unique) var id: String
    var title: String
    var detail: String
    var coverURLString: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        title: String,
        detail: String = "",
        coverURLString: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.coverURLString = coverURLString
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
final class PlaylistItemRecord {
    @Attribute(.unique) var id: String
    var playlistID: String
    var videoCode: String
    var title: String
    var coverURLString: String?
    var createdAt: Date

    init(
        playlistID: String,
        videoCode: String,
        title: String,
        coverURLString: String? = nil,
        createdAt: Date = .now
    ) {
        self.playlistID = playlistID
        self.videoCode = videoCode
        self.title = title
        self.coverURLString = coverURLString
        self.createdAt = createdAt
        self.id = "\(playlistID)-\(videoCode)"
    }
}

/// A video in the download library. While `DownloadClient` has a task for it, the
/// transfer state (progress, pause, failure) lives in the task and
/// `DownloadItemState` combines the two for display; the record keeps what lasts:
/// the video, the group, and the finished file.
///
/// `progress`, `downloadedByteCount`/`expectedByteCount` before completion, and the
/// `background…` and `completionNotificationSentAt` fields were a copy of the task in
/// 1.2.1 and earlier. They are no longer written while a download runs and stay only
/// so existing stores open without a migration.
@Model
final class DownloadQueueRecord {
    @Attribute(.unique) var id: String
    var videoCode: String
    var title: String
    var coverURLString: String?
    var quality: String
    var mediaURLString: String
    var downloadGroupName: String = "默认分组"
    var createdAt: Date
    var status: String
    var localFileURLString: String?
    var errorMessage: String?
    var completedAt: Date?
    var progress: Double
    var retryCount: Int
    var backgroundSessionIdentifier: String?
    var backgroundTaskIdentifier: Int?
    var backgroundTaskStartedAt: Date?
    var backgroundTaskUpdatedAt: Date?
    var downloadedByteCount: Int64?
    var expectedByteCount: Int64?
    var completionNotificationSentAt: Date?

    init(
        videoCode: String,
        title: String,
        coverURLString: String?,
        quality: String,
        mediaURLString: String,
        createdAt: Date = .now,
        status: DownloadRecordStatus = .waiting
    ) {
        self.videoCode = videoCode
        self.title = title
        self.coverURLString = coverURLString
        self.quality = quality
        self.mediaURLString = mediaURLString
        self.downloadGroupName = defaultDownloadGroupName
        self.createdAt = createdAt
        self.status = status.rawValue
        self.localFileURLString = nil
        self.errorMessage = nil
        self.completedAt = nil
        self.progress = 0
        self.retryCount = 0
        self.backgroundSessionIdentifier = nil
        self.backgroundTaskIdentifier = nil
        self.backgroundTaskStartedAt = nil
        self.backgroundTaskUpdatedAt = nil
        self.downloadedByteCount = nil
        self.expectedByteCount = nil
        self.completionNotificationSentAt = nil
        self.id = "\(videoCode)-\(quality)-\(mediaURLString)"
    }
}

/// The group downloads land in. The name is what 1.2.1 and earlier stored in SwiftData
/// and backups, so it stays as the identifier; show `downloadGroupTitle(_:)`.
let defaultDownloadGroupName = "默认分组"

/// The name to show for a stored download group name.
func downloadGroupTitle(_ name: String) -> String {
    name == defaultDownloadGroupName ? String(localized: "默认分组") : name
}

/// The status of a download record. The raw values are the strings 1.2.1 and earlier
/// stored in SwiftData and backups, so they stay as identifiers; show `title`.
nonisolated enum DownloadRecordStatus: String, CaseIterable, Sendable {
    case waiting = "等待下载"
    case downloading = "下载中"
    case paused = "已暂停"
    case completed = "已完成"
    /// Failed in a way that can resume: the network dropped or the system ended the task.
    case interrupted = "暂时失败"
    case failed = "下载失败"
    case cancelled = "已取消"
    case needsVerification = "需要 Cloudflare 验证"

    init(storedValue: String) {
        // Builds before #14 stored "重试中" for a running retry.
        self = Self(rawValue: storedValue) ?? (storedValue == "重试中" ? .downloading : .waiting)
    }

    var title: String {
        switch self {
        case .waiting: String(localized: "等待下载")
        case .downloading: String(localized: "下载中")
        case .paused: String(localized: "已暂停")
        case .completed: String(localized: "已完成")
        case .interrupted: String(localized: "暂时失败")
        case .failed: String(localized: "下载失败")
        case .cancelled: String(localized: "已取消")
        case .needsVerification: String(localized: "需要 Cloudflare 验证")
        }
    }

    var systemImage: String {
        switch self {
        case .completed: "checkmark.circle"
        case .downloading: "arrow.down.circle"
        case .paused: "pause.circle"
        case .interrupted: "wifi.exclamationmark"
        case .failed: "exclamationmark.triangle"
        case .cancelled: "xmark.circle"
        case .waiting, .needsVerification: "clock"
        }
    }
}

extension DownloadQueueRecord {
    var downloadStatus: DownloadRecordStatus {
        get { DownloadRecordStatus(storedValue: status) }
        set { status = newValue.rawValue }
    }
}

@Model
final class DownloadGroupRecord {
    @Attribute(.unique) var name: String
    var createdAt: Date

    init(name: String, createdAt: Date = .now) {
        self.name = name
        self.createdAt = createdAt
    }
}
