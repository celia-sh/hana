import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct AboutSettingsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.autoCheckForUpdates) private var autoCheckForUpdates = true
    @AppStorage(SettingsKey.updateLinkDestination) private var updateLinkDestination = UpdateLinkDestination.defaultValue
    @State private var toastMessage: ToastMessage?
    @State private var alertMessage: AlertMessage?
    @State private var availableUpdate: AvailableUpdate?

    var body: some View {
        Form {
            Section {
                SettingsAppFooter()
                    .contentShape(Rectangle())
                    .onLongPressGesture {
                        let displayVersion = SettingsAppFooter.displayVersionText
                        guard !displayVersion.isEmpty else { return }
                        Pasteboard.string = displayVersion
                        toastMessage = .info(String(localized: "已复制版本号"))
                    }
            }

            Section {
                Toggle(isOn: $autoCheckForUpdates) {
                    Label("自动检查", systemImage: "arrow.triangle.2.circlepath")
                }

#if os(iOS)
                Picker(selection: $updateLinkDestination) {
                    ForEach(UpdateLinkDestination.allCases) { destination in
                        Text(destination.title).tag(destination.rawValue)
                    }
                } label: {
                    Label("打开方式", systemImage: "arrow.up.forward.app")
                }
#endif

                Button {
                    Task { await checkForUpdates() }
                } label: {
                    if services.updateChecker.isChecking {
                        Label("检查中", systemImage: "hourglass")
                    } else {
                        Label("检查更新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(services.updateChecker.isChecking)
            } header: {
                Text("更新")
            } footer: {
                Text(updateFooterText)
            }

            Section("项目") {
                Button {
                    openURL(UpdateChecker.repositoryURL)
                } label: {
                    Label("GitHub 仓库", systemImage: "chevron.left.forwardslash.chevron.right")
                }

                Button {
                    openURL(UpdateChecker.releasesURL)
                } label: {
                    Label("Releases 页面", systemImage: "tag")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("关于")
        .hanaToast($toastMessage)
        .hanaFeedbackAlert($alertMessage)
        .hanaUpdateAlert(update: $availableUpdate)
    }

    private var updateFooterText: String {
#if os(iOS)
        String(localized: "开启后，应用会每天检查更新。选择侧载工具时，发现新版可跳转对应 App。")
#else
        String(localized: "开启后，应用会每天检查更新。")
#endif
    }

    private func checkForUpdates() async {
        do {
            let result = try await services.updateChecker.checkManually()
            switch result {
            case .updateAvailable(let update):
                availableUpdate = update
            case .upToDate:
                toastMessage = .success(String(localized: "已是最新版本"))
            case .noRelease:
                alertMessage = AlertMessage(title: String(localized: "暂无 Release"), message: String(localized: "GitHub 上还没有可用于检查的正式 Release。"))
            }
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }
}
