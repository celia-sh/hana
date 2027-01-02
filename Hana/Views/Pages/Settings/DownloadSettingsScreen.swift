import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct DownloadSettingsScreen: View {
    @Environment(AppServices.self) private var services
    @AppStorage(SettingsKey.defaultDownloadQuality) private var defaultDownloadQuality = VideoQualityPreference.defaultValue.rawValue
    @AppStorage(SettingsKey.downloadConcurrency) private var downloadConcurrency = 2
    @AppStorage(SettingsKey.startDownloadsImmediately) private var startDownloadsImmediately = true
    @AppStorage(SettingsKey.warnBeforeMobileDataDownload) private var warnBeforeMobileDataDownload = true
    @State private var downloadDirectoryName = DownloadDirectoryPreference.displayName()
    @State private var isDirectoryImporterPresented = false
    @State private var toastMessage: ToastMessage?
    @State private var alertMessage: AlertMessage?

    var body: some View {
        Form {
            Section("任务") {
                Picker(selection: defaultDownloadQualityBinding) {
                    ForEach(VideoQualityPreference.allCases) { quality in
                        Text(quality.title).tag(quality.rawValue)
                    }
                } label: {
                    Label("下载偏好", systemImage: "arrow.down.circle")
                }
                Stepper(value: $downloadConcurrency, in: 1...5) {
                    LabeledContent {
                        Text("\(downloadConcurrency)")
                    } label: {
                        Label("同时下载", systemImage: "number")
                    }
                }
                Toggle(isOn: $startDownloadsImmediately) {
                    Label("加入后立刻下载", systemImage: "bolt.fill")
                }
            }

            Section("网络") {
                Toggle(isOn: $warnBeforeMobileDataDownload) {
                    Label("蜂窝网络下载前提醒", systemImage: "antenna.radiowaves.left.and.right")
                }
            }

            Section("目录") {
                LabeledContent {
                    Text(downloadDirectoryName)
                } label: {
                    Label("位置", systemImage: "folder")
                }

                Button {
                    isDirectoryImporterPresented = true
                } label: {
                    Label("选择外部目录", systemImage: "folder.badge.plus")
                }

                Button {
                    exportDownloadsToExternalDirectory()
                } label: {
                    Label("导出到外部目录", systemImage: "square.and.arrow.up")
                }
                .disabled(!DownloadDirectoryPreference.hasExternalDirectoryBookmark())

                Button {
                    importDownloadsFromExternalDirectory()
                } label: {
                    Label("从外部目录导入", systemImage: "square.and.arrow.down")
                }
                .disabled(!DownloadDirectoryPreference.hasExternalDirectoryBookmark())

                Button(role: .destructive) {
                    useApplicationDownloadDirectory()
                } label: {
                    Label("使用应用目录", systemImage: "internaldrive")
                }
            }
        }
        .navigationTitle("下载")
        .hanaToast($toastMessage)
        .hanaFeedbackAlert($alertMessage)
        .fileImporter(
            isPresented: $isDirectoryImporterPresented,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            handleDownloadDirectoryImport(result)
        }
        .onAppear {
            refreshDownloadDirectoryName()
        }
        .onChange(of: downloadConcurrency) { _, _ in
            services.downloadClient.downloadConcurrencyDidChange()
        }
    }

    private func handleDownloadDirectoryImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            guard didStartAccessing else {
                throw DownloadDirectoryError.accessDenied
            }
            defer {
                url.stopAccessingSecurityScopedResource()
            }
            try DownloadDirectoryPreference.saveExternalDirectory(url)
            try services.downloadClient.refreshExternalDirectoryAccess()
            refreshDownloadDirectoryName()
            toastMessage = .success(String(localized: "已选择 \(url.lastPathComponent)"))
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func useApplicationDownloadDirectory() {
        DownloadDirectoryPreference.clear()
        do {
            try services.downloadClient.refreshExternalDirectoryAccess()
            refreshDownloadDirectoryName()
            toastMessage = .success(String(localized: "已改回应用目录"))
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private var defaultDownloadQualityBinding: Binding<String> {
        Binding {
            VideoQualityPreference.normalizedRawValue(defaultDownloadQuality)
        } set: { newValue in
            defaultDownloadQuality = newValue
        }
    }

    private func exportDownloadsToExternalDirectory() {
        do {
            let count = try services.downloadClient.exportDownloadsToExternalDirectory()
            toastMessage = count > 0
                ? .success(String(localized: "已导出 \(count) 个文件"))
                : .info(String(localized: "应用目录中没有可导出的下载文件"))
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func importDownloadsFromExternalDirectory() {
        do {
            let count = try services.downloadClient.importDownloadsFromExternalDirectory()
            toastMessage = count > 0
                ? .success(String(localized: "已导入 \(count) 个文件"))
                : .info(String(localized: "外部目录中没有可导入的下载文件"))
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func refreshDownloadDirectoryName() {
        do {
            downloadDirectoryName = try DownloadDirectoryPreference.resolvedExternalDirectory()?.lastPathComponent ?? String(localized: "应用目录")
        } catch {
            downloadDirectoryName = String(localized: "需要重新选择")
            alertMessage = .error(error.localizedDescription)
        }
    }
}
