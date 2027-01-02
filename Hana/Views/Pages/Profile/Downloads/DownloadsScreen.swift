import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct DownloadsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.warnBeforeMobileDataDownload) private var warnBeforeMobileDataDownload = true
    @Query(sort: \DownloadQueueRecord.createdAt, order: .reverse) private var queue: [DownloadQueueRecord]
    @Query(sort: \DownloadGroupRecord.name, order: .forward) private var downloadGroups: [DownloadGroupRecord]
    @State private var localPlayback: LocalVideoPlayback?
    @State private var mobileDataDownloadID: String?
    @State private var toastMessage: ToastMessage?
    @State private var alertMessage: AlertMessage?
    @State private var isCreateGroupPresented = false
    @State private var isGroupManagerPresented = false
    @State private var movingDownloadItem: DownloadQueueRecord?
    @State private var newGroupName = ""
    @State private var isSelectionModeActive = false
    @State private var selectedDownloadIDs = Set<String>()
    @State private var isSelectedDeleteConfirmationPresented = false

    var body: some View {
        content
            .navigationTitle("已下载的视频")
            .hanaToast($toastMessage)
            .hanaFeedbackAlert($alertMessage)
            .toolbar { downloadToolbar }
            .sheet(item: $localPlayback) { playback in
                LocalVideoPlayerSheet(playback: playback)
            }
            .sheet(isPresented: $isGroupManagerPresented) {
                DownloadGroupManagementSheet(
                    groupNames: downloadGroupNames,
                    onRename: renameDownloadGroup,
                    onDelete: deleteDownloadGroup
                )
            }
            .sheet(item: $movingDownloadItem) { item in
                DownloadMoveGroupSheet(
                    item: item,
                    groupNames: downloadGroupNames,
                    onMove: moveDownloadItem
                )
            }
            .alert("新建分组", isPresented: $isCreateGroupPresented) {
                TextField("分组名称", text: $newGroupName)
                Button("创建") {
                    createDownloadGroup(named: newGroupName)
                    newGroupName = ""
                }
                .disabled(typedDownloadGroupName(newGroupName) == defaultDownloadGroupName)
                Button("取消", role: .cancel) {
                    newGroupName = ""
                }
            }
            .task {
                await synchronizeDownloadRecords(showStatus: false)
                await monitorDownloadSnapshots()
            }
            .alert("当前网络可能按流量计费", isPresented: mobileDataAlertBinding) {
                Button("继续下载") {
                    continueAfterMobileDataWarning()
                }
                Button("取消", role: .cancel) {
                    mobileDataDownloadID = nil
                }
            } message: {
                Text("设置里开启了蜂窝网络下载前提醒。")
            }
            .hanaDestructiveAlert("删除所选下载记录？", isPresented: $isSelectedDeleteConfirmationPresented) {
                Button("删除 \(selectedDownloadIDs.count) 个文件", role: .destructive) {
                    deleteSelected()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会取消下载任务，并删除已经下载的本地文件。")
            }
    }

    @ViewBuilder
    private var content: some View {
        if visibleDownloadQueue.isEmpty {
            ContentUnavailableView {
                Label("暂无已下载视频", systemImage: "arrow.down.circle")
            } description: {
                Text("已下载或扫描到的本地视频会显示在这里。")
            } actions: {
                Button(action: scanLocalDownloads) {
                    Label("扫描本地文件", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            downloadList
        }
    }

    private var downloadList: some View {
        List {
            DownloadQueueList(
                items: queue,
                groupNames: downloadGroupNames,
                progressProvider: progress(for:),
                isDownloadingProvider: isDownloading(id:),
                onStart: startDownloadAction,
                onPause: pauseDownload,
                onCancel: cancelDownload,
                onPlay: playLocalFile,
                onDelete: delete,
                onMoveGroup: { item in
                    movingDownloadItem = item
                },
                isEditing: isEditing,
                selectedDownloadIDs: selectedDownloadIDs,
                onToggleSelection: toggleSelection
            )
        }
    }

    @ToolbarContentBuilder
    private var downloadToolbar: some ToolbarContent {
        if !visibleDownloadQueue.isEmpty {
            ToolbarItemGroup(placement: .primaryAction) {
                if isEditing {
                    ToolbarIconButton(title: "退出选择", systemImage: "xmark", action: toggleEditMode)

                    ToolbarIconButton(
                        title: areAllVisibleDownloadsSelected ? "取消全选" : "全选",
                        systemImage: areAllVisibleDownloadsSelected ? "circle" : "checkmark.circle"
                    ) {
                        toggleAll()
                    }
                    .disabled(visibleDownloadQueue.isEmpty)

                    ToolbarIconButton(title: "删除所选 \(selectedDownloadIDs.count)", systemImage: "trash", role: .destructive) {
                        isSelectedDeleteConfirmationPresented = true
                    }
                    .disabled(selectedDownloadIDs.isEmpty)
                } else {
                    Button {
                        newGroupName = ""
                        isCreateGroupPresented = true
                    } label: {
                        Label("新建分组", systemImage: "folder.badge.plus")
                    }

                    Button {
                        isGroupManagerPresented = true
                    } label: {
                        Label("分组管理", systemImage: "folder")
                    }
                    .disabled(queue.isEmpty && downloadGroupNames.count <= 1)

                    Button(action: toggleEditMode) {
                        Label("选择", systemImage: "checklist")
                    }

                    Button(action: scanLocalDownloads) {
                        Label("扫描本地文件", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private func progress(for id: String) -> Double? {
        services.downloadClient.progress(for: id)
    }

    private func isDownloading(id: String) -> Bool {
        services.downloadClient.isDownloading(id: id)
    }

    private var isEditing: Bool {
        isSelectionModeActive
    }

    private var visibleDownloadQueue: [DownloadQueueRecord] {
        queue.filter(\.shouldAppearInDownloads)
    }

    private var areAllVisibleDownloadsSelected: Bool {
        let ids = Set(visibleDownloadQueue.map(\.id))
        return !ids.isEmpty && selectedDownloadIDs.isSuperset(of: ids)
    }

    private func toggleEditMode() {
        withAnimation(.smooth(duration: 0.2)) {
            if isSelectionModeActive {
                isSelectionModeActive = false
                selectedDownloadIDs.removeAll()
            } else {
                isSelectionModeActive = true
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedDownloadIDs.contains(id) {
            selectedDownloadIDs.remove(id)
        } else {
            selectedDownloadIDs.insert(id)
        }
    }

    private func toggleAll() {
        let ids = Set(visibleDownloadQueue.map(\.id))
        if selectedDownloadIDs.isSuperset(of: ids) {
            selectedDownloadIDs.subtract(ids)
        } else {
            selectedDownloadIDs.formUnion(ids)
        }
    }

    private func startDownloadAction(_ item: DownloadQueueRecord) {
        guard !item.mediaURLString.hasPrefix("file://") else {
            alertMessage = .error(String(localized: "本地文件没有远程下载地址。"))
            return
        }
        if shouldConfirmMobileDataDownload {
            mobileDataDownloadID = item.id
            return
        }
        Task { await startDownload(item) }
    }

    private func playLocalFile(item: DownloadQueueRecord, url: URL) {
        localPlayback = LocalVideoPlayback(fileURL: url, title: item.title)
    }

    private func startDownload(_ item: DownloadQueueRecord) async {
        await DownloadStarter.start(
            item,
            downloadClient: services.downloadClient,
            siteSession: services.siteSession,
            modelContext: modelContext
        )
    }

    private func monitorDownloadSnapshots() async {
        while !Task.isCancelled {
            let snapshotsByID = Dictionary(
                uniqueKeysWithValues: services.downloadClient.persistedTasks().map { ($0.id, $0) }
            )
            var changed = false
            for item in queue {
                guard let snapshot = snapshotsByID[item.id] else {
                    continue
                }
                let isCurrent = item.backgroundTaskUpdatedAt == snapshot.updatedAt
                    && item.backgroundTaskIdentifier == snapshot.taskIdentifier
                    && item.progress == snapshot.progress
                    && item.localFileURLString == snapshot.localFileURLString
                    && item.completionNotificationSentAt == snapshot.notificationSentAt
                    && item.downloadStatus == DownloadRecordSynchronizer.downloadStatus(for: snapshot)
                guard !isCurrent else {
                    continue
                }
                DownloadRecordSynchronizer.apply(snapshot, to: item)
                changed = true
            }
            if changed {
                try? modelContext.save()
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func pauseDownload(_ item: DownloadQueueRecord) {
        services.downloadClient.pause(id: item.id)
        if let snapshot = services.downloadClient.persistedTask(id: item.id) {
            DownloadRecordSynchronizer.apply(snapshot, to: item)
        }
        try? modelContext.save()
    }

    private func cancelDownload(_ item: DownloadQueueRecord) {
        services.downloadClient.cancel(id: item.id)
        if let snapshot = services.downloadClient.persistedTask(id: item.id) {
            DownloadRecordSynchronizer.apply(snapshot, to: item)
        }
        try? modelContext.save()
    }

    private func delete(_ offsets: IndexSet) {
        delete(items: offsets.compactMap { index in
            queue.indices.contains(index) ? queue[index] : nil
        })
    }

    private func deleteSelected() {
        let selectedItems = queue.filter { selectedDownloadIDs.contains($0.id) }
        delete(items: selectedItems)
        selectedDownloadIDs.removeAll()
        isSelectionModeActive = false
    }

    private func delete(items: [DownloadQueueRecord]) {
        var firstError: Error?
        for item in items {
            do {
                try services.downloadClient.remove(id: item.id)
            } catch {
                firstError = firstError ?? error
            }

            let localURL = localFileURL(for: item)
            modelContext.delete(item)

            if let localURL {
                do {
                    try services.downloadClient.deleteLocalDownload(fileURL: localURL)
                } catch {
                    firstError = firstError ?? error
                }
            }
        }
        do {
            try modelContext.save()
        } catch {
            firstError = firstError ?? error
        }
        if let firstError {
            alertMessage = .error(firstError.localizedDescription)
        }
    }

    private var downloadGroupNames: [String] {
        var names = Set(downloadGroups.map { normalizedDownloadGroupName($0.name) })
        names.formUnion(queue.map { normalizedDownloadGroupName($0.downloadGroupName) })
        names.insert(defaultDownloadGroupName)
        return names.sorted { lhs, rhs in
            if lhs == defaultDownloadGroupName { return true }
            if rhs == defaultDownloadGroupName { return false }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
    }

    private func createDownloadGroup(named rawName: String) {
        let name = typedDownloadGroupName(rawName)
        guard name != defaultDownloadGroupName else {
            alertMessage = .error(String(localized: "默认分组已存在"))
            return
        }
        guard !downloadGroupNames.contains(name) else {
            alertMessage = .error(String(localized: "\(name) 已存在"))
            return
        }
        modelContext.insert(DownloadGroupRecord(name: name))
        try? modelContext.save()
        toastMessage = .success(String(localized: "已创建分组 \(name)"))
    }

    private func moveDownloadItem(_ item: DownloadQueueRecord, to groupName: String) {
        item.downloadGroupName = normalizedDownloadGroupName(groupName)
        try? modelContext.save()
        toastMessage = .success(String(localized: "已移动到 \(downloadGroupTitle(item.downloadGroupName))"))
    }

    private func renameDownloadGroup(from oldName: String, to newName: String) {
        let oldName = normalizedDownloadGroupName(oldName)
        let newName = typedDownloadGroupName(newName)
        guard oldName != newName else { return }
        for item in queue where normalizedDownloadGroupName(item.downloadGroupName) == oldName {
            item.downloadGroupName = newName
        }
        if let oldRecord = downloadGroups.first(where: { normalizedDownloadGroupName($0.name) == oldName }) {
            modelContext.delete(oldRecord)
        }
        if newName != defaultDownloadGroupName,
           !downloadGroups.contains(where: { normalizedDownloadGroupName($0.name) == newName }) {
            modelContext.insert(DownloadGroupRecord(name: newName))
        }
        try? modelContext.save()
        toastMessage = .success(String(localized: "已重命名为 \(downloadGroupTitle(newName))"))
    }

    private func deleteDownloadGroup(_ name: String) {
        let name = normalizedDownloadGroupName(name)
        for item in queue where normalizedDownloadGroupName(item.downloadGroupName) == name {
            item.downloadGroupName = defaultDownloadGroupName
        }
        if let record = downloadGroups.first(where: { normalizedDownloadGroupName($0.name) == name }) {
            modelContext.delete(record)
        }
        try? modelContext.save()
        toastMessage = .success(String(localized: "已把 \(name) 中的视频移到默认分组"))
    }

    private func localFileURL(for item: DownloadQueueRecord) -> URL? {
        if let url = item.existingLocalFileURL {
            return url
        }
        guard let localFileURLString = item.localFileURLString,
              let url = URL(string: localFileURLString) else {
            return nil
        }
        return url
    }

    private var shouldConfirmMobileDataDownload: Bool {
        warnBeforeMobileDataDownload && services.networkMonitor.shouldTreatAsMetered
    }

    private var mobileDataAlertBinding: Binding<Bool> {
        Binding {
            mobileDataDownloadID != nil
        } set: { isPresented in
            if !isPresented {
                mobileDataDownloadID = nil
            }
        }
    }

    private func continueAfterMobileDataWarning() {
        guard let id = mobileDataDownloadID else { return }
        mobileDataDownloadID = nil
        guard let item = queue.first(where: { $0.id == id }) else { return }
        Task { await startDownload(item) }
    }

    private func scanLocalDownloads() {
        Task {
            await synchronizeDownloadRecords(showStatus: true)
        }
    }

    private func synchronizeDownloadRecords(showStatus: Bool) async {
        let localFileResult = Result { try services.downloadClient.localDownloads() }
        await DownloadRecordSynchronizer.synchronize(
            downloadClient: services.downloadClient,
            modelContext: modelContext,
            records: queue
        )

        guard showStatus else { return }
        switch localFileResult {
        case .success(let files) where files.isEmpty:
            toastMessage = .info(String(localized: "没有发现本地下载文件。"))
        case .success(let files):
            toastMessage = .success(String(localized: "已同步 \(files.count) 个本地文件。"))
        case .failure(let error):
            alertMessage = .error(error.localizedDescription)
        }
    }

}
