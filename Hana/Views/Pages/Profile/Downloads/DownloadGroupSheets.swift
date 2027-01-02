import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct DownloadMoveGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: DownloadQueueRecord
    let groupNames: [String]
    let onMove: (DownloadQueueRecord, String) -> Void
    @State private var selectedGroupName: String

    init(
        item: DownloadQueueRecord,
        groupNames: [String],
        onMove: @escaping (DownloadQueueRecord, String) -> Void
    ) {
        self.item = item
        self.groupNames = groupNames
        self.onMove = onMove
        _selectedGroupName = State(initialValue: normalizedDownloadGroupName(item.downloadGroupName))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("视频") {
                    Text(item.title)
                    LabeledContent("当前分组", value: downloadGroupTitle(normalizedDownloadGroupName(item.downloadGroupName)))
                }

                Section("已有分组") {
                    Picker("移动到", selection: $selectedGroupName) {
                        ForEach(groupNames, id: \.self) { name in
                            Text(downloadGroupTitle(name)).tag(name)
                        }
                    }
                }
            }
            .hanaSheetChrome(title: String(localized: "移动分组"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetActionButton(title: "取消", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetActionButton(title: "保存", systemImage: "checkmark") {
                        onMove(item, selectedGroupName)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct DownloadGroupManagementSheet: View {
    @Environment(\.dismiss) private var dismiss
    let groupNames: [String]
    let onRename: (String, String) -> Void
    let onDelete: (String) -> Void
    @State private var renamingGroupName: String?
    @State private var renameText = ""
    @State private var deletingGroupName: String?

    var body: some View {
        NavigationStack {
            List {
                Section("分组") {
                    ForEach(groupNames, id: \.self) { name in
                        HStack {
                            Label(downloadGroupTitle(name), systemImage: "folder")
                            Spacer()
                            Menu {
                                Button {
                                    renamingGroupName = name
                                    renameText = downloadGroupTitle(name)
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }

                                Button(role: .destructive) {
                                    deletingGroupName = name
                                } label: {
                                    Label("移回默认分组", systemImage: "arrow.uturn.backward")
                                }
                                .disabled(name == defaultDownloadGroupName)
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                        }
                    }
                }
            }
            .hanaSheetChrome(title: String(localized: "分组管理"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetActionButton(title: "完成", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert("重命名分组", isPresented: renameAlertBinding) {
                TextField("分组名称", text: $renameText)
                Button("保存") {
                    guard let renamingGroupName else { return }
                    onRename(renamingGroupName, renameText)
                    self.renamingGroupName = nil
                }
                Button("取消", role: .cancel) {
                    renamingGroupName = nil
                }
            }
            .hanaDestructiveAlert("把该分组内的视频移回默认分组？", isPresented: deleteConfirmationBinding) {
                Button("移回默认分组", role: .destructive) {
                    guard let deletingGroupName else { return }
                    onDelete(deletingGroupName)
                    self.deletingGroupName = nil
                }
                Button("取消", role: .cancel) {
                    deletingGroupName = nil
                }
            }
        }
    }

    private var renameAlertBinding: Binding<Bool> {
        Binding {
            renamingGroupName != nil
        } set: { isPresented in
            if !isPresented {
                renamingGroupName = nil
            }
        }
    }

    private var deleteConfirmationBinding: Binding<Bool> {
        Binding {
            deletingGroupName != nil
        } set: { isPresented in
            if !isPresented {
                deletingGroupName = nil
            }
        }
    }
}

func normalizedDownloadGroupName(_ value: String?) -> String {
    value?.nilIfEmpty ?? defaultDownloadGroupName
}

/// The stored name for a group name the user typed. Typing the default group's shown
/// title ("Default" in English) means the default group. Only for typed text: stored
/// names must not depend on the UI language.
func typedDownloadGroupName(_ value: String) -> String {
    let name = normalizedDownloadGroupName(value)
    return name == downloadGroupTitle(defaultDownloadGroupName) ? defaultDownloadGroupName : name
}
