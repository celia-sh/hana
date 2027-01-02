import Foundation

/// What the downloads list shows for a record. While the engine has a task for the
/// record, the transfer state comes from the task; a finished download, or one that
/// never reached the engine, comes from the record.
nonisolated struct DownloadItemState: Equatable, Sendable {
    var status: DownloadRecordStatus
    var progress: Double
    var downloadedByteCount: Int64?
    var expectedByteCount: Int64?
    var message: String?
    var localFileURLString: String?

    init(
        status: DownloadRecordStatus,
        progress: Double,
        downloadedByteCount: Int64?,
        expectedByteCount: Int64?,
        message: String?,
        localFileURLString: String?
    ) {
        self.status = status
        self.progress = progress
        self.downloadedByteCount = downloadedByteCount
        self.expectedByteCount = expectedByteCount
        self.message = message
        self.localFileURLString = localFileURLString
    }

    @MainActor
    init(record: DownloadQueueRecord, task: PersistedDownloadTask?) {
        if record.downloadStatus != .completed, let task {
            self.init(task: task)
            return
        }
        var status = record.downloadStatus
        var message = status == .completed ? nil : record.errorMessage
        // Builds before the engine held the transfer state stored "downloading" on the
        // record; without a task nothing is downloading it any more.
        if status == .downloading {
            status = .interrupted
            message = String(localized: "后台任务已结束，可重新开始下载。")
        }
        self.init(
            status: status,
            progress: record.progress,
            downloadedByteCount: record.downloadedByteCount,
            expectedByteCount: record.expectedByteCount,
            message: message,
            localFileURLString: record.localFileURLString
        )
    }

    init(task: PersistedDownloadTask) {
        let showsMessage = task.status != .cancelled && task.status != .completed
        self.init(
            status: Self.status(for: task),
            progress: task.progress,
            downloadedByteCount: task.downloadedByteCount,
            expectedByteCount: task.expectedByteCount,
            message: showsMessage ? task.errorDescription : nil,
            localFileURLString: task.status == .completed ? task.localFileURLString : nil
        )
    }

    static func status(for task: PersistedDownloadTask) -> DownloadRecordStatus {
        switch task.status {
        case .queued: .waiting
        case .running: .downloading
        case .paused: .paused
        case .completed: .completed
        case .failed: task.failureKind == .transient ? .interrupted : .failed
        case .cancelled: .cancelled
        }
    }

    /// Also finds the file after iOS moved the app's container; see
    /// `DownloadFileLocation`.
    var existingLocalFileURL: URL? {
        localFileURLString.flatMap { DownloadFileLocation.existingFileURL(for: $0) }
    }

    var shouldShowProgress: Bool {
        status == .downloading
            || (progress > 0 && status != .completed && status != .cancelled)
    }

    /// The file size once finished; downloaded and expected sizes before that.
    var byteCountText: String? {
        let format = ByteCountFormatStyle()
        if status == .completed {
            return downloadedByteCount.map { format.format($0) }
        }
        guard let downloadedByteCount, let expectedByteCount, expectedByteCount > 0 else { return nil }
        return "\(format.format(downloadedByteCount)) / \(format.format(expectedByteCount))"
    }
}
