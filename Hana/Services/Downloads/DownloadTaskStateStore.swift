import Foundation
import Observation

nonisolated struct DownloadTaskStateStore {
    let fileManager: FileManager
    let stateDirectoryURLOverride: URL?

    init(fileManager: FileManager = .default, stateDirectoryURL: URL? = nil) {
        self.fileManager = fileManager
        self.stateDirectoryURLOverride = stateDirectoryURL
    }

    func allTasks() throws -> [PersistedDownloadTask] {
        try readTasks().sorted { $0.updatedAt > $1.updatedAt }
    }

    func task(id: String) throws -> PersistedDownloadTask? {
        try readTasks().first { $0.id == id }
    }

    @discardableResult
    func markQueued(
        request: DownloadRequest,
        sessionIdentifier: String,
        clearResumeData: Bool = false,
        errorDescription: String? = nil,
        preserveQueuePosition: Bool = false,
        atFront: Bool = false
    ) throws -> PersistedDownloadTask {
        var tasks = try readTasks()
        let now = Date()
        let previous = tasks.first { $0.id == request.id }
        var task = previous ?? PersistedDownloadTask(
            id: request.id,
            request: request,
            sessionIdentifier: sessionIdentifier,
            taskIdentifier: nil,
            status: .queued,
            progress: 0,
            downloadedByteCount: nil,
            expectedByteCount: nil,
            localFileURLString: nil,
            errorDescription: nil,
            createdAt: now,
            updatedAt: now,
            completedAt: nil,
            notificationSentAt: nil
        )
        task.request = request
        task.sessionIdentifier = sessionIdentifier
        task.taskIdentifier = nil
        task.status = .queued
        task.localFileURLString = nil
        task.errorDescription = errorDescription
        task.failureKind = nil
        task.createdFromResumeData = nil
        task.updatedAt = now
        task.completedAt = nil
        task.notificationSentAt = nil
        if !preserveQueuePosition || task.queuePosition == nil {
            task.queuePosition = nextQueuePosition(in: tasks, atFront: atFront)
        }
        if clearResumeData {
            task.resumeData = nil
        }
        if task.resumeData == nil {
            resetTransferState(&task)
        }
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markRunning(
        request: DownloadRequest,
        taskIdentifier: Int,
        sessionIdentifier: String,
        downloadedByteCount: Int64? = nil,
        expectedByteCount: Int64? = nil,
        createdFromResumeData: Bool = false
    ) throws -> PersistedDownloadTask {
        var tasks = try readTasks()
        let now = Date()
        let previous = tasks.first { $0.id == request.id }
        var task = previous ?? PersistedDownloadTask(
            id: request.id,
            request: request,
            sessionIdentifier: sessionIdentifier,
            taskIdentifier: taskIdentifier,
            status: .running,
            progress: 0,
            downloadedByteCount: nil,
            expectedByteCount: nil,
            localFileURLString: nil,
            errorDescription: nil,
            createdAt: now,
            updatedAt: now,
            completedAt: nil,
            notificationSentAt: nil
        )
        task.request = request
        task.sessionIdentifier = sessionIdentifier
        task.taskIdentifier = taskIdentifier
        task.status = .running
        task.downloadedByteCount = downloadedByteCount ?? task.downloadedByteCount
        task.expectedByteCount = expectedByteCount ?? task.expectedByteCount
        task.progress = Self.progress(downloaded: task.downloadedByteCount, expected: task.expectedByteCount) ?? task.progress
        task.localFileURLString = nil
        task.resumeData = nil
        task.failureKind = nil
        task.queuePosition = nil
        task.createdFromResumeData = createdFromResumeData
        task.updatedAt = now
        task.completedAt = nil
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func updateProgress(
        requestID: String,
        taskIdentifier: Int,
        downloadedByteCount: Int64,
        expectedByteCount: Int64
    ) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        Self.applyProgress(
            to: &task,
            taskIdentifier: taskIdentifier,
            downloadedByteCount: downloadedByteCount,
            expectedByteCount: expectedByteCount
        )
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    /// What a progress callback changes. The engine applies it in memory and
    /// saves the result with `saveProgress(of:)` at most about once a second.
    static func applyProgress(
        to task: inout PersistedDownloadTask,
        taskIdentifier: Int,
        downloadedByteCount: Int64,
        expectedByteCount: Int64
    ) {
        task.taskIdentifier = taskIdentifier
        task.status = .running
        task.downloadedByteCount = downloadedByteCount
        task.expectedByteCount = expectedByteCount > 0 ? expectedByteCount : nil
        task.progress = progress(downloaded: downloadedByteCount, expected: task.expectedByteCount) ?? task.progress
        task.updatedAt = .now
    }

    /// Writes the progress fields of tasks already in the file in one write.
    /// Tasks no longer in the file (removed meanwhile) are skipped.
    func saveProgress(of updatedTasks: [PersistedDownloadTask]) throws {
        var tasks = try readTasks()
        var didChange = false
        for updated in updatedTasks {
            guard var task = tasks.first(where: { $0.id == updated.id }) else { continue }
            task.taskIdentifier = updated.taskIdentifier
            task.status = updated.status
            task.downloadedByteCount = updated.downloadedByteCount
            task.expectedByteCount = updated.expectedByteCount
            task.progress = updated.progress
            task.updatedAt = updated.updatedAt
            replace(task, in: &tasks)
            didChange = true
        }
        if didChange {
            try writeTasks(tasks)
        }
    }

    @discardableResult
    func updateResumedProgress(
        requestID: String,
        taskIdentifier: Int,
        fileOffset: Int64,
        expectedByteCount: Int64
    ) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        let previousDownloadedByteCount = task.downloadedByteCount ?? 0
        task.taskIdentifier = taskIdentifier
        task.status = .running
        task.downloadedByteCount = fileOffset
        task.expectedByteCount = expectedByteCount > 0 ? expectedByteCount : nil
        task.progress = Self.progress(downloaded: fileOffset, expected: task.expectedByteCount) ?? task.progress
        task.errorDescription = fileOffset == 0 && previousDownloadedByteCount > 0
            ? String(localized: "服务器不支持继续旧进度，已从头开始下载。")
            : nil
        task.updatedAt = .now
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markPaused(
        requestID: String,
        resumeData: Data?,
        preserveQueuePosition: Bool = false
    ) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        task.taskIdentifier = nil
        task.status = .paused
        task.resumeData = resumeData
        task.failureKind = nil
        task.createdFromResumeData = nil
        if !preserveQueuePosition {
            task.queuePosition = nil
        }
        task.localFileURLString = nil
        task.errorDescription = resumeData == nil
            ? String(localized: "服务器未提供可恢复数据，再次开始会从头下载。")
            : nil
        task.updatedAt = .now
        task.completedAt = nil
        if resumeData == nil {
            resetTransferState(&task)
        }
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markFailed(
        requestID: String,
        failureKind: DownloadFailureKind,
        errorDescription: String,
        resumeData: Data?
    ) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        task.taskIdentifier = nil
        task.status = .failed
        task.resumeData = resumeData
        task.failureKind = failureKind
        task.queuePosition = nil
        task.createdFromResumeData = nil
        task.localFileURLString = nil
        task.errorDescription = resumeData == nil
            ? String(localized: "\(errorDescription)\n再次开始会从头下载。")
            : errorDescription
        task.updatedAt = .now
        task.completedAt = nil
        if resumeData == nil {
            resetTransferState(&task)
        }
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markCancelled(requestID: String) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        task.taskIdentifier = nil
        task.status = .cancelled
        task.localFileURLString = nil
        task.errorDescription = nil
        task.failureKind = nil
        task.queuePosition = nil
        task.createdFromResumeData = nil
        task.updatedAt = .now
        task.completedAt = nil
        task.resumeData = nil
        resetTransferState(&task)
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markCompleted(
        request: DownloadRequest,
        taskIdentifier: Int,
        sessionIdentifier: String,
        file: DownloadedFile
    ) throws -> PersistedDownloadTask {
        var tasks = try readTasks()
        let now = Date()
        var task = tasks.first { $0.id == request.id } ?? PersistedDownloadTask(
            id: request.id,
            request: request,
            sessionIdentifier: sessionIdentifier,
            taskIdentifier: taskIdentifier,
            status: .completed,
            progress: 1,
            downloadedByteCount: file.byteCount,
            expectedByteCount: file.byteCount,
            localFileURLString: file.fileURL.absoluteString,
            errorDescription: nil,
            createdAt: now,
            updatedAt: now,
            completedAt: now,
            notificationSentAt: nil
        )
        task.request = request
        task.sessionIdentifier = sessionIdentifier
        task.taskIdentifier = taskIdentifier
        task.status = .completed
        task.progress = 1
        task.downloadedByteCount = file.byteCount ?? task.downloadedByteCount
        task.expectedByteCount = file.byteCount ?? task.expectedByteCount
        task.localFileURLString = file.fileURL.absoluteString
        task.errorDescription = nil
        task.resumeData = nil
        task.failureKind = nil
        task.queuePosition = nil
        task.createdFromResumeData = nil
        task.updatedAt = now
        task.completedAt = now
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    @discardableResult
    func markNotificationSent(requestID: String, sentAt: Date) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else { return nil }
        task.notificationSentAt = sentAt
        task.updatedAt = .now
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    func removeTask(requestID: String) throws {
        var tasks = try readTasks()
        tasks.removeAll { $0.id == requestID }
        try writeTasks(tasks)
    }

    @discardableResult
    func markRequeuePending(requestID: String) throws -> PersistedDownloadTask? {
        var tasks = try readTasks()
        guard var task = tasks.first(where: { $0.id == requestID }) else {
            return nil
        }
        task.queuePosition = nextQueuePosition(in: tasks, atFront: false)
        task.updatedAt = .now
        replace(task, in: &tasks)
        try writeTasks(tasks)
        return task
    }

    private func replace(_ task: PersistedDownloadTask, in tasks: inout [PersistedDownloadTask]) {
        tasks.removeAll { $0.id == task.id }
        tasks.append(task)
    }

    private func resetTransferState(_ task: inout PersistedDownloadTask) {
        task.progress = 0
        task.downloadedByteCount = nil
        task.expectedByteCount = nil
    }

    private static func progress(downloaded: Int64?, expected: Int64?) -> Double? {
        guard let downloaded,
              let expected,
              expected > 0 else {
            return nil
        }
        return min(max(Double(downloaded) / Double(expected), 0), 1)
    }

    private func nextQueuePosition(
        in tasks: [PersistedDownloadTask],
        atFront: Bool
    ) -> Int64 {
        let positions = tasks.compactMap(\.queuePosition)
        if atFront {
            guard let position = positions.min() else { return 0 }
            return position == .min ? .min : position - 1
        }
        guard let position = positions.max() else { return 0 }
        return position == .max ? .max : position + 1
    }

    private func readTasks() throws -> [PersistedDownloadTask] {
        let url = try stateURL(create: false)
        guard fileManager.fileExists(atPath: url.path) else {
            return []
        }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let tasks = try decoder.decode([PersistedDownloadTask].self, from: data)
        let directoryURL = url.deletingLastPathComponent()
        return tasks.map { relocatingLocalFile(of: $0, in: directoryURL) }
    }

    /// The state file is in the default downloads folder. A completed file
    /// saved there before iOS moved the app's container is pointed at its
    /// current path; the next write keeps it.
    private func relocatingLocalFile(
        of task: PersistedDownloadTask,
        in directoryURL: URL
    ) -> PersistedDownloadTask {
        guard let urlString = task.localFileURLString,
              let url = DownloadFileLocation.existingFileURL(
                for: urlString,
                in: directoryURL,
                fileManager: fileManager
              ),
              url.absoluteString != urlString else {
            return task
        }
        var task = task
        task.localFileURLString = url.absoluteString
        return task
    }

    private func writeTasks(_ tasks: [PersistedDownloadTask]) throws {
        let url = try stateURL(create: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(tasks.sorted { $0.createdAt < $1.createdAt })
        try data.write(to: url, options: .atomic)
    }

    private func stateURL(create: Bool) throws -> URL {
        let rootURL: URL
        if let stateDirectoryURLOverride {
            rootURL = stateDirectoryURLOverride
        } else {
            rootURL = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: create
            ).appending(path: "HanaDownloads", directoryHint: .isDirectory)
        }
        if create {
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
        return rootURL.appending(path: "tasks.json", directoryHint: .notDirectory)
    }
}
