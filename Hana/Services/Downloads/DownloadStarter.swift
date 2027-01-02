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
            // The engine holds the transfer state; `DownloadRecordSynchronizer` writes
            // the finished file into the record.
            _ = try await downloadClient.download(request)
            return
        } catch {
            // The engine shows what happened to a task it has; an item deleted while
            // it downloaded has nothing left to update.
            guard downloadClient.persistedTask(id: item.id) == nil,
                  item.modelContext != nil,
                  !item.isDeleted else { return }
            if siteSession.handle(error) {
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
