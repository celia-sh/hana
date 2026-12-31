import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct AppearanceSettingsScreen: View {
    @AppStorage(SettingsKey.appearanceMode) private var appearanceMode = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.themeColor) private var themeColor = ThemeColor.defaultValue
    @AppStorage(SettingsKey.demoModeEnabled) private var demoModeEnabled = false

    var body: some View {
        Form {
            Picker(selection: $appearanceMode) {
                ForEach(AppearanceMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .tag(mode.rawValue)
                }
            } label: {
                Text("主题")
            }
            .pickerStyle(.inline)

            Picker(selection: $themeColor) {
                ForEach(ThemeColor.allCases) { theme in
                    ThemeColorOptionLabel(theme: theme)
                        .tag(theme.rawValue)
                }
            } label: {
                Text("色彩")
            }
            .pickerStyle(.inline)

            Section {
                Toggle("演示模式", isOn: $demoModeEnabled)
            } footer: {
                Text("开启后会模糊视频封面图片")
            }
        }
        .navigationTitle("外观")
    }
}

struct ThemeColorOptionLabel: View {
    let theme: ThemeColor

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(theme.color)
                .frame(width: 16, height: 16)
                .overlay {
                    Circle()
                        .stroke(.secondary.opacity(0.25), lineWidth: 1)
                }
            Text(theme.title)
        }
    }
}
