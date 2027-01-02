import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

#if os(macOS)
struct MacSettingsScreen: View {
    @State private var selection = MacSettingsCategory.general

    var body: some View {
        // A fixed sidebar beside the detail rather than NavigationSplitView. Settings
        // always shows its categories (as System Settings does), and the split view
        // couldn't hold that: its divider still collapsed the sidebar with the toggle
        // removed, and forcing it open again widened the window each time.
        HStack(spacing: 0) {
            List(selection: $selection) {
                Section {
                    settingsSidebarItem(.general)
                    settingsSidebarItem(.playback)
                }

                Section {
                    settingsSidebarItem(.hKeyframes)
                    settingsSidebarItem(.downloads)
                    settingsSidebarItem(.network)
                    settingsSidebarItem(.localData)
                }

                Section {
                    settingsSidebarItem(.about)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: MacSettingsPageChrome.sidebarWidth)
            // The rows start below the title bar; the sidebar material runs up
            // under it, as a split view sidebar's does.
            .background {
                MacSidebarMaterial()
                    .ignoresSafeArea(.container, edges: .top)
            }

            Divider()
                .ignoresSafeArea(.container, edges: .top)

            NavigationStack {
                settingsDetail(for: selection)
                    .formStyle(.grouped)
                    // Grouped forms on macOS don't reserve an icon column, so labels with
                    // wider or narrower symbols started their text at different x.
                    .labelReservedIconWidth(22)
                    .macSettingsPageChrome(selection.title)
            }
            .frame(maxWidth: .infinity)
            .id(selection)
        }
        .frame(minWidth: 680, minHeight: 600)
    }

    private func settingsSidebarItem(_ category: MacSettingsCategory) -> some View {
        Label(category.title, systemImage: category.systemImage)
            .tag(category)
            .labelStyle(MacSettingsSidebarLabelStyle(tint: category.tint, iconSize: category.iconSize))
    }

    @ViewBuilder
    private func settingsDetail(for category: MacSettingsCategory) -> some View {
        switch category {
        case .general:
            MacGeneralSettingsScreen()
        case .playback:
            PlaybackSettingsScreen()
        case .hKeyframes:
            HKeyframeSettingsScreen()
        case .downloads:
            DownloadSettingsScreen()
        case .network:
            NetworkSettingsScreen()
        case .localData:
            LocalDataSettingsScreen()
        case .about:
            AboutSettingsScreen()
        }
    }
}

enum MacSettingsCategory: String, CaseIterable, Identifiable {
    case general
    case playback
    case hKeyframes
    case downloads
    case network
    case localData
    case about

    var id: String { rawValue }

    var title: String {
        settingsCategory.title
    }

    var systemImage: String {
        settingsCategory.systemImage
    }

    var tint: Color {
        settingsCategory.tint
    }

    var iconSize: CGFloat {
        switch self {
        case .playback:
            12
        case .about:
            13
        case .general, .hKeyframes, .downloads, .network, .localData:
            14
        }
    }

    private var settingsCategory: SettingsCategory {
        switch self {
        case .general:
            .general
        case .playback:
            .playback
        case .hKeyframes:
            .hKeyframes
        case .downloads:
            .downloads
        case .network:
            .network
        case .localData:
            .localData
        case .about:
            .about
        }
    }
}

struct MacSidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// The settings window has one toolbar across both columns, so the system would put
/// a page's title and back button right after the window buttons, over the sidebar.
/// Each settings page draws them itself over the detail column instead.
struct MacSettingsPageChrome: ViewModifier {
    static let sidebarWidth: CGFloat = 180
    /// Where the toolbar's leading items start: past the window buttons.
    private static let windowButtonsWidth: CGFloat = 78

    let title: Text
    let isSubpage: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .toolbar(removing: .title)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 8) {
                        if isSubpage {
                            Button("返回", systemImage: "chevron.left") {
                                dismiss()
                            }
                            .labelStyle(.iconOnly)
                        }
                        title
                            .font(.headline)
                    }
                    .padding(.leading, Self.sidebarWidth - Self.windowButtonsWidth)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

struct MacSettingsSidebarLabelStyle: LabelStyle {
    let tint: Color
    let iconSize: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .drawingGroup()

            configuration.title
        }
    }
}

struct MacGeneralSettingsScreen: View {
    @AppStorage(SettingsKey.appearanceMode) private var appearanceMode = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.demoModeEnabled) private var demoModeEnabled = false

    var body: some View {
        Form {
            Section("外观") {
                MacSettingsOptionPicker(
                    title: String(localized: "主题"),
                    options: AppearanceMode.allCases,
                    selection: appearanceModeBinding,
                    animateSelection: false
                ) { mode, isSelected in
                    MacAppearanceModePreview(mode: mode, isSelected: isSelected)
                } label: { mode, _ in
                    mode.title
                }

                Toggle(isOn: $demoModeEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("演示模式")
                        Text("开启后会模糊视频封面")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("常规")
    }

    private var appearanceModeBinding: Binding<AppearanceMode> {
        Binding {
            AppearanceMode(rawValue: appearanceMode) ?? .system
        } set: { mode in
            appearanceMode = mode.rawValue
            mode.applyToApplication()
        }
    }
}

struct MacSettingsOptionPicker<Option: Hashable, Content: View>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let animateSelection: Bool
    let content: (Option, Bool) -> Content
    let label: (Option, Bool) -> String?

    init(
        title: String,
        options: [Option],
        selection: Binding<Option>,
        animateSelection: Bool = true,
        @ViewBuilder content: @escaping (Option, Bool) -> Content,
        label: @escaping (Option, Bool) -> String?
    ) {
        self.title = title
        self.options = options
        _selection = selection
        self.animateSelection = animateSelection
        self.content = content
        self.label = label
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)

            Spacer(minLength: 20)

            HStack(alignment: .top, spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isSelected = selection == option
                    let labelText = label(option, isSelected)

                    Button {
                        updateSelection(option)
                    } label: {
                        VStack(spacing: 4) {
                            content(option, isSelected)

                            Text(labelText ?? "")
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .frame(minHeight: 16)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(labelText ?? "")
                    .accessibilityValue(isSelected ? "已选择" : "未选择")
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func updateSelection(_ option: Option) {
        if animateSelection {
            withAnimation(.easeInOut(duration: 0.2)) {
                selection = option
            }
        } else {
            selection = option
        }
    }
}

struct MacAppearanceModePreview: View {
    let mode: AppearanceMode
    let isSelected: Bool

    var body: some View {
        ZStack {
            switch mode {
            case .system:
                // One diagonal across the whole picture: the light window over the
                // dark one. Splitting the background and each pane on their own
                // diagonals left three cuts that didn't line up.
                window(isDark: true)
                    .overlay {
                        window(isDark: false)
                            .mask(MacDiagonalAppearancePreviewShape())
                    }
            case .light:
                window(isDark: false)
            case .dark:
                window(isDark: true)
            }

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 3)
        }
        .frame(width: 100, height: 64)
    }

    private func window(isDark: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isDark ? Color.black.opacity(0.8) : Color.white)

            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.14) : Color.gray.opacity(0.18))
                    .frame(width: 30, height: 46)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.08) : Color.gray.opacity(0.08))
                    .frame(width: 48, height: 46)
            }
        }
        .frame(width: 100, height: 64)
    }
}

struct MacDiagonalAppearancePreviewShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

#endif
