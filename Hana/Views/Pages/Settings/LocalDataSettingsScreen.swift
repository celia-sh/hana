import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct LocalDataSettingsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(DisciplineModeStore.self) private var disciplineModeStore
    @Environment(\.hanaReloadServices) private var reloadServices
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SearchHistoryRecord.createdAt, order: .reverse) private var searchHistory: [SearchHistoryRecord]
    @Query(sort: \AdvancedSearchHistoryRecord.createdAt, order: .reverse) private var advancedSearchHistory: [AdvancedSearchHistoryRecord]
    @Query(sort: \WatchHistoryRecord.watchDate, order: .reverse) private var watchHistory: [WatchHistoryRecord]
    @Query(sort: \DownloadQueueRecord.createdAt, order: .reverse) private var downloadQueue: [DownloadQueueRecord]
    @Query(sort: \HKeyframeRecord.updatedAt, order: .reverse) private var hKeyframeRecords: [HKeyframeRecord]
    @State private var pendingDeletion: LocalDataDeletionTarget?
    @State private var toastMessage: ToastMessage?
    @State private var alertMessage: AlertMessage?
    @State private var exportDocument: BackupDocument?
    @State private var isExporterPresented = false
    @State private var isImporterPresented = false
    @State private var isProcessingBackup = false

    var body: some View {
        Form {
            Section("备份与恢复") {
                Button {
                    prepareBackupExport()
                } label: {
                    Label("导出备份", systemImage: "square.and.arrow.up")
                }
                .disabled(isProcessingBackup)

                Button {
                    isImporterPresented = true
                } label: {
                    Label("恢复备份", systemImage: "square.and.arrow.down")
                }
                .disabled(isProcessingBackup)

                if isProcessingBackup {
                    HStack {
                        ProgressView()
                        Text("处理中")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("数据管理") {
                LocalDataDeletionButton(
                    title: String(localized: "删除观看历史"),
                    systemImage: "clock.arrow.circlepath",
                    count: watchHistory.count,
                    target: .watchHistory,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: String(localized: "删除搜索历史"),
                    systemImage: "magnifyingglass",
                    // Each search writes a record to both tables; count what the search tab lists.
                    count: advancedSearchHistory.count,
                    target: .searchHistory,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: String(localized: "删除下载记录与文件"),
                    systemImage: "arrow.down.circle",
                    count: downloadQueue.count,
                    target: .downloads,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: String(localized: "删除 HKeyframes"),
                    systemImage: "bookmark",
                    count: hKeyframeRecords.count,
                    target: .hKeyframes,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: String(localized: "删除全部本地数据"),
                    systemImage: "trash",
                    count: totalRecordCount,
                    target: .all,
                    pendingDeletion: $pendingDeletion
                )
            }

        }
        .navigationTitle("本地数据")
        .hanaToast($toastMessage)
        .hanaFeedbackAlert($alertMessage)
        .fileExporter(
            isPresented: $isExporterPresented,
            document: exportDocument,
            contentType: .hanaBackup,
            defaultFilename: backupFilename
        ) { result in
            handleBackupExport(result)
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: BackupDocument.readableContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleBackupImport(result)
        }
        .hanaDestructiveAlert(
            pendingDeletion?.confirmationTitle ?? String(localized: "删除数据"),
            isPresented: deletionDialogBinding
        ) {
            if let pendingDeletion {
                Button(pendingDeletion.actionTitle, role: .destructive) {
                    delete(pendingDeletion)
                }
            }
            Button("取消", role: .cancel) {
                pendingDeletion = nil
            }
        } message: {
            if let pendingDeletion {
                Text(pendingDeletion.confirmationMessage)
            }
        }
    }

    private var totalRecordCount: Int {
        watchHistory.count
            + advancedSearchHistory.count
            + downloadQueue.count
            + hKeyframeRecords.count
    }

    private var backupFilename: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "Hana-Backup-\(formatter.string(from: .now)).hanabackup"
    }

    private var deletionDialogBinding: Binding<Bool> {
        Binding {
            pendingDeletion != nil
        } set: { isPresented in
            if !isPresented {
                pendingDeletion = nil
            }
        }
    }

    private func delete(_ target: LocalDataDeletionTarget) {
        var downloadDeletionError: Error?
        do {
            switch target {
            case .watchHistory:
                watchHistory.forEach(modelContext.delete)
            case .searchHistory:
                searchHistory.forEach(modelContext.delete)
                advancedSearchHistory.forEach(modelContext.delete)
            case .downloads:
                downloadDeletionError = deleteDownloads()
            case .hKeyframes:
                hKeyframeRecords.forEach(modelContext.delete)
            case .all:
                downloadDeletionError = deleteDownloads()
                watchHistory.forEach(modelContext.delete)
                searchHistory.forEach(modelContext.delete)
                advancedSearchHistory.forEach(modelContext.delete)
                hKeyframeRecords.forEach(modelContext.delete)
            }
            try modelContext.save()
            pendingDeletion = nil
            if let downloadDeletionError {
                let prefix = target == .all ? String(localized: "其他本地数据已删除；") : ""
                let message =
                    String(localized: "\(prefix)部分下载文件未能删除，相关下载记录已保留：")
                    + downloadDeletionError.localizedDescription
                alertMessage = .error(message)
            } else {
                toastMessage = .success(String(localized: "\(target.title)已删除"))
            }
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func prepareBackupExport() {
        isProcessingBackup = true
        Task {
            defer { isProcessingBackup = false }
            do {
                let archive = try BackupService.makeArchive(modelContext: modelContext)
                let data = try await BackupCodec.shared.encode(archive)
                exportDocument = BackupDocument(data: data)
                isExporterPresented = true
            } catch is CancellationError {
                return
            } catch {
                alertMessage = .error(error.localizedDescription)
            }
        }
    }

    private func handleBackupExport(_ result: Result<URL, Error>) {
        exportDocument = nil
        switch result {
        case .success:
            toastMessage = .success(String(localized: "备份已导出"))
        case .failure(let error) where isUserCancellation(error):
            break
        case .failure(let error):
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func handleBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error) where isUserCancellation(error):
            return
        case .failure(let error):
            alertMessage = .error(error.localizedDescription)
            return
        case .success(let urls):
            guard let url = urls.first else { return }
            restoreBackup(from: url)
        }
    }

    private func restoreBackup(from url: URL) {
        isProcessingBackup = true
        Task {
            defer { isProcessingBackup = false }
            do {
                guard !services.downloadClient.hasActiveDownloads else {
                    throw BackupError.activeDownloads
                }
                let previousBaseURL = services.httpClient.baseURL
                let archive = try await BackupCodec.shared.readArchive(from: url)
                let summary = try BackupService.importArchive(
                    archive,
                    modelContext: modelContext
                )
                let records = try modelContext.fetch(FetchDescriptor<DownloadQueueRecord>())
                await DownloadRecordSynchronizer.synchronize(
                    downloadClient: services.downloadClient,
                    modelContext: modelContext,
                    records: records
                )
                disciplineModeStore.reload()
                if let normalizedBaseURL = SiteBaseURL.normalized(archive.settings.siteBaseURL),
                   let restoredBaseURL = URL(string: normalizedBaseURL),
                   restoredBaseURL != previousBaseURL {
                    reloadServices(restoredBaseURL)
                }
                toastMessage = .success(summary.message)
            } catch is CancellationError {
                return
            } catch {
                alertMessage = .error(error.localizedDescription)
            }
        }
    }

    private func isUserCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }

    private func deleteDownloads() -> Error? {
        var firstError: Error?
        for item in downloadQueue {
            if let url = item.existingLocalFileURL
                ?? item.localFileURLString.flatMap(URL.init(string:)) {
                do {
                    try services.downloadClient.deleteLocalDownload(fileURL: url)
                } catch {
                    firstError = firstError ?? error
                    continue
                }
            }
            // Removing, not just cancelling, so no task is left to bring the record back.
            try? services.downloadClient.remove(id: item.id)
            modelContext.delete(item)
        }
        return firstError
    }
}

enum LocalDataDeletionTarget: Identifiable, Equatable {
    case watchHistory
    case searchHistory
    case downloads
    case hKeyframes
    case all

    var id: String { title }

    var title: String {
        switch self {
        case .watchHistory:
            String(localized: "观看历史")
        case .searchHistory:
            String(localized: "搜索历史")
        case .downloads:
            String(localized: "下载记录与文件")
        case .hKeyframes:
            "HKeyframes"
        case .all:
            String(localized: "全部本地数据")
        }
    }

    var confirmationTitle: String {
        String(localized: "确认删除\(title)")
    }

    var confirmationMessage: String {
        switch self {
        case .downloads:
            String(localized: "会删除下载记录，并尝试删除本地视频文件。")
        case .hKeyframes:
            String(localized: "会删除本机保存的 HKeyframes。")
        case .all:
            String(localized: "会删除观看历史、搜索历史、下载记录、HKeyframes，并尝试删除本地视频文件。")
        default:
            String(localized: "该操作只影响本机保存的数据。")
        }
    }

    var actionTitle: String {
        String(localized: "删除\(title)")
    }
}

struct LocalDataDeletionButton: View {
    let title: String
    let systemImage: String
    let count: Int
    let target: LocalDataDeletionTarget
    @Binding var pendingDeletion: LocalDataDeletionTarget?

    var body: some View {
        Button(role: .destructive) {
            pendingDeletion = target
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Text("\(count)")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(count == 0)
    }
}
