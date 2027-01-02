import Foundation
import Observation

nonisolated struct DownloadRequest: Codable, Sendable {
    let id: String
    let videoCode: String
    let title: String
    let coverURLString: String?
    let quality: String
    let mediaURL: URL
}

nonisolated struct DownloadedFile: Sendable {
    let fileURL: URL
    let byteCount: Int64?
}

nonisolated struct LocalDownload: Identifiable, Hashable, Sendable {
    var id: String { "\(videoCode)-\(quality)-\(fileURL.absoluteString)" }

    let videoCode: String
    let title: String?
    let coverURLString: String?
    let quality: String
    let sourceURLString: String?
    let fileURL: URL
    let byteCount: Int64?
    let completedAt: Date?
}

nonisolated enum DownloadTaskStatus: String, Codable, Sendable {
    case queued
    case running
    case paused
    case completed
    case failed
    case cancelled

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = Self(rawValue: rawValue) ?? .failed
    }
}

nonisolated enum DownloadFailureKind: String, Codable, Sendable {
    case transient
    case permanent
}

nonisolated enum DownloadError: LocalizedError, Sendable {
    case paused
    case alreadyScheduled

    var errorDescription: String? {
        switch self {
        case .paused:
            String(localized: "下载已暂停")
        case .alreadyScheduled:
            String(localized: "下载任务已在队列中")
        }
    }
}

nonisolated struct PersistedDownloadTask: Codable, Identifiable, Sendable {
    let id: String
    var request: DownloadRequest
    var sessionIdentifier: String
    var taskIdentifier: Int?
    var status: DownloadTaskStatus
    var progress: Double
    var downloadedByteCount: Int64?
    var expectedByteCount: Int64?
    var localFileURLString: String?
    var errorDescription: String?
    var createdAt: Date
    var updatedAt: Date
    var completedAt: Date?
    var notificationSentAt: Date?
    var resumeData: Data? = nil
    var failureKind: DownloadFailureKind? = nil
    var queuePosition: Int64? = nil
    var createdFromResumeData: Bool? = nil
}

nonisolated struct DownloadManifest: Codable, Sendable {
    var schemaVersion: Int = 1
    var videoCode: String
    var title: String
    var coverURLString: String?
    var items: [DownloadManifestItem]
}

nonisolated struct DownloadManifestItem: Codable, Identifiable, Sendable {
    var id: String { fileName }

    var quality: String
    var sourceURLString: String
    var fileName: String
    var byteCount: Int64?
    var completedAt: Date
}
