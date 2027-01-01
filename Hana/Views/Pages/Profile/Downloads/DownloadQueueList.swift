import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct DownloadQueueList: View {
    let items: [DownloadQueueRecord]
    let groupNames: [String]
    let progressProvider: (String) -> Double?
    let isDownloadingProvider: (String) -> Bool
    let onStart: (DownloadQueueRecord) -> Void
    let onPause: (DownloadQueueRecord) -> Void
    let onCancel: (DownloadQueueRecord) -> Void
    let onPlay: (DownloadQueueRecord, URL) -> Void
    let onDelete: (IndexSet) -> Void
    let onMoveGroup: (DownloadQueueRecord) -> Void
    var isEditing = false
    var selectedDownloadIDs = Set<String>()
    var onToggleSelection: (String) -> Void = { _ in }
    @AppStorage(SettingsKey.collapsedDownloadGroupIDs) private var collapsedGroupIDsRawValue = "[]"

    var body: some View {
        Group {
            if groups.isEmpty {
                Section {
                    ContentUnavailableView("暂无已下载视频", systemImage: "arrow.down.circle")
                }
            } else {
                Section {
                    ForEach(groups) { group in
                        DisclosureGroup(isExpanded: groupExpansionBinding(group.id)) {
                            if isEditing {
                                ForEach(group.items) { item in
                                    SelectableRow(
                                        isSelected: selectedDownloadIDs.contains(item.id),
                                        accessibilityLabel: item.title
                                    ) {
                                        onToggleSelection(item.id)
                                    } content: {
                                        DownloadQueueSelectionRow(
                                            item: item,
                                            progress: progressProvider(item.id),
                                            isDownloading: isDownloadingProvider(item.id)
                                        )
                                    }
                                }
                            } else {
                                ForEach(group.items) { item in
                                    DownloadQueueRow(
                                        item: item,
                                        progress: progressProvider(item.id),
                                        isDownloading: isDownloadingProvider(item.id),
                                        onStart: {
                                            onStart(item)
                                        },
                                        onPause: {
                                            onPause(item)
                                        },
                                        onCancel: {
                                            onCancel(item)
                                        },
                                        onPlay: { url in
                                            onPlay(item, url)
                                        },
                                        onMoveGroup: {
                                            onMoveGroup(item)
                                        }
                                    )
                                }
                                .onDelete { offsets in
                                    onDelete(globalOffsets(for: group, offsets: offsets))
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .lineLimit(1)
                                Text("\(group.items.count) 个文件")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: validGroupIDs, initial: true) { _, validGroupIDs in
            let prunedRawValue = DownloadGroupExpansionState.pruning(
                collapsedGroupIDsRawValue,
                validGroupIDs: validGroupIDs
            )
            if prunedRawValue != collapsedGroupIDsRawValue {
                collapsedGroupIDsRawValue = prunedRawValue
            }
        }
    }

    private var displayItems: [DownloadQueueRecord] {
        items.filter(\.shouldAppearInDownloads)
    }

    private var groups: [DownloadQueueGroup] {
        let recordsByGroup = Dictionary(grouping: displayItems) { item in
            normalizedDownloadGroupName(item.downloadGroupName)
        }
        let names = Set(groupNames).union(recordsByGroup.keys)
        return names.compactMap { groupName in
            let records = recordsByGroup[groupName, default: []]
            guard !records.isEmpty || groupName != defaultDownloadGroupName else {
                return nil
            }
            let sortedRecords = records.sorted { $0.createdAt > $1.createdAt }
            return DownloadQueueGroup(
                id: groupName,
                title: groupName,
                items: sortedRecords
            )
        }
        .sorted { lhs, rhs in
                if lhs.items.isEmpty != rhs.items.isEmpty {
                    return !lhs.items.isEmpty
                }
                let leftDate = lhs.items.map(\.createdAt).max() ?? .distantPast
                let rightDate = rhs.items.map(\.createdAt).max() ?? .distantPast
                if leftDate != rightDate {
                    return leftDate > rightDate
                }
                if lhs.title == defaultDownloadGroupName { return true }
                if rhs.title == defaultDownloadGroupName { return false }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    private var validGroupIDs: Set<String> {
        Set(groups.map(\.id))
    }

    private func groupExpansionBinding(_ id: String) -> Binding<Bool> {
        Binding {
            !DownloadGroupExpansionState.collapsedGroupIDs(from: collapsedGroupIDsRawValue).contains(id)
        } set: { isExpanded in
            var collapsedGroupIDs = DownloadGroupExpansionState.collapsedGroupIDs(
                from: collapsedGroupIDsRawValue
            )
            if isExpanded {
                collapsedGroupIDs.remove(id)
            } else {
                collapsedGroupIDs.insert(id)
            }
            collapsedGroupIDsRawValue = DownloadGroupExpansionState.rawValue(for: collapsedGroupIDs)
        }
    }

    private func globalOffsets(for group: DownloadQueueGroup, offsets: IndexSet) -> IndexSet {
        IndexSet(offsets.compactMap { groupIndex in
            let item = group.items[groupIndex]
            return items.firstIndex { $0.id == item.id }
        })
    }
}

struct DownloadQueueGroup: Identifiable {
    let id: String
    let title: String
    let items: [DownloadQueueRecord]
}

struct DownloadQueueSelectionRow: View {
    let item: DownloadQueueRecord
    let progress: Double?
    let isDownloading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 12) {
                Label(item.quality, systemImage: "slider.horizontal.3")
                Label(item.status, systemImage: statusIcon)
                if let fileSizeText {
                    Text(fileSizeText)
                }
            }
            .labelStyle(DownloadInfoLabelStyle())
            .font(.caption)
            .foregroundStyle(.secondary)

            if shouldShowProgress {
                ProgressView(value: progress ?? item.progress)
            }
        }
        .padding(.vertical, 4)
    }

    private var statusIcon: String {
        switch item.status {
        case "已完成":
            "checkmark.circle"
        case "下载中":
            "arrow.down.circle"
        case "已暂停":
            "pause.circle"
        case "暂时失败":
            "wifi.exclamationmark"
        case "下载失败":
            "exclamationmark.triangle"
        case "已取消":
            "xmark.circle"
        default:
            "clock"
        }
    }

    private var shouldShowProgress: Bool {
        item.status == "下载中" || (item.progress > 0 && item.status != "已完成" && item.status != "已取消")
    }

    private var fileSizeText: String? {
        guard item.status == "已完成" else { return nil }
        return item.errorMessage
    }
}

struct DownloadQueueRow: View {
    let item: DownloadQueueRecord
    let progress: Double?
    let isDownloading: Bool
    let onStart: () -> Void
    let onPause: () -> Void
    let onCancel: () -> Void
    let onPlay: (URL) -> Void
    let onMoveGroup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 12) {
                Label(item.quality, systemImage: "slider.horizontal.3")
                Label(item.status, systemImage: statusIcon)
                if let fileSizeText {
                    Text(fileSizeText)
                }
            }
            .labelStyle(DownloadInfoLabelStyle())
            .font(.caption)
            .foregroundStyle(.secondary)

            if shouldShowProgress {
                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView(value: item.progress)
                }
            }

            if let message = statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                if item.retryCount > 0 {
                    Text("尝试 \(item.retryCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if shouldShowStartButton {
                    Button(action: onStart) {
                        Label(startTitle, systemImage: startIcon)
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel(startTitle)
                    .disabled(isDownloading || !canStart)
                }

                if let localURL = item.existingLocalFileURL {
                    Button {
                        onPlay(localURL)
                    } label: {
                        Label("播放", systemImage: "play.circle")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel("播放")
                }

                Menu {
                    Button(action: onMoveGroup) {
                        Label("移动分组", systemImage: "folder")
                    }

                    if let localURL = item.existingLocalFileURL {
                        ShareLink(item: localURL) {
                            Label("分享文件", systemImage: "square.and.arrow.up")
                        }
                    }

                    if isDownloading {
                        Button(action: onPause) {
                            Label("暂停下载", systemImage: "pause.circle")
                        }

                        Button(role: .cancel, action: onCancel) {
                            Label("取消下载", systemImage: "xmark.circle")
                        }
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .controlSize(.regular)
        }
        .padding(.vertical, 4)
    }

    private var statusIcon: String {
        switch item.status {
        case "已完成":
            "checkmark.circle"
        case "下载中":
            "arrow.down.circle"
        case "已暂停":
            "pause.circle"
        case "暂时失败":
            "wifi.exclamationmark"
        case "下载失败":
            "exclamationmark.triangle"
        case "已取消":
            "xmark.circle"
        default:
            "clock"
        }
    }

    private var statusMessage: String? {
        guard item.status != "已完成" else { return nil }
        return item.errorMessage
    }

    private var fileSizeText: String? {
        guard item.status == "已完成" else { return nil }
        return item.errorMessage
    }

    private var shouldShowStartButton: Bool {
        canStart && !isDownloading && item.status != "已完成"
    }

    private var startTitle: String {
        switch item.status {
        case "已暂停", "暂时失败":
            "继续下载"
        case "下载失败", "已取消":
            "重新下载"
        default:
            "开始下载"
        }
    }

    private var startIcon: String {
        switch item.status {
        case "已暂停", "暂时失败":
            "play"
        case "下载失败", "已取消":
            "arrow.clockwise"
        default:
            "arrow.down"
        }
    }

    private var shouldShowProgress: Bool {
        item.status == "下载中" || (item.progress > 0 && item.status != "已完成" && item.status != "已取消")
    }

    private var canStart: Bool {
        !item.mediaURLString.hasPrefix("file://")
    }
}

struct DownloadInfoLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
                .imageScale(.small)
            configuration.title
        }
    }
}

extension DownloadQueueRecord {
    /// Also finds the file after iOS moved the app's container; see
    /// `DownloadFileLocation`.
    var existingLocalFileURL: URL? {
        guard let localFileURLString else { return nil }
        return DownloadFileLocation.existingFileURL(for: localFileURLString)
    }

    var shouldAppearInDownloads: Bool {
        status == "已完成" ? existingLocalFileURL != nil : true
    }
}
