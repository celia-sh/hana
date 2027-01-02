import Foundation
import Observation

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
    /// The transfer state of every download the engine knows about; `tasks.json` is
    /// its copy on disk. Views read this, never the file.
    private(set) var tasksByID: [String: PersistedDownloadTask] = [:]
    /// Counts downloads that finished in this session, so the app can record them
    /// without observing every progress change.
    private(set) var completionCount = 0
    private var continuationsByRequestID: [String: CheckedContinuation<DownloadedFile, Error>] = [:]
    private var requestIDsByTaskID: [Int: String] = [:]
    private var taskIntentsByTaskID: [Int: DownloadTaskIntent] = [:]
    private var taskCreationModesByTaskID: [Int: DownloadTaskCreationMode] = [:]
    private var finalizedTaskIDs = Set<Int>()
    /// Downloads whose latest progress is only in `tasksByID` so far.
    @ObservationIgnored private var unsavedProgressIDs = Set<String>()
    @ObservationIgnored private var progressSave: Task<Void, Never>?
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
        reloadTasks()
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

    func download(_ request: DownloadRequest) async throws -> DownloadedFile {
        await restoreBackgroundTasks()
        try Task.checkCancellation()

        guard activeTasks[request.id] == nil,
              pendingRequests[request.id] == nil,
              continuationsByRequestID[request.id] == nil else {
            throw DownloadError.alreadyScheduled
        }

        keep(try writableStore().markQueued(
            request: request,
            sessionIdentifier: Self.backgroundSessionIdentifier
        ))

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
            keep(try? writableStore().markPaused(
                requestID: id,
                resumeData: persistedTask(id: id)?.resumeData
            ))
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
            keep(try? writableStore().markCancelled(requestID: id))
            resumeContinuation(requestID: id, throwing: CancellationError())
            schedulePendingDownloads()
            return
        }

        keep(try? writableStore().markCancelled(requestID: id))
    }

    func remove(id: String) throws {
        if isDownloading(id: id) {
            cancel(id: id)
        }
        try writableStore().removeTask(requestID: id)
        tasksByID[id] = nil
    }

    /// Drops a finished task once its record holds the file. Does nothing if the task
    /// has started again since.
    func removeCompletedTask(id: String) {
        guard tasksByID[id]?.status == .completed, !isDownloading(id: id) else { return }
        do {
            try writableStore().removeTask(requestID: id)
            tasksByID[id] = nil
        } catch {
            // Kept in memory and on disk; the next synchronization tries again.
        }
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
        tasksByID.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func persistedTask(id: String) -> PersistedDownloadTask? {
        tasksByID[id]
    }

    private func reloadTasks() {
        let tasks = (try? writableStore().allTasks()) ?? []
        tasksByID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The store, after writing any progress still only in memory. Every store
    /// call reads the file, changes it and writes it back, so unsaved progress
    /// has to be on disk first or that write would put the older value back.
    private func writableStore() -> DownloadTaskStateStore {
        saveUnsavedProgress()
        return stateStore
    }

    private func saveUnsavedProgress() {
        progressSave?.cancel()
        progressSave = nil
        guard !unsavedProgressIDs.isEmpty else { return }
        let tasks = unsavedProgressIDs.compactMap { tasksByID[$0] }
        unsavedProgressIDs.removeAll()
        try? stateStore.saveProgress(of: tasks)
    }

    /// Progress callbacks arrive many times a second; each used to rewrite the
    /// whole `tasks.json` on the main actor. Views read `tasksByID`, so only
    /// the copy on disk waits, for at most about a second.
    private func scheduleProgressSave() {
        guard progressSave == nil else { return }
        progressSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveUnsavedProgress()
        }
    }

    /// Records a state change the store just wrote.
    @discardableResult
    private func keep(_ task: PersistedDownloadTask?) -> PersistedDownloadTask? {
        if let task {
            tasksByID[task.id] = task
        }
        return task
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
        reloadTasks()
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
            keep(try? writableStore().markRunning(
                request: request,
                taskIdentifier: downloadTask.taskIdentifier,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                downloadedByteCount: downloadTask.countOfBytesReceived,
                expectedByteCount: expected,
                createdFromResumeData: creationMode == .resumed
            ))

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
                keep(try? writableStore().markQueued(
                    request: snapshot.request,
                    sessionIdentifier: Self.backgroundSessionIdentifier,
                    errorDescription: String(localized: "重新排队时应用已退出，将重新开始下载。"),
                    preserveQueuePosition: true
                ))
            }
            enqueue(snapshot.request)
        }

        for snapshot in snapshots where snapshot.status == .running && snapshot.queuePosition == nil {
            guard !activeRequestIDs.contains(snapshot.id),
                  activeTasks[snapshot.id] == nil else {
                continue
            }
            keep(try? writableStore().markFailed(
                requestID: snapshot.id,
                failureKind: .transient,
                errorDescription: String(localized: "后台任务已结束，可重新开始下载。"),
                resumeData: snapshot.resumeData
            ))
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

    func updateProgress(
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
        guard var task = tasksByID[requestID] else { return }
        DownloadTaskStateStore.applyProgress(
            to: &task,
            taskIdentifier: taskIdentifier,
            downloadedByteCount: downloadedByteCount,
            expectedByteCount: expectedByteCount
        )
        tasksByID[requestID] = task
        unsavedProgressIDs.insert(requestID)
        scheduleProgressSave()
    }

    func updateResumedProgress(
        requestID: String,
        taskIdentifier: Int,
        fileOffset: Int64,
        expectedByteCount: Int64
    ) {
        guard activeTasks[requestID]?.taskIdentifier == taskIdentifier,
              !finalizedTaskIDs.contains(taskIdentifier) else {
            return
        }
        keep(try? writableStore().updateResumedProgress(
            requestID: requestID,
            taskIdentifier: taskIdentifier,
            fileOffset: fileOffset,
            expectedByteCount: expectedByteCount
        ))
    }

    func completeTask(
        taskIdentifier: Int,
        request: DownloadRequest,
        file: DownloadedFile
    ) {
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: request.id) else {
            return
        }
        // If the state file can't be written, the finished file is still recorded
        // from memory; the task on disk is then settled at the next launch.
        keep((try? writableStore().markCompleted(
            request: request,
            taskIdentifier: taskIdentifier,
            sessionIdentifier: Self.backgroundSessionIdentifier,
            file: file
        )) ?? tasksByID[request.id].map { task in
            var task = task
            task.status = .completed
            task.progress = 1
            task.downloadedByteCount = file.byteCount ?? task.downloadedByteCount
            task.expectedByteCount = file.byteCount ?? task.expectedByteCount
            task.localFileURLString = file.fileURL.absoluteString
            task.errorDescription = nil
            task.completedAt = .now
            return task
        })
        completionCount += 1
        Task {
            if let sentAt = await DownloadNotifications.notifyCompleted(request: request, file: file) {
                self.keep(try? self.writableStore().markNotificationSent(requestID: request.id, sentAt: sentAt))
            }
        }
        continuationsByRequestID.removeValue(forKey: request.id)?.resume(returning: file)
        schedulePendingDownloads()
    }

    func completeTask(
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
            keep(try? writableStore().markQueued(
                request: request,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                clearResumeData: true,
                errorDescription: String(localized: "无法继续旧进度，已从头开始下载。"),
                atFront: true
            ))
            enqueue(request, atFront: true)
            schedulePendingDownloads()
            return
        }

        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: resolvedRequestID) else {
            return
        }
        let resumeData = Self.resumeData(from: resolvedError)
        let failureKind = Self.failureKind(for: resolvedError)
        keep(try? writableStore().markFailed(
            requestID: resolvedRequestID,
            failureKind: failureKind,
            errorDescription: resolvedError.localizedDescription,
            resumeData: resumeData
        ))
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
            keep(try? writableStore().markRequeuePending(requestID: requestID))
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
                keep(try? writableStore().markFailed(
                    requestID: request.id,
                    failureKind: .permanent,
                    errorDescription: error.localizedDescription,
                    resumeData: nil
                ))
                resumeContinuation(requestID: request.id, throwing: error)
            }
        }
    }

    private func startDownloadTask(for request: DownloadRequest) throws {
        let taskDescription = try Self.taskDescription(for: request)
        let resumeData = tasksByID[request.id]?.resumeData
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
        do {
            keep(try writableStore().markRunning(
                request: request,
                taskIdentifier: task.taskIdentifier,
                sessionIdentifier: Self.backgroundSessionIdentifier,
                createdFromResumeData: creationMode == .resumed
            ))
        } catch {
            finalizedTaskIDs.insert(task.taskIdentifier)
            task.cancel()
            throw error
        }
        activeTasks[request.id] = task
        activeRequestIDsInStartOrder.removeAll { $0 == request.id }
        activeRequestIDsInStartOrder.append(request.id)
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
        keep(try? writableStore().markPaused(requestID: requestID, resumeData: resumeData))
        resumeContinuation(requestID: requestID, throwing: DownloadError.paused)
        schedulePendingDownloads()
    }

    private func finishCancelledTask(taskIdentifier: Int, requestID: String) {
        guard finalizeTask(taskIdentifier: taskIdentifier, requestID: requestID) else {
            return
        }
        keep(try? writableStore().markCancelled(requestID: requestID))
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
        keep(try? writableStore().markPaused(
            requestID: requestID,
            resumeData: resumeData,
            preserveQueuePosition: true
        ))
        keep(try? writableStore().markQueued(
            request: request,
            sessionIdentifier: Self.backgroundSessionIdentifier,
            preserveQueuePosition: true
        ))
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

    static func finishBackgroundEvents(identifier: String) {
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

    nonisolated static func request(from task: URLSessionTask) -> DownloadRequest? {
        guard let description = task.taskDescription,
              let data = description.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(DownloadRequest.self, from: data)
    }
}
