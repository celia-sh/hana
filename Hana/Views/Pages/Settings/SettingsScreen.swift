import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct SettingsScreen: View {
    @AppStorage(SettingsKey.appearanceMode) private var appearanceMode = AppearanceMode.system.rawValue
#if !os(macOS)
    @AppStorage(SettingsKey.themeColor) private var themeColor = ThemeColor.defaultValue
#endif

    var body: some View {
        themedContent
    }

    @ViewBuilder
    private var themedContent: some View {
#if os(macOS)
        macThemedContent
#else
        mobileThemedContent
#endif
    }

#if os(macOS)
    @ViewBuilder
    private var macThemedContent: some View {
        content
            .onAppear {
                applyMacOSAppearance(appAppearanceMode)
            }
            .onChange(of: appAppearanceMode) { _, mode in
                applyMacOSAppearance(mode)
            }
    }

    private func applyMacOSAppearance(_ mode: AppearanceMode) {
        mode.applyToApplication()
    }
#else
    @ViewBuilder
    private var mobileThemedContent: some View {
        let baseContent = content
            .tint(appThemeColor)
            .accentColor(appThemeColor)

        if let colorScheme = appAppearanceMode.colorScheme {
            baseContent.preferredColorScheme(colorScheme)
        } else {
            baseContent
        }
    }
#endif

    @ViewBuilder
    private var content: some View {
#if os(macOS)
        MacSettingsScreen()
#else
        MobileSettingsScreen()
#endif
    }

    private var appAppearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceMode) ?? .system
    }

#if !os(macOS)
    private var appThemeColor: Color {
        (ThemeColor(rawValue: themeColor) ?? .pink).color
    }
#endif
}

struct MobileSettingsScreen: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    PlaybackSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .playback)
                }
                NavigationLink {
                    HKeyframeSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .hKeyframes)
                }
                NavigationLink {
                    DownloadSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .downloads)
                }
                NavigationLink {
                    AppearanceSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .appearance)
                }
                NavigationLink {
                    NetworkSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .network)
                }
                NavigationLink {
                    LocalDataSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .localData)
                }
                NavigationLink {
                    AboutSettingsScreen()
                } label: {
                    SettingsNavigationRow(category: .about)
                }
            }
        }
        .navigationTitle("设置")
    }
}

extension View {
    /// Title (and back button on pushed pages) for a page in the macOS settings
    /// window. Does nothing on iOS.
    func macSettingsPageChrome(_ title: LocalizedStringKey, isSubpage: Bool = false) -> some View {
        macSettingsPageChrome(title: Text(title), isSubpage: isSubpage)
    }

    @_disfavoredOverload
    func macSettingsPageChrome(_ title: String, isSubpage: Bool = false) -> some View {
        macSettingsPageChrome(title: Text(verbatim: title), isSubpage: isSubpage)
    }

    @ViewBuilder
    private func macSettingsPageChrome(title: Text, isSubpage: Bool) -> some View {
#if os(macOS)
        modifier(MacSettingsPageChrome(title: title, isSubpage: isSubpage))
#else
        self
#endif
    }
}
