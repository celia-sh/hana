import Foundation
import SwiftData

@MainActor
enum DownloadRecordSynchronizer {
    static func synchronize(
        downloadClient: DownloadClient,
        modelContext: ModelContext,
        records: [DownloadQueueRecord]
    ) async {
        await downloadClient.restoreBackgroundTasks()

        var records = records
        let engineTasks = syncEngineTasks(
            downloadClient: downloadClient,
            modelContext: modelContext,
            records: &records
        )
        var changed = engineTasks.changed
        let localDownloads: [LocalDownload]? = if downloadClient.externalDirectoryAccessError == nil {
            try? downloadClient.localDownloads()
        } else {
            nil
        }
        if let localDownloads {
            changed = importLocalDownloads(
                files: localDownloads,
                modelContext: modelContext,
                records: &records
            ) || changed
            changed = deleteDuplicateRecords(
                downloadClient: downloadClient,
                modelContext: modelContext,
                records: &records
            ) || changed
            changed = deleteMissingCompletedRecords(
                modelContext: modelContext,
                records: &records
            ) || changed
        }

        commit(
            changed: changed,
            completedTaskIDs: engineTasks.completedTaskIDs,
            downloadClient: downloadClient,
            modelContext: modelContext
        )
    }

    /// Writes downloads the engine finished into their records, then lets the engine
    /// drop those tasks. Called when a download finishes while the app runs.
    static func recordCompletedDownloads(
        downloadClient: DownloadClient,
        modelContext: ModelContext
    ) {
        guard downloadClient.persistedTasks().contains(where: { $0.status == .completed }),
              var records = try? modelContext.fetch(FetchDescriptor<DownloadQueueRecord>()) else {
            return
        }
        // Only finished tasks: relinking other tasks to records stays with the full
        // synchronization at launch and scan, as before.
        let engineTasks = syncEngineTasks(
            downloadClient: downloadClient,
            modelContext: modelContext,
            records: &records,
            completedOnly: true
        )
        commit(
            changed: engineTasks.changed,
            completedTaskIDs: engineTasks.completedTaskIDs,
            downloadClient: downloadClient,
            modelContext: modelContext
        )
    }

    /// Saves, and only once the records hold the finished files removes those tasks
    /// from the engine; if the save fails the tasks stay and the next run retries.
    private static func commit(
        changed: Bool,
        completedTaskIDs: [String],
        downloadClient: DownloadClient,
        modelContext: ModelContext
    ) {
        if changed {
            do {
                try modelContext.save()
            } catch {
                return
            }
        }
        for id in completedTaskIDs {
            downloadClient.removeCompletedTask(id: id)
        }
    }

    /// Adds a download from the detail page, replacing the records for the same video
    /// and quality. Their tasks go with them, so none is left to attach itself to the
    /// new record later; a task with the new record's ID (same address) carries over.
    static func replaceRecords(
        with record: DownloadQueueRecord,
        downloadClient: DownloadClient,
        modelContext: ModelContext
    ) {
        let videoCode = record.videoCode
        let quality = record.quality
        let sameVideoAndQuality = #Predicate<DownloadQueueRecord> { item in
            item.videoCode == videoCode && item.quality == quality
        }
        let replaced = (try? modelContext.fetch(FetchDescriptor(predicate: sameVideoAndQuality))) ?? []
        for old in replaced where old.id != record.id {
            try? downloadClient.remove(id: old.id)
        }
        try? modelContext.delete(model: DownloadQueueRecord.self, where: sameVideoAndQuality)
        modelContext.insert(record)
        try? modelContext.save()
    }

    /// Gives every engine task a record (matching by ID, then by video and quality) and
    /// writes finished ones into it. The transfer state itself stays in the engine.
    ///
    /// Two unfinished tasks for one video and quality mean one was left by a record that
    /// was replaced (builds before `replaceRecords` kept them); the newer one stays with
    /// the record and the other is removed, instead of the leftover taking the record over.
    static func syncEngineTasks(
        downloadClient: DownloadClient,
        modelContext: ModelContext,
        records: inout [DownloadQueueRecord],
        completedOnly: Bool = false
    ) -> (changed: Bool, completedTaskIDs: [String]) {
        var changed = false
        var completedTaskIDs: [String] = []
        var supersededTaskIDs = Set<String>()
        for task in downloadClient.persistedTasks() where !completedOnly || task.status == .completed {
            guard !supersededTaskIDs.contains(task.id) else { continue }
            let request = task.request
            let idMatch = records.first { $0.id == task.id }
            let keyMatch = idMatch == nil
                ? records.first { downloadRecordKey(videoCode: $0.videoCode, quality: $0.quality) == downloadRecordKey(videoCode: request.videoCode, quality: request.quality) }
                : nil
            if let keyMatch,
               task.status != .completed,
               let ownTask = downloadClient.persistedTask(id: keyMatch.id),
               !supersededTaskIDs.contains(ownTask.id) {
                if ownTask.createdAt >= task.createdAt {
                    supersededTaskIDs.insert(task.id)
                    continue
                }
                supersededTaskIDs.insert(ownTask.id)
            }
            let record: DownloadQueueRecord
            if let existing = idMatch ?? keyMatch {
                record = existing
                changed = update(&existing.id, to: task.id) || changed
                changed = update(&existing.title, to: request.title) || changed
                changed = update(&existing.coverURLString, to: request.coverURLString ?? existing.coverURLString) || changed
                changed = update(&existing.mediaURLString, to: request.mediaURL.absoluteString) || changed
            } else {
                record = DownloadQueueRecord(
                    videoCode: request.videoCode,
                    title: request.title,
                    coverURLString: request.coverURLString,
                    quality: request.quality,
                    mediaURLString: request.mediaURL.absoluteString,
                    createdAt: task.createdAt
                )
                record.id = task.id
                modelContext.insert(record)
                records.append(record)
                changed = true
            }

            guard task.status == .completed else { continue }
            record.downloadStatus = .completed
            record.localFileURLString = task.localFileURLString
            record.completedAt = task.completedAt ?? record.completedAt ?? .now
            record.progress = 1
            record.errorMessage = nil
            record.downloadedByteCount = task.downloadedByteCount
            record.expectedByteCount = task.expectedByteCount
            completedTaskIDs.append(task.id)
            changed = true
        }
        for id in supersededTaskIDs {
            try? downloadClient.remove(id: id)
        }
        return (changed || !supersededTaskIDs.isEmpty, completedTaskIDs)
    }

    private static func update<Value: Equatable>(_ value: inout Value, to newValue: Value) -> Bool {
        guard value != newValue else { return false }
        value = newValue
        return true
    }

    @discardableResult
    static func importLocalDownloads(
        files: [LocalDownload],
        modelContext: ModelContext,
        records: inout [DownloadQueueRecord]
    ) -> Bool {
        guard !files.isEmpty else {
            return false
        }

        let knownTitles = Dictionary(grouping: records, by: \.videoCode)
            .compactMapValues { $0.first?.title }
        let knownCovers = Dictionary(grouping: records, by: \.videoCode)
            .compactMapValues { $0.first?.coverURLString }
        var changed = false

        for file in files {
            let matches = matchingRecords(for: file, records: records)
            if let existing = preferredRecord(for: file, records: matches) {
                apply(file, to: existing)
                let duplicateIDs = Set(matches.map(\.id).filter { $0 != existing.id })
                for duplicate in matches where duplicate.id != existing.id {
                    modelContext.delete(duplicate)
                }
                if !duplicateIDs.isEmpty {
                    records.removeAll { duplicateIDs.contains($0.id) }
                }
                changed = true
                continue
            }

            let record = DownloadQueueRecord(
                videoCode: file.videoCode,
                title: file.title ?? knownTitles[file.videoCode] ?? file.videoCode,
                coverURLString: file.coverURLString ?? knownCovers[file.videoCode],
                quality: file.quality,
                mediaURLString: file.sourceURLString ?? file.fileURL.absoluteString,
                status: .completed
            )
            record.localFileURLString = file.fileURL.absoluteString
            record.completedAt = file.completedAt ?? .now
            record.progress = 1
            record.downloadedByteCount = file.byteCount
            record.expectedByteCount = file.byteCount
            modelContext.insert(record)
            records.append(record)
            changed = true
        }

        return changed
    }

    private static func matchingRecords(
        for file: LocalDownload,
        records: [DownloadQueueRecord]
    ) -> [DownloadQueueRecord] {
        let fileKey = downloadRecordKey(videoCode: file.videoCode, quality: file.quality)
        return records.filter { record in
            downloadRecordKey(videoCode: record.videoCode, quality: record.quality) == fileKey
        }
    }

    private static func preferredRecord(
        for file: LocalDownload,
        records: [DownloadQueueRecord]
    ) -> DownloadQueueRecord? {
        records.max { lhs, rhs in
            recordScore(lhs, for: file) < recordScore(rhs, for: file)
        }
    }

    private static func recordScore(_ record: DownloadQueueRecord, for file: LocalDownload) -> Int {
        if record.localFileURLString == file.fileURL.absoluteString {
            return 4
        }
        if let sourceURLString = file.sourceURLString, record.mediaURLString == sourceURLString {
            return 3
        }
        if record.mediaURLString == file.fileURL.absoluteString {
            return 2
        }
        if record.downloadStatus == .completed {
            return 1
        }
        return 0
    }

    private static func apply(_ file: LocalDownload, to record: DownloadQueueRecord) {
        record.title = file.title ?? record.title
        record.coverURLString = file.coverURLString ?? record.coverURLString
        record.mediaURLString = file.sourceURLString ?? record.mediaURLString
        record.localFileURLString = file.fileURL.absoluteString
        record.downloadStatus = .completed
        record.completedAt = file.completedAt ?? record.completedAt ?? .now
        record.progress = 1
        record.errorMessage = nil
        record.downloadedByteCount = file.byteCount ?? record.downloadedByteCount
        record.expectedByteCount = file.byteCount ?? record.expectedByteCount
    }

    private static func deleteDuplicateRecords(
        downloadClient: DownloadClient,
        modelContext: ModelContext,
        records: inout [DownloadQueueRecord]
    ) -> Bool {
        var changed = false
        let groupedRecords = Dictionary(grouping: records) { record in
            downloadRecordKey(videoCode: record.videoCode, quality: record.quality)
        }

        for group in groupedRecords.values where group.count > 1 {
            guard let keptRecord = group.max(by: { lhs, rhs in
                duplicateRecordScore(lhs, task: downloadClient.persistedTask(id: lhs.id))
                    < duplicateRecordScore(rhs, task: downloadClient.persistedTask(id: rhs.id))
            }) else { continue }
            let duplicates = group.filter { $0.id != keptRecord.id }
            merge(duplicates, into: keptRecord)
            for duplicate in duplicates {
                modelContext.delete(duplicate)
            }
            let duplicateIDs = Set(duplicates.map(\.id))
            records.removeAll { duplicateIDs.contains($0.id) }
            changed = true
        }

        return changed
    }

    private static func deleteMissingCompletedRecords(
        modelContext: ModelContext,
        records: inout [DownloadQueueRecord]
    ) -> Bool {
        let missingRecords = records.filter { record in
            record.downloadStatus == .completed && record.existingLocalFileURL == nil
        }
        guard !missingRecords.isEmpty else { return false }

        for record in missingRecords {
            modelContext.delete(record)
        }
        let missingIDs = Set(missingRecords.map(\.id))
        records.removeAll { missingIDs.contains($0.id) }
        return true
    }

    private static func duplicateRecordScore(
        _ record: DownloadQueueRecord,
        task: PersistedDownloadTask?
    ) -> Int {
        var score = 0
        if record.downloadStatus == .completed {
            score += 100
        }
        if record.existingLocalFileURL != nil {
            score += 50
        }
        if !record.mediaURLString.hasPrefix("file://") {
            score += 20
        }
        if task?.taskIdentifier != nil {
            score += 10
        }
        score += Int(min((task?.progress ?? record.progress) * 9, 9))
        return score
    }

    private static func merge(_ records: [DownloadQueueRecord], into keptRecord: DownloadQueueRecord) {
        for record in records {
            if keptRecord.coverURLString == nil {
                keptRecord.coverURLString = record.coverURLString
            }
            if keptRecord.mediaURLString.hasPrefix("file://"), !record.mediaURLString.hasPrefix("file://") {
                keptRecord.mediaURLString = record.mediaURLString
            }
            if keptRecord.localFileURLString == nil {
                keptRecord.localFileURLString = record.localFileURLString
            }
            if keptRecord.completedAt == nil {
                keptRecord.completedAt = record.completedAt
            }
            if keptRecord.errorMessage == nil {
                keptRecord.errorMessage = record.errorMessage
            }
            keptRecord.downloadedByteCount = keptRecord.downloadedByteCount ?? record.downloadedByteCount
            keptRecord.expectedByteCount = keptRecord.expectedByteCount ?? record.expectedByteCount
            if keptRecord.downloadGroupName == defaultDownloadGroupName, record.downloadGroupName != defaultDownloadGroupName {
                keptRecord.downloadGroupName = record.downloadGroupName
            }
            keptRecord.createdAt = min(keptRecord.createdAt, record.createdAt)
        }
    }

    private static func downloadRecordKey(videoCode: String, quality: String) -> String {
        "\(videoCode.trimmingCharacters(in: .whitespacesAndNewlines))|\(quality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }
}
