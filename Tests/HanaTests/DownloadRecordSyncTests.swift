import Foundation
import SwiftData
import Testing
@testable import Hana

@MainActor
@Suite("Download records and engine tasks", .serialized)
struct DownloadRecordSyncTests {
    @Test("the list shows the task's transfer state until the record is finished")
    func displayStateFollowsTask() {
        let record = makeRecord(id: "shown")
        let snapshot = makeTask(id: record.id, status: .paused)

        let paused = DownloadItemState(record: record, task: snapshot)
        #expect(paused.status == .paused)
        #expect(paused.progress == 0.5)
        #expect(paused.byteCountText != nil)
        #expect(paused.message == "error")
        #expect(paused.shouldShowProgress)
        #expect(paused.localFileURLString == nil)

        var cancelled = snapshot
        cancelled.status = .cancelled
        #expect(DownloadItemState(record: record, task: cancelled).message == nil)

        var completed = snapshot
        completed.status = .completed
        completed.localFileURLString = "file:///tmp/shown.mp4"
        let finishing = DownloadItemState(record: record, task: completed)
        #expect(finishing.status == .completed)
        #expect(finishing.message == nil)
        #expect(finishing.localFileURLString == "file:///tmp/shown.mp4")
        #expect(!finishing.shouldShowProgress)

        record.downloadStatus = .completed
        record.localFileURLString = "file:///tmp/record.mp4"
        record.downloadedByteCount = 10
        record.errorMessage = "stale"
        var running = snapshot
        running.status = .running
        let finished = DownloadItemState(record: record, task: running)
        #expect(finished.status == .completed)
        #expect(finished.message == nil)
        #expect(finished.localFileURLString == "file:///tmp/record.mp4")
        #expect(finished.downloadedByteCount == 10)
    }

    @Test("without a task the list shows the record, and an old running copy as interrupted")
    func displayStateWithoutTask() {
        let restored = makeRecord(id: "restored")
        restored.errorMessage = "refresh"
        let waiting = DownloadItemState(record: restored, task: nil)
        #expect(waiting.status == .waiting)
        #expect(waiting.message == "refresh")
        #expect(!waiting.shouldShowProgress)

        let legacy = makeRecord(id: "legacy")
        legacy.downloadStatus = .downloading
        legacy.progress = 0.4
        let interrupted = DownloadItemState(record: legacy, task: nil)
        #expect(interrupted.status == .interrupted)
        #expect(interrupted.message == String(localized: "后台任务已结束，可重新开始下载。"))
        #expect(interrupted.progress == 0.4)
    }

    @Test("a finished task is written into its record and then dropped from the engine")
    func completedTaskMovesIntoRecord() async throws {
        let environment = try makeEnvironment()
        defer { environment.cleanup() }
        let store = DownloadTaskStateStore(stateDirectoryURL: environment.rootURL)
        let finishedRequest = request(id: "finished")
        let heldRequest = request(id: "held")
        let fileURL = environment.rootURL.appending(path: "finished.mp4")
        _ = try store.markQueued(request: finishedRequest, sessionIdentifier: "test")
        _ = try store.markRunning(request: finishedRequest, taskIdentifier: 1, sessionIdentifier: "test")
        _ = try store.markCompleted(
            request: finishedRequest,
            taskIdentifier: 1,
            sessionIdentifier: "test",
            file: DownloadedFile(fileURL: fileURL, byteCount: 1234)
        )
        _ = try store.markQueued(request: heldRequest, sessionIdentifier: "test")
        _ = try store.markPaused(requestID: heldRequest.id, resumeData: Data([1]))
        let orphanRequest = request(id: "orphan")
        _ = try store.markQueued(request: orphanRequest, sessionIdentifier: "test")
        _ = try store.markPaused(requestID: orphanRequest.id, resumeData: Data([1]))

        await environment.client.restoreBackgroundTasks()
        #expect(environment.client.persistedTask(id: finishedRequest.id)?.status == .completed)
        #expect(environment.client.persistedTask(id: heldRequest.id)?.status == .paused)

        let context = environment.container.mainContext
        let heldRecord = makeRecord(id: heldRequest.id, request: heldRequest)
        context.insert(heldRecord)
        try context.save()

        DownloadRecordSynchronizer.recordCompletedDownloads(
            downloadClient: environment.client,
            modelContext: context
        )

        let records = try context.fetch(FetchDescriptor<DownloadQueueRecord>())
        let finishedRecord = try #require(records.first { $0.id == finishedRequest.id })
        #expect(finishedRecord.downloadStatus == .completed)
        #expect(finishedRecord.localFileURLString == fileURL.absoluteString)
        #expect(finishedRecord.completedAt != nil)
        #expect(finishedRecord.downloadedByteCount == 1234)
        #expect(environment.client.persistedTask(id: finishedRequest.id) == nil)
        #expect(try store.task(id: finishedRequest.id) == nil)
        // Unfinished tasks without a record wait for the full synchronization.
        #expect(!records.contains { $0.id == orphanRequest.id })

        // The paused task stays in the engine and is not copied into its record.
        #expect(heldRecord.downloadStatus == .waiting)
        #expect(heldRecord.progress == 0)
        environment.client.removeCompletedTask(id: heldRequest.id)
        #expect(environment.client.persistedTask(id: heldRequest.id)?.status == .paused)
        #expect(try store.task(id: heldRequest.id)?.status == .paused)
        #expect(DownloadItemState(record: heldRecord, task: environment.client.persistedTask(id: heldRecord.id)).status == .paused)
    }

    @Test("a task takes over the record for the same video and quality")
    func taskAdoptsRecordWithOldURL() async throws {
        let environment = try makeEnvironment()
        defer { environment.cleanup() }
        let store = DownloadTaskStateStore(stateDirectoryURL: environment.rootURL)
        let newRequest = request(id: "video-new")
        _ = try store.markQueued(request: newRequest, sessionIdentifier: "test")
        _ = try store.markPaused(requestID: newRequest.id, resumeData: Data([1]))
        await environment.client.restoreBackgroundTasks()

        let context = environment.container.mainContext
        let oldRecord = DownloadQueueRecord(
            videoCode: newRequest.videoCode,
            title: "Old title",
            coverURLString: nil,
            quality: newRequest.quality,
            mediaURLString: "https://downloads.test/expired.mp4"
        )
        context.insert(oldRecord)
        try context.save()
        var records = [oldRecord]

        let result = DownloadRecordSynchronizer.syncEngineTasks(
            downloadClient: environment.client,
            modelContext: context,
            records: &records
        )

        #expect(result.changed)
        #expect(result.completedTaskIDs.isEmpty)
        #expect(records.count == 1)
        #expect(oldRecord.id == newRequest.id)
        #expect(oldRecord.title == newRequest.title)
        #expect(oldRecord.mediaURLString == newRequest.mediaURL.absoluteString)
    }

    @Test("adding a download again replaces the old record and its task, unless the address is the same")
    func replacingRecordRemovesItsTask() async throws {
        let environment = try makeEnvironment()
        defer { environment.cleanup() }
        let store = DownloadTaskStateStore(stateDirectoryURL: environment.rootURL)
        let oldRequest = request(id: "old-address", videoCode: "shared")
        let keptRequest = request(id: "same-address", videoCode: "kept")
        for request in [oldRequest, keptRequest] {
            _ = try store.markQueued(request: request, sessionIdentifier: "test")
            _ = try store.markPaused(requestID: request.id, resumeData: Data([1]))
        }
        await environment.client.restoreBackgroundTasks()
        let context = environment.container.mainContext
        context.insert(makeRecord(id: oldRequest.id, request: oldRequest))
        context.insert(makeRecord(id: keptRequest.id, request: keptRequest))
        try context.save()

        let newRecord = makeRecord(id: "new-address", request: request(id: "new-address", videoCode: "shared"))
        DownloadRecordSynchronizer.replaceRecords(
            with: newRecord,
            downloadClient: environment.client,
            modelContext: context
        )
        DownloadRecordSynchronizer.replaceRecords(
            with: makeRecord(id: keptRequest.id, request: keptRequest),
            downloadClient: environment.client,
            modelContext: context
        )

        let ids = Set(try context.fetch(FetchDescriptor<DownloadQueueRecord>()).map(\.id))
        #expect(ids == ["new-address", keptRequest.id])
        #expect(environment.client.persistedTask(id: oldRequest.id) == nil)
        #expect(try store.task(id: oldRequest.id) == nil)
        #expect(environment.client.persistedTask(id: keptRequest.id)?.resumeData == Data([1]))
    }

    @Test("of two tasks left for one video and quality, the newer one keeps the record", arguments: [false, true])
    func leftoverTaskDoesNotTakeOverRecord(recordHasNewerTask: Bool) async throws {
        let environment = try makeEnvironment()
        defer { environment.cleanup() }
        let store = DownloadTaskStateStore(stateDirectoryURL: environment.rootURL)
        let older = request(id: "older", videoCode: "shared")
        let newer = request(id: "newer", videoCode: "shared")
        for request in [older, newer] {
            _ = try store.markQueued(request: request, sessionIdentifier: "test")
            _ = try store.markPaused(requestID: request.id, resumeData: Data([1]))
            try await Task.sleep(for: .milliseconds(1100)) // dates in tasks.json keep whole seconds
        }
        await environment.client.restoreBackgroundTasks()
        let context = environment.container.mainContext
        let recordRequest = recordHasNewerTask ? newer : older
        let record = makeRecord(id: recordRequest.id, request: recordRequest)
        context.insert(record)
        try context.save()
        var records = [record]

        _ = DownloadRecordSynchronizer.syncEngineTasks(
            downloadClient: environment.client,
            modelContext: context,
            records: &records
        )

        #expect(records.count == 1)
        #expect(record.id == newer.id)
        #expect(environment.client.persistedTask(id: newer.id) != nil)
        #expect(environment.client.persistedTask(id: older.id) == nil)
        #expect(try store.task(id: older.id) == nil)
    }

    private func request(id: String, videoCode: String? = nil) -> DownloadRequest {
        DownloadRequest(
            id: id,
            videoCode: videoCode ?? "video-\(id)",
            title: "Title \(id)",
            coverURLString: nil,
            quality: "720P",
            mediaURL: URL(string: "https://downloads.test/\(id).mp4")!
        )
    }

    private func makeRecord(id: String, request: DownloadRequest? = nil) -> DownloadQueueRecord {
        let request = request ?? self.request(id: id)
        let record = DownloadQueueRecord(
            videoCode: request.videoCode,
            title: request.title,
            coverURLString: nil,
            quality: request.quality,
            mediaURLString: request.mediaURL.absoluteString
        )
        record.id = id
        return record
    }

    private func makeTask(id: String, status: DownloadTaskStatus) -> PersistedDownloadTask {
        PersistedDownloadTask(
            id: id,
            request: request(id: id),
            sessionIdentifier: "test",
            taskIdentifier: nil,
            status: status,
            progress: 0.5,
            downloadedByteCount: 50,
            expectedByteCount: 100,
            localFileURLString: nil,
            errorDescription: "error",
            createdAt: .now,
            updatedAt: .now,
            completedAt: nil,
            notificationSentAt: nil
        )
    }

    private func makeEnvironment() throws -> SyncEnvironment {
        let rootURL = FileManager.default.temporaryDirectory
            .appending(path: "HanaDownloadSyncTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suiteName = "HanaDownloadSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let httpClient = HTTPClient(
            baseURL: URL(string: "https://downloads.test/")!,
            sessionCookieStore: SessionCookieStore(
                credentialStore: SyncTestCredentialStore(),
                defaults: defaults
            )
        )
        let client = DownloadClient(
            httpClient: httpClient,
            defaults: defaults,
            downloadsRootURL: rootURL,
            sessionConfiguration: .ephemeral,
            backgroundTasksProvider: { [] }
        )
        let schema = Schema([DownloadQueueRecord.self, DownloadGroupRecord.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        return SyncEnvironment(
            client: client,
            container: container,
            defaults: defaults,
            rootURL: rootURL,
            suiteName: suiteName
        )
    }
}

private struct SyncTestCredentialStore: CredentialStore {
    func data(for account: String) throws -> Data? { nil }
    func set(_ data: Data, for account: String) throws {}
    func removeData(for account: String) throws {}
}

@MainActor
private struct SyncEnvironment {
    let client: DownloadClient
    let container: ModelContainer
    let defaults: UserDefaults
    let rootURL: URL
    let suiteName: String

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: rootURL)
    }
}
