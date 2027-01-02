import Foundation
import SwiftData

@MainActor
enum DownloadStarter {
    static func start(
        _ item: DownloadQueueRecord,
        downloadClient: DownloadClient,
        siteSession: SiteWebSession,
        modelContext: ModelContext
    ) async {
        guard !downloadClient.isDownloading(id: item.id) else { return }
        guard let mediaURL = URL(string: item.mediaURLString) else {
            item.downloadStatus = .failed
            item.errorMessage = String(localized: "下载地址无效")
            try? modelContext.save()
            return
        }

        await DownloadNotifications.requestAuthorizationIfNeeded()
        item.downloadStatus = .waiting
        item.errorMessage = nil
        item.completedAt = nil
        item.retryCount += 1
        try? modelContext.save()

        let request = DownloadRequest(
            id: item.id,
            videoCode: item.videoCode,
            title: item.title,
            coverURLString: item.coverURLString,
            quality: item.quality,
            mediaURL: mediaURL
        )

        do {
            let file = try await downloadClient.download(request) { snapshot in
                DownloadRecordSynchronizer.apply(snapshot, to: item)
                try? modelContext.save()
            }
            item.downloadStatus = .completed
            item.localFileURLString = file.fileURL.absoluteString
            item.completedAt = .now
            item.progress = 1
            item.downloadedByteCount = file.byteCount
            item.expectedByteCount = file.byteCount
            item.backgroundTaskUpdatedAt = .now
            item.errorMessage = nil
        } catch {
            if let snapshot = downloadClient.persistedTask(id: item.id) {
                DownloadRecordSynchronizer.apply(snapshot, to: item)
            } else if siteSession.handle(error) {
                item.downloadStatus = .needsVerification
            } else if error is CancellationError
                        || (error as? URLError)?.code == .cancelled {
                item.downloadStatus = .cancelled
                item.errorMessage = nil
            } else {
                item.downloadStatus = .failed
                item.errorMessage = error.localizedDescription
            }
        }
        try? modelContext.save()
    }
}
