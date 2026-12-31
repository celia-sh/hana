import Foundation
import Observation

final class BackgroundDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private weak var client: DownloadClient?
    private let fileStore: DownloadFileStore

    init(client: DownloadClient, fileStore: DownloadFileStore) {
        self.client = client
        self.fileStore = fileStore
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let request = DownloadClient.request(from: downloadTask),
              totalBytesExpectedToWrite > 0 else {
            return
        }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor [weak client] in
            client?.updateProgress(
                requestID: request.id,
                taskIdentifier: downloadTask.taskIdentifier,
                fraction: fraction,
                downloadedByteCount: totalBytesWritten,
                expectedByteCount: totalBytesExpectedToWrite
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didResumeAtOffset fileOffset: Int64,
        expectedTotalBytes: Int64
    ) {
        guard let request = DownloadClient.request(from: downloadTask) else {
            return
        }
        Task { @MainActor [weak client] in
            client?.updateResumedProgress(
                requestID: request.id,
                taskIdentifier: downloadTask.taskIdentifier,
                fileOffset: fileOffset,
                expectedByteCount: expectedTotalBytes
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let request = DownloadClient.request(from: downloadTask),
              let response = downloadTask.response as? HTTPURLResponse else {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    requestID: nil,
                    error: NetworkError.invalidResponse
                )
            }
            return
        }

        do {
            guard (200..<300).contains(response.statusCode) else {
                throw NetworkError.httpStatus(response.statusCode, request.mediaURL)
            }
            let file = try fileStore.moveDownloadedFile(
                from: location,
                response: response,
                request: request
            )
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    request: request,
                    file: file
                )
            }
        } catch {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    requestID: request.id,
                    error: error
                )
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let requestID = DownloadClient.request(from: task)?.id
        guard let error else {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: task.taskIdentifier,
                    requestID: requestID,
                    error: nil
                )
            }
            return
        }

        Task { @MainActor [weak client] in
            client?.completeTask(
                taskIdentifier: task.taskIdentifier,
                requestID: requestID,
                error: error
            )
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            DownloadClient.finishBackgroundEvents(identifier: session.configuration.identifier ?? "")
        }
    }
}

enum DownloadTaskIntent {
    case pause
    case cancel
    case requeue
}

enum DownloadTaskCreationMode {
    case fresh
    case resumed
}

@Observable
final class DownloadClient {
    static let backgroundSessionIdentifier: String = {
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "sh.celia.hana"
        return "\(bundleIdentifier).downloads"
    }()
    private static let backgroundEventsNotification = Notification.Name("HanaDownloadClientBackgroundEvents")

    private let httpClient: HTTPClient
    private let defaults: UserDefaults
    private let sessionConfigurationOverride: URLSessionConfiguration?
    private let backgroundTasksProviderOverride: (@Sendable () async -> [URLSessionTask])?
    private let fileStore: DownloadFileStore
    private let stateStore: DownloadTaskStateStore
    @ObservationIgnored private lazy var backgroundDelegate = BackgroundDownloadDelegate(
        client: self,
        fileStore: fileStore
    )
    @ObservationIgnored private lazy var backgroundSession: URLSession = makeBackgroundSession()
    @ObservationIgnored private var backgroundEventsObserver: NSObjectProtocol?
    @ObservationIgnored private var externalDirectoryAccess: DownloadDirectoryAccess?
    @ObservationIgnored private var externalDirectoryAccessFailure: DownloadDirectoryError?
    private var activeTasks: [String: URLSessionDownloadTask] = [:]
    private var pendingRequestIDs: [String] = []
    private var pendingRequests: [String: DownloadRequest] = [:]
    private var activeRequestIDsInStartOrder: [String] = []
    private var progressByID: [String: Double] = [:]
    private var continuationsByRequestID: [String: CheckedContinuation<DownloadedFile, Error>] = [:]
    private var requestIDsByTaskID: [Int: String] = [:]
    private var taskIntentsByTaskID: [Int: DownloadTaskIntent] = [:]
    private var taskCreationModesByTaskID: [Int: DownloadTaskCreationMode] = [:]
    private var finalizedTaskIDs = Set<Int>()
    @ObservationIgnored private var backgroundTaskRestoration: Task<Void, Never>?
    @ObservationIgnored private var didRestoreBackgroundTasks = false
    private static var backgroundCompletionHandlers: [String: () -> Void] = [:]

    init(
        httpClient: HTTPClient,
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        downloadsRootURL: URL? = nil,
        sessionConfiguration: URLSessionConfiguration? = nil,
        backgroundTasksProvider: (@Sendable () async -> [URLSessionTask])? = nil
    ) {
        self.httpClient = httpClient
        self.defaults = defaults
        self.sessionConfigurationOverride = sessionConfiguration
        self.backgroundTasksProviderOverride = backgroundTasksProvider

        let defaultDownloadsRootURL: ((Bool) throws -> URL)? = downloadsRootURL.map { rootURL in
            { create in
                if create {
                    try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
                }
                return rootURL
            }
        }
        let fileStore = DownloadFileStore(
            fileManager: fileManager,
            externalDirectoryResolver: {
                try DownloadDirectoryPreference.resolvedExternalDirectory(defaults: defaults)
            },
            defaultDownloadsRootURL: defaultDownloadsRootURL
        )
        self.fileStore = fileStore
        self.stateStore = DownloadTaskStateStore(
            fileManager: fileManager,
            stateDirectoryURL: downloadsRootURL
        )
        do {
            self.externalDirectoryAccess = try fileStore.beginExternalDirectoryAccess()
        } catch {
            self.externalDirectoryAccess = nil
            self.externalDirectoryAccessFailure = Self.directoryAccessError(from: error)
        }
        self.backgroundEventsObserver = NotificationCenter.default.addObserver(
            forName: Self.backgroundEventsNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.activateBackgroundSession()
        }
        activateBackgroundSession()
    }

    deinit {
        externalDirectoryAccess?.invalidate()
        if let backgroundEventsObserver {
            NotificationCenter.default.removeObserver(backgroundEventsObserver)
        }
    }

    func download(
        _ request: DownloadRequest,
        onTaskCreated: ((PersistedDownloadTask) -> Void)? = nil
    ) async throws -> DownloadedFile {
        await restoreBackgroundTasks()
        try Task.checkCancellation()

        guard activeTasks[request.id] == nil,
              pendingRequests[request.id] == nil,
              continuationsByRequestID[request.id] == nil else {
            throw DownloadError.alreadyScheduled
        }

        let snapshot = try stateStore.markQueued(
            request: request,
            sessionIdentifier: Self.backgroundSessionIdentifier
        )
        onTaskCreated?(snapshot)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                continuationsByRequestID[request.id] = continuation
                enqueue(request)
                schedulePendingDownloads()
            }
        } onCancel: {
            Task { @MainActor in
                self.cancel(id: request.id)
            }
        }
    }

    func progress(for id: String) -> Double? {
        progressByID[id]
    }

    func isDownloading(id: String) -> Bool {
        activeTasks[id] != nil || pendingRequests[id] != nil
    }

    var hasActiveDownloads: Bool {
        !activeTasks.isEmpty || !pendingRequests.isEmpty
    }

    var activeDownloadCount: Int {
        activeTasks.count
    }

    var pendingDownloadIDs: [String] {
        pendingRequestIDs
    }

    func pause(id: String) {
        if let task = activeTasks[id] {
            let taskIdentifier = task.taskIdentifier
            if taskIntentsByTaskID[taskIdentifier] == .requeue {
                removePendingRequest(id: id)
                taskIntentsByTaskID[taskIdentifier] = .pause
                return
            }
            taskIntentsByTaskID[taskIdentifier] = .pause
            task.cancel(byProducingResumeData: { [self] resumeData in
                Task { @MainActor [self] in
                    self.finishPausedTask(
                        taskIdentifier: taskIdentifier,
                        requestID: id,
                        resumeData: resumeData
                    )
                }
            })
            return
        }

        if pendingRequests[id] != nil {
            removePendingRequest(id: id)
            _ = try? stateStore.markPaused(
                requestID: id,
                resumeData: persistedTask(id: id)?.resumeData
            )
            resumeContinuation(requestID: id, throwing: DownloadError.paused)
            schedulePendingDownloads()
        }
    }

    func cancel(id: String) {
        if let task = activeTasks[id] {
            removePendingRequest(id: id)
            taskIntentsByTaskID[task.taskIdentifier] = .cancel
            task.cancel()
            finishCancelledTask(taskIdentifier: task.taskIdentifier, requestID: id)
            return
        }

        if pendingRequests[id] != nil {
            removePendingRequest(id: id)
            _ = try? stateStore.markCancelled(requestID: id)
            resumeContinuation(requestID: id, throwing: CancellationError())
            schedulePendingDownloads()
            return
        }

        _ = try? stateStore.markCancelled(requestID: id)
    }

    func remove(id: String) throws {
        if isDownloading(id: id) {
            cancel(id: id)
        }
        try stateStore.removeTask(requestID: id)
    }

    func downloadConcurrencyDidChange() {
        enforceConcurrencyLimit()
        schedulePendingDownloads()
    }

    func deleteLocalDownload(fileURL: URL) throws {
        do {
            try fileStore.deleteLocalDownload(fileURL: fileURL)
        } catch {
            recordDirectoryAccessFailure(from: error)
            throw error
        }
    }

    func localDownloads() throws -> [LocalDownload] {
        do {
            return try fileStore.localDownloads()
        } catch {
            recordDirectoryAccessFailure(from: error)
            throw error
        }
    }

    func refreshExternalDirectoryAccess() throws {
        do {
            let nextAccess = try fileStore.beginExternalDirectoryAccess()
            externalDirectoryAccess?.invalidate()
            externalDirectoryAccess = nextAccess
            externalDirectoryAccessFailure = nil
        } catch {
            recordDirectoryAccessFailure(from: error)
            throw error
        }
    }

    var externalDirectoryAccessError: DownloadDirectoryError? {
        externalDirectoryAccessFailure
    }

    func exportDownloadsToExternalDirectory() throws -> Int {
        do {
            return try fileStore.exportDefaultDownloadsToExternalDirectory()
        } catch {
            recordDirectoryAccessFailure(from: error)
            throw error
        }
    }

    func importDownloadsFromExternalDirectory() throws -> Int {
        do {
            return try fileStore.importExternalDownloadsToDefaultDirectory()
        } catch {
            recordDirectoryAccessFailure(from: error)
            throw error
        }
    }

    func persistedTasks() -> [PersistedDownloadTask] {
        (try? stateStore.allTasks()) ?? []
    }

    func persistedTask(id: String) -> PersistedDownloadTask? {
        try? stateStore.task(id: id)
    }

    func restoreBackgroundTasks() async {
        if didRestoreBackgroundTasks {
            return
        }
        if let backgroundTaskRestoration {
            await backgroundTaskRestoration.value
            return
        }

        let restoration = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performBackgroundTaskRestoration()
        }
        backgroundTaskRestoration = restoration
        await restoration.value
        didRestoreBackgroundTasks = true
        backgroundTaskRestoration = nil
    }

    private func performBackgroundTaskRestoration() async {
        activateBackgroundSession()
        let tasks = await allBackgroundSessionTasks()
        let restoredTasks = tasks.compactMap { task -> (URLSessionDownloadTask, DownloadRequest)? in
            guard let downloadTask = task as? URLSessionDownloadTask,
                  let request = Self.request(from: task) else {
                return nil
            }
            return (downloadTask, request)
        }
        let tasksByRequestID = Dictionary(grouping: restoredTasks) { $0.1.id }

        for (requestID, entries) in tasksByRequestID {
            let sortedEntries = entries.sorted { lhs, rhs in
                if lhs.0.countOfBytesReceived != rhs.0.countOfBytesReceived {
                    return lhs.0.countOfBytesReceived > rhs.0.countOfBytesReceived
                }
                return lhs.0.taskIdentifier < rhs.0.taskIdentifier
            }
            guard let (downloadTask, request) = sortedEntries.first else { continue }

            for (duplicateTask, _) in sortedEntries.dropFirst() {
                finalizedTaskIDs.insert(duplicateTask.taskIdentifier)
                duplicateTask.cancel()
            }

            activeTasks[request.id] = downloadTask
            requestIDsByTaskID[downloadTask.taskIdentifier] = request.id
            let wasCreatedFromResumeData = persistedTask(id: request.id)?.createdFromResumeData == true
            let creationMode: DownloadTaskCreationMode = wasCreatedFromResumeData
                ? .resumed
                : .fresh
            taskCreationModesByTaskID[downloadTask.taskIdentifier] = creationMode

            let expected = downloadTask.countOfBytesExpectedToReceive > 0
                ? downloadTask.countOfBytesExpectedToReceive
                : nil
            if let snapshot = try? stateStore.markRunning(
                request: request,
                taskIdentifier: downloadTask.taskIdentifier,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                downloadedByteCount: downloadTask.countOfBytesReceived,
                expectedByteCount: expected,
                createdFromResumeData: creationMode == .resumed
            ) {
                progressByID[request.id] = snapshot.progress
            }

            removePendingRequest(id: requestID)
        }

        activeRequestIDsInStartOrder = activeTasks.values
            .sorted { $0.taskIdentifier < $1.taskIdentifier }
            .compactMap { requestIDsByTaskID[$0.taskIdentifier] }

        let activeRequestIDs = Set(tasksByRequestID.keys)
        let snapshots = persistedTasks()
        let queuedSnapshots = snapshots
            .filter {
                $0.status == .queued || ($0.status == .running && $0.queuePosition != nil)
            }
            .sorted(by: Self.isOrderedBeforeInQueue)

        for snapshot in queuedSnapshots {
            guard !activeRequestIDs.contains(snapshot.id),
                  pendingRequests[snapshot.id] == nil else {
                continue
            }
            if snapshot.status == .running {
                _ = try? stateStore.markQueued(
                    request: snapshot.request,
                    sessionIdentifier: Self.backgroundSessionIdentifier,
                    errorDescription: "重新排队时应用已退出，将重新开始下载。",
                    preserveQueuePosition: true
                )
            }
            enqueue(snapshot.request)
        }

        for snapshot in snapshots where snapshot.status == .running && snapshot.queuePosition == nil {
            guard !activeRequestIDs.contains(snapshot.id),
                  activeTasks[snapshot.id] == nil else {
                continue
            }
            _ = try? stateStore.markFailed(
                requestID: snapshot.id,
                failureKind: .transient,
                errorDescription: "后台任务已结束，可重新开始下载。",
                resumeData: snapshot.resumeData
            )
        }

        enforceConcurrencyLimit()
        schedulePendingDownloads()
    }

    static func handleBackgroundEvents(
        identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == backgroundSessionIdentifier else {
            completionHandler()
            return
        }
        backgroundCompletionHandlers[identifier] = completionHandler
        NotificationCenter.default.post(name: backgroundEventsNotification, object: nil)
    }

    private func makeBackgroundSession() -> URLSession {
        if let sessionConfigurationOverride {
            return URLSession(
                configuration: sessionConfigurationOverride,
                delegate: backgroundDelegate,
                delegateQueue: nil
            )
        }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.backgroundSessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpCookieStorage = .shared
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration, delegate: backgroundDelegate, delegateQueue: nil)
    }

    private func recordDirectoryAccessFailure(from error: Error) {
        guard let directoryError = error as? DownloadDirectoryError else { return }
        externalDirectoryAccessFailure = directoryError
    }

    private static func directoryAccessError(from error: Error) -> DownloadDirectoryError {
        error as? DownloadDirectoryError ?? .accessDenied
    }

    private func activateBackgroundSession() {
        _ = backgroundSession
    }

    private func allBackgroundSessionTasks() async -> [URLSessionTask] {
        if let backgroundTasksProviderOverride {
            return await backgroundTasksProviderOverride()
        }
        return await withCheckedContinuation { continuation in
            backgroundSession.getAllTasks { tasks in
                continuation.resume(returning: tasks)
            }
        }
    }

    fileprivate func updateProgress(
        requestID: String,
        taskIdentifier: Int,
        fraction: Double,
        downloadedByteCount: Int64,
        expectedByteCount: Int64
    ) {
        guard activeTasks[requestID]?.taskIdentifier == taskIdentifier,
              !finalizedTaskIDs.contains(taskIdentifier) else {
            return
        }
        progressByID[requestID] = min(max(fraction, 0), 1)
        _ = try? stateStore.updateProgress(
            requestID: requestID,
            taskIdentifier: taskIdentifier,
            downloadedByteCount: downloadedByteCount,
            expectedByteCount: expectedByteCount
        )
    }

    fileprivate func updateResumedProgress(
        requestID: String,
        taskIdentifier: Int,
        fileOffset: Int64,
        expectedByteCount: Int64
    ) {
        guard activeTasks[requestID]?.taskIdentifier == taskIdentifier,
              !finalizedTaskIDs.contains(taskIdentifier) else {
            return
        }
        let fraction = expectedByteCount > 0
            ? Double(fileOffset) / Double(expectedByteCount)
            : 0
        progressByID[requestID] = min(max(fraction, 0), 1)
        _ = try? stateStore.updateResumedProgress(
            requestID: requestID,
            taskIdentifier: taskIdentifier,
            fileOffset: fileOffset,
            expectedByteCount: expectedByteCount
        )
    }

    fileprivate func completeTask(
        taskIdentifier: Int,
        request: DownloadRequest,
        file: DownloadedFile
    ) {
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: request.id) else {
            return
        }
        progressByID[request.id] = 1
        _ = try? stateStore.markCompleted(
            request: request,
            taskIdentifier: taskIdentifier,
            sessionIdentifier: Self.backgroundSessionIdentifier,
            file: file
        )
        Task {
            if let sentAt = await DownloadNotifications.notifyCompleted(request: request, file: file) {
                try? self.stateStore.markNotificationSent(requestID: request.id, sentAt: sentAt)
            }
        }
        continuationsByRequestID.removeValue(forKey: request.id)?.resume(returning: file)
        schedulePendingDownloads()
    }

    fileprivate func completeTask(
        taskIdentifier: Int,
        requestID: String?,
        error: Error?
    ) {
        if finalizedTaskIDs.contains(taskIdentifier) {
            return
        }

        guard let resolvedRequestID = requestID ?? requestIDsByTaskID[taskIdentifier] else {
            finalizedTaskIDs.insert(taskIdentifier)
            return
        }

        switch taskIntentsByTaskID[taskIdentifier] {
        case .pause:
            if let resumeData = error.flatMap(Self.resumeData(from:)) {
                finishPausedTask(
                    taskIdentifier: taskIdentifier,
                    requestID: resolvedRequestID,
                    resumeData: resumeData
                )
            }
            return
        case .cancel:
            finishCancelledTask(taskIdentifier: taskIdentifier, requestID: resolvedRequestID)
            return
        case .requeue:
            if let resumeData = error.flatMap(Self.resumeData(from:)) {
                finishRequeuedTask(
                    taskIdentifier: taskIdentifier,
                    requestID: resolvedRequestID,
                    resumeData: resumeData
                )
            }
            return
        case nil:
            break
        }

        let resolvedError = error ?? NetworkError.invalidResponse
        if taskCreationModesByTaskID[taskIdentifier] == .resumed,
           Self.isUnusableResumeData(resolvedError),
           let request = persistedTask(id: resolvedRequestID)?.request {
            guard finalizeTask(taskIdentifier: taskIdentifier, requestID: resolvedRequestID) else {
                return
            }
            progressByID[resolvedRequestID] = 0
            _ = try? stateStore.markQueued(
                request: request,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                clearResumeData: true,
                errorDescription: "无法继续旧进度，已从头开始下载。",
                atFront: true
            )
            enqueue(request, atFront: true)
            schedulePendingDownloads()
            return
        }

        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: resolvedRequestID) else {
            return
        }
        let resumeData = Self.resumeData(from: resolvedError)
        let failureKind = Self.failureKind(for: resolvedError)
        _ = try? stateStore.markFailed(
            requestID: resolvedRequestID,
            failureKind: failureKind,
            errorDescription: resolvedError.localizedDescription,
            resumeData: resumeData
        )
        if resumeData == nil {
            progressByID[resolvedRequestID] = nil
        }
        resumeContinuation(requestID: resolvedRequestID, throwing: resolvedError)
        schedulePendingDownloads()
    }

    private var maximumConcurrentDownloadCount: Int {
        let configuredValue = defaults.object(forKey: SettingsKey.downloadConcurrency) == nil
            ? 2
            : defaults.integer(forKey: SettingsKey.downloadConcurrency)
        return min(max(configuredValue, 1), 5)
    }

    private func enforceConcurrencyLimit() {
        let maximumCount = maximumConcurrentDownloadCount
        guard activeTasks.count > maximumCount else { return }

        let knownActiveIDs = Set(activeTasks.keys)
        let orderedActiveIDs = activeRequestIDsInStartOrder.filter { knownActiveIDs.contains($0) }
            + activeTasks.keys
                .filter { !activeRequestIDsInStartOrder.contains($0) }
                .sorted()

        for requestID in orderedActiveIDs.dropFirst(maximumCount) {
            guard let task = activeTasks[requestID],
                  taskIntentsByTaskID[task.taskIdentifier] == nil,
                  let request = Self.request(from: task) ?? persistedTask(id: requestID)?.request else {
                continue
            }

            if pendingRequests[requestID] == nil {
                pendingRequests[requestID] = request
                pendingRequestIDs.append(requestID)
            }
            _ = try? stateStore.markRequeuePending(requestID: requestID)
            let taskIdentifier = task.taskIdentifier
            taskIntentsByTaskID[taskIdentifier] = .requeue
            task.cancel(byProducingResumeData: { [self] resumeData in
                Task { @MainActor [self] in
                    self.finishRequeuedTask(
                        taskIdentifier: taskIdentifier,
                        requestID: requestID,
                        resumeData: resumeData
                    )
                }
            })
        }
    }

    private func enqueue(_ request: DownloadRequest, atFront: Bool = false) {
        guard activeTasks[request.id] == nil,
              pendingRequests[request.id] == nil else {
            return
        }
        pendingRequests[request.id] = request
        if atFront {
            pendingRequestIDs.insert(request.id, at: 0)
        } else {
            pendingRequestIDs.append(request.id)
        }
    }

    private func removePendingRequest(id: String) {
        pendingRequests[id] = nil
        pendingRequestIDs.removeAll { $0 == id }
    }

    private func schedulePendingDownloads() {
        while activeTasks.count < maximumConcurrentDownloadCount,
              let requestID = pendingRequestIDs.first {
            if activeTasks[requestID] != nil {
                break
            }
            pendingRequestIDs.removeFirst()
            guard let request = pendingRequests.removeValue(forKey: requestID) else {
                continue
            }

            do {
                try startDownloadTask(for: request)
            } catch {
                _ = try? stateStore.markFailed(
                    requestID: request.id,
                    failureKind: .permanent,
                    errorDescription: error.localizedDescription,
                    resumeData: nil
                )
                progressByID[request.id] = nil
                resumeContinuation(requestID: request.id, throwing: error)
            }
        }
    }

    private func startDownloadTask(for request: DownloadRequest) throws {
        let taskDescription = try Self.taskDescription(for: request)
        let snapshot = try stateStore.task(id: request.id)
        let resumeData = snapshot?.resumeData
        let task: URLSessionDownloadTask
        let creationMode: DownloadTaskCreationMode

        if let resumeData {
            task = backgroundSession.downloadTask(withResumeData: resumeData)
            creationMode = .resumed
        } else {
            var urlRequest = URLRequest(url: request.mediaURL)
            urlRequest.httpMethod = "GET"
            urlRequest.timeoutInterval = 60
            httpClient.mediaHeaders(for: request.mediaURL).forEach { key, value in
                urlRequest.setValue(value, forHTTPHeaderField: key)
            }
            task = backgroundSession.downloadTask(with: urlRequest)
            creationMode = .fresh
        }

        task.taskDescription = taskDescription
        let runningSnapshot: PersistedDownloadTask
        do {
            runningSnapshot = try stateStore.markRunning(
                request: request,
                taskIdentifier: task.taskIdentifier,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                createdFromResumeData: creationMode == .resumed
            )
        } catch {
            finalizedTaskIDs.insert(task.taskIdentifier)
            task.cancel()
            throw error
        }
        activeTasks[request.id] = task
        activeRequestIDsInStartOrder.removeAll { $0 == request.id }
        activeRequestIDsInStartOrder.append(request.id)
        progressByID[request.id] = runningSnapshot.progress
        requestIDsByTaskID[task.taskIdentifier] = request.id
        taskCreationModesByTaskID[task.taskIdentifier] = creationMode
        task.resume()
    }

    @discardableResult
    private func finalizeTask(taskIdentifier: Int, requestID: String) -> Bool {
        guard finalizedTaskIDs.insert(taskIdentifier).inserted else {
            return false
        }
        if activeTasks[requestID]?.taskIdentifier == taskIdentifier {
            activeTasks[requestID] = nil
        }
        activeRequestIDsInStartOrder.removeAll { $0 == requestID }
        requestIDsByTaskID[taskIdentifier] = nil
        taskIntentsByTaskID[taskIdentifier] = nil
        taskCreationModesByTaskID[taskIdentifier] = nil
        return true
    }

    private func finishPausedTask(
        taskIdentifier: Int,
        requestID: String,
        resumeData: Data?
    ) {
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: requestID) else {
            return
        }
        let snapshot = try? stateStore.markPaused(requestID: requestID, resumeData: resumeData)
        progressByID[requestID] = snapshot?.progress
        resumeContinuation(requestID: requestID, throwing: DownloadError.paused)
        schedulePendingDownloads()
    }

    private func finishCancelledTask(taskIdentifier: Int, requestID: String) {
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: requestID) else {
            return
        }
        _ = try? stateStore.markCancelled(requestID: requestID)
        progressByID[requestID] = nil
        resumeContinuation(requestID: requestID, throwing: CancellationError())
        schedulePendingDownloads()
    }

    private func finishRequeuedTask(
        taskIdentifier: Int,
        requestID: String,
        resumeData: Data?
    ) {
        if taskIntentsByTaskID[taskIdentifier] == .pause {
            finishPausedTask(
                taskIdentifier: taskIdentifier,
                requestID: requestID,
                resumeData: resumeData
            )
            return
        }
        if taskIntentsByTaskID[taskIdentifier] == .cancel {
            finishCancelledTask(taskIdentifier: taskIdentifier, requestID: requestID)
            return
        }

        let request = pendingRequests[requestID] ?? persistedTask(id: requestID)?.request
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: requestID) else {
            return
        }
        guard let request else {
            removePendingRequest(id: requestID)
            resumeContinuation(requestID: requestID, throwing: NetworkError.invalidResponse)
            schedulePendingDownloads()
            return
        }
        _ = try? stateStore.markPaused(
            requestID: requestID,
            resumeData: resumeData,
            preserveQueuePosition: true
        )
        let snapshot = try? stateStore.markQueued(
            request: request,
            sessionIdentifier: Self.backgroundSessionIdentifier,
            preserveQueuePosition: true
        )
        progressByID[requestID] = snapshot?.progress
        schedulePendingDownloads()
    }

    private func resumeContinuation(requestID: String, throwing error: Error) {
        continuationsByRequestID.removeValue(forKey: requestID)?.resume(throwing: error)
    }

    private static func isOrderedBeforeInQueue(
        _ lhs: PersistedDownloadTask,
        _ rhs: PersistedDownloadTask
    ) -> Bool {
        switch (lhs.queuePosition, rhs.queuePosition) {
        case let (left?, right?) where left != right:
            return left < right
        case (nil, _?):
            return true
        case (_?, nil):
            return false
        default:
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.id < rhs.id
        }
    }

    nonisolated private static func resumeData(from error: Error) -> Data? {
        (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
    }

    nonisolated private static func isUnusableResumeData(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain,
              resumeData(from: error) == nil else {
            return false
        }
        let unusableResumeCodes: Set<URLError.Code> = [
            .badURL,
            .unsupportedURL,
            .resourceUnavailable,
            .cannotDecodeRawData,
            .cannotDecodeContentData
        ]
        return unusableResumeCodes.contains(URLError.Code(rawValue: nsError.code))
    }

    nonisolated private static func failureKind(for error: Error) -> DownloadFailureKind {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            return .permanent
        }

        let transientCodes: Set<URLError.Code> = [
            .timedOut,
            .cannotFindHost,
            .cannotConnectToHost,
            .dnsLookupFailed,
            .networkConnectionLost,
            .notConnectedToInternet,
            .internationalRoamingOff,
            .callIsActive,
            .dataNotAllowed,
            .backgroundSessionWasDisconnected
        ]
        return transientCodes.contains(URLError.Code(rawValue: nsError.code))
            ? .transient
            : .permanent
    }

    fileprivate static func finishBackgroundEvents(identifier: String) {
        guard let completionHandler = backgroundCompletionHandlers.removeValue(forKey: identifier) else {
            return
        }
        completionHandler()
    }

    private static func taskDescription(for request: DownloadRequest) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(request)
        guard let text = String(data: data, encoding: .utf8) else {
            throw NetworkError.invalidTextEncoding
        }
        return text
    }

    nonisolated fileprivate static func request(from task: URLSessionTask) -> DownloadRequest? {
        guard let description = task.taskDescription,
              let data = description.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(DownloadRequest.self, from: data)
    }
}
