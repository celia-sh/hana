import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct SettingsScreen: View {
    @AppStorage(HanaSettingsKey.appearanceMode) private var appearanceMode = HanaAppearanceMode.system.rawValue
#if !os(macOS)
    @AppStorage(HanaSettingsKey.themeColor) private var themeColor = HanaThemeColor.defaultValue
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

    private func applyMacOSAppearance(_ mode: HanaAppearanceMode) {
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

    private var appAppearanceMode: HanaAppearanceMode {
        HanaAppearanceMode(rawValue: appearanceMode) ?? .system
    }

#if !os(macOS)
    private var appThemeColor: Color {
        (HanaThemeColor(rawValue: themeColor) ?? .pink).color
    }
#endif
}

private struct MobileSettingsScreen: View {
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
    @ViewBuilder
    func macSettingsPageChrome(_ title: String, isSubpage: Bool = false) -> some View {
#if os(macOS)
        modifier(MacSettingsPageChrome(title: title, isSubpage: isSubpage))
#else
        self
#endif
    }
}

#if os(macOS)
private struct MacSettingsScreen: View {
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

private enum MacSettingsCategory: String, CaseIterable, Identifiable {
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

private struct MacSidebarMaterial: NSViewRepresentable {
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
private struct MacSettingsPageChrome: ViewModifier {
    static let sidebarWidth: CGFloat = 180
    /// Where the toolbar's leading items start: past the window buttons.
    private static let windowButtonsWidth: CGFloat = 78

    let title: String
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
                        Text(title)
                            .font(.headline)
                    }
                    .padding(.leading, Self.sidebarWidth - Self.windowButtonsWidth)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

private struct MacSettingsSidebarLabelStyle: LabelStyle {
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

private struct MacGeneralSettingsScreen: View {
    @AppStorage(HanaSettingsKey.appearanceMode) private var appearanceMode = HanaAppearanceMode.system.rawValue
    @AppStorage(HanaSettingsKey.demoModeEnabled) private var demoModeEnabled = false

    var body: some View {
        Form {
            Section("外观") {
                MacSettingsOptionPicker(
                    title: "主题",
                    options: HanaAppearanceMode.allCases,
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

    private var appearanceModeBinding: Binding<HanaAppearanceMode> {
        Binding {
            HanaAppearanceMode(rawValue: appearanceMode) ?? .system
        } set: { mode in
            appearanceMode = mode.rawValue
            mode.applyToApplication()
        }
    }
}

private struct MacSettingsOptionPicker<Option: Hashable, Content: View>: View {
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

private struct MacAppearanceModePreview: View {
    let mode: HanaAppearanceMode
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

private struct MacDiagonalAppearancePreviewShape: Shape {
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

private struct AboutSettingsScreen: View {
    @Environment(HanaServices.self) private var services
    @Environment(\.openURL) private var openURL
    @AppStorage(HanaSettingsKey.autoCheckForUpdates) private var autoCheckForUpdates = true
    @AppStorage(HanaSettingsKey.updateLinkDestination) private var updateLinkDestination = HanaUpdateLinkDestination.defaultValue
    @State private var toastMessage: HanaToastMessage?
    @State private var alertMessage: HanaAlertMessage?
    @State private var availableUpdate: HanaAvailableUpdate?

    var body: some View {
        Form {
            Section {
                SettingsAppFooter()
                    .contentShape(Rectangle())
                    .onLongPressGesture {
                        let displayVersion = SettingsAppFooter.displayVersionText
                        guard !displayVersion.isEmpty else { return }
                        HanaPasteboard.string = displayVersion
                        toastMessage = .info("已复制版本号")
                    }
            }

            Section {
                Toggle(isOn: $autoCheckForUpdates) {
                    Label("自动检查", systemImage: "arrow.triangle.2.circlepath")
                }

#if os(iOS)
                Picker(selection: $updateLinkDestination) {
                    ForEach(HanaUpdateLinkDestination.allCases) { destination in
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
                    openURL(HanaUpdateChecker.websiteURL)
                } label: {
                    Label("项目网站", systemImage: "safari")
                }

                Button {
                    openURL(HanaUpdateChecker.repositoryURL)
                } label: {
                    Label("GitHub 仓库", systemImage: "chevron.left.forwardslash.chevron.right")
                }

                Button {
                    openURL(HanaUpdateChecker.releasesURL)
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
        "开启后，应用会每天检查更新。选择侧载工具时，发现新版可跳转对应 App。"
#else
        "开启后，应用会每天检查更新。"
#endif
    }

    private func checkForUpdates() async {
        do {
            let result = try await services.updateChecker.checkManually()
            switch result {
            case .updateAvailable(let update):
                availableUpdate = update
            case .upToDate:
                toastMessage = .success("已是最新版本")
            case .noRelease:
                alertMessage = HanaAlertMessage(title: "暂无 Release", message: "GitHub 上还没有可用于检查的正式 Release。")
            }
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }
}

private struct SettingsNavigationRow: View {
    let category: SettingsCategory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(category.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .foregroundStyle(.primary)
                Text(category.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private enum SettingsCategory {
    case general
    case playback
    case hKeyframes
    case downloads
    case appearance
    case network
    case localData
    case about

    var title: String {
        switch self {
        case .general:
            "常规"
        case .playback:
            "播放"
        case .hKeyframes:
            "HKeyframes"
        case .downloads:
            "下载"
        case .appearance:
            "外观"
        case .network:
            "网络与站点"
        case .localData:
            "本地数据"
        case .about:
            "关于"
        }
    }

    var description: String {
        switch self {
        case .general:
            "主题、色彩和演示模式"
        case .playback:
            "清晰度、字幕、手势和播放记录"
        case .hKeyframes:
            "播放提醒、共享关键帧和本地管理"
        case .downloads:
            "下载质量、并发、网络提醒和目录"
        case .appearance:
            "跟随系统，或固定浅色、深色"
        case .network:
            "站点地址、代理、测速和验证"
        case .localData:
            "查看数量，删除本机保存的记录"
        case .about:
            "版本、更新检查和项目页面"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            "gearshape"
        case .playback:
            "play.rectangle"
        case .hKeyframes:
            "bookmark"
        case .downloads:
            "arrow.down.circle"
        case .appearance:
            "circle.lefthalf.filled"
        case .network:
            "network"
        case .localData:
            "internaldrive"
        case .about:
            "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general:
            .red
        case .playback:
            .blue
        case .hKeyframes:
            .purple
        case .downloads:
            .green
        case .appearance:
            .pink
        case .network:
            .orange
        case .localData:
            .brown
        case .about:
            .gray
        }
    }
}

private struct PlaybackSettingsScreen: View {
    @AppStorage(HanaSettingsKey.defaultVideoQuality) private var defaultVideoQuality = HanaVideoQualityPreference.defaultValue.rawValue
    @AppStorage(HanaSettingsKey.allowResumePlayback) private var allowResumePlayback = true
    @AppStorage(HanaSettingsKey.showPlayedIndicator) private var showPlayedIndicator = true
    @AppStorage(HanaSettingsKey.videoLanguage) private var videoLanguage = HanaVideoLanguagePreference.zhHans.rawValue
    @AppStorage(HanaSettingsKey.pictureInPictureEnabled) private var pictureInPictureEnabled = true
    @AppStorage(HanaSettingsKey.loopPlaybackEnabled) private var loopPlaybackEnabled = false
    @AppStorage(HanaSettingsKey.playerLongPressRate) private var playerLongPressRate = HanaPlaybackSpeedCatalog.defaultLongPressRate

    var body: some View {
        Form {
            Section("播放器") {
                Picker(selection: defaultVideoQualityBinding) {
                    ForEach(HanaVideoQualityPreference.allCases) { quality in
                        Text(quality.title).tag(quality.rawValue)
                    }
                } label: {
                    Label("默认清晰度", systemImage: "slider.horizontal.3")
                }
                Picker(selection: $videoLanguage) {
                    ForEach(HanaVideoLanguagePreference.allCases) { language in
                        Text(language.title).tag(language.rawValue)
                    }
                } label: {
                    Label("字幕语言", systemImage: "captions.bubble")
                }
                Toggle(isOn: $pictureInPictureEnabled) {
                    Label("画中画", systemImage: "pip")
                }
                Toggle(isOn: $loopPlaybackEnabled) {
                    Label("循环播放", systemImage: "repeat")
                }
            }

            Section("手势") {
                Picker(selection: longPressRateBinding) {
                    ForEach(HanaPlaybackSpeedCatalog.longPressRates, id: \.self) { rate in
                        Text(HanaPlaybackSpeedCatalog.title(for: rate)).tag(rate)
                    }
                } label: {
                    Label("长按倍速", systemImage: "forward")
                }
            }

            Section("记录") {
                Toggle(isOn: $allowResumePlayback) {
                    Label("继续上次进度", systemImage: "clock.arrow.circlepath")
                }
                Toggle(isOn: $showPlayedIndicator) {
                    Label("显示已看标记", systemImage: "checkmark.circle")
                }
            }
        }
        .navigationTitle("播放")
        .onAppear {
            videoLanguage = HanaVideoLanguagePreference.normalizedRawValue(videoLanguage)
        }
    }

    private var longPressRateBinding: Binding<Double> {
        Binding {
            HanaPlaybackSpeedCatalog.normalizedLongPressRate(playerLongPressRate)
        } set: { newValue in
            playerLongPressRate = newValue
        }
    }

    private var defaultVideoQualityBinding: Binding<String> {
        Binding {
            HanaVideoQualityPreference.normalizedRawValue(defaultVideoQuality)
        } set: { newValue in
            defaultVideoQuality = newValue
        }
    }
}

private struct DownloadSettingsScreen: View {
    @Environment(HanaServices.self) private var services
    @AppStorage(HanaSettingsKey.defaultDownloadQuality) private var defaultDownloadQuality = HanaVideoQualityPreference.defaultValue.rawValue
    @AppStorage(HanaSettingsKey.downloadConcurrency) private var downloadConcurrency = 2
    @AppStorage(HanaSettingsKey.startDownloadsImmediately) private var startDownloadsImmediately = true
    @AppStorage(HanaSettingsKey.warnBeforeMobileDataDownload) private var warnBeforeMobileDataDownload = true
    @State private var downloadDirectoryName = HanaDownloadDirectoryPreference.displayName()
    @State private var isDirectoryImporterPresented = false
    @State private var toastMessage: HanaToastMessage?
    @State private var alertMessage: HanaAlertMessage?

    var body: some View {
        Form {
            Section("任务") {
                Picker(selection: defaultDownloadQualityBinding) {
                    ForEach(HanaVideoQualityPreference.allCases) { quality in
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
                .disabled(!HanaDownloadDirectoryPreference.hasExternalDirectoryBookmark())

                Button {
                    importDownloadsFromExternalDirectory()
                } label: {
                    Label("从外部目录导入", systemImage: "square.and.arrow.down")
                }
                .disabled(!HanaDownloadDirectoryPreference.hasExternalDirectoryBookmark())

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
                throw HanaDownloadDirectoryError.accessDenied
            }
            defer {
                url.stopAccessingSecurityScopedResource()
            }
            try HanaDownloadDirectoryPreference.saveExternalDirectory(url)
            try services.downloadClient.refreshExternalDirectoryAccess()
            refreshDownloadDirectoryName()
            toastMessage = .success("已选择 \(url.lastPathComponent)")
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func useApplicationDownloadDirectory() {
        HanaDownloadDirectoryPreference.clear()
        do {
            try services.downloadClient.refreshExternalDirectoryAccess()
            refreshDownloadDirectoryName()
            toastMessage = .success("已改回应用目录")
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private var defaultDownloadQualityBinding: Binding<String> {
        Binding {
            HanaVideoQualityPreference.normalizedRawValue(defaultDownloadQuality)
        } set: { newValue in
            defaultDownloadQuality = newValue
        }
    }

    private func exportDownloadsToExternalDirectory() {
        do {
            let count = try services.downloadClient.exportDownloadsToExternalDirectory()
            toastMessage = count > 0
                ? .success("已导出 \(count) 个文件")
                : .info("应用目录中没有可导出的下载文件")
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func importDownloadsFromExternalDirectory() {
        do {
            let count = try services.downloadClient.importDownloadsFromExternalDirectory()
            toastMessage = count > 0
                ? .success("已导入 \(count) 个文件")
                : .info("外部目录中没有可导入的下载文件")
        } catch {
            alertMessage = .error(error.localizedDescription)
        }
    }

    private func refreshDownloadDirectoryName() {
        do {
            downloadDirectoryName = try HanaDownloadDirectoryPreference.resolvedExternalDirectory()?.lastPathComponent ?? "应用目录"
        } catch {
            downloadDirectoryName = "需要重新选择"
            alertMessage = .error(error.localizedDescription)
        }
    }
}

private struct AppearanceSettingsScreen: View {
    @AppStorage(HanaSettingsKey.appearanceMode) private var appearanceMode = HanaAppearanceMode.system.rawValue
    @AppStorage(HanaSettingsKey.themeColor) private var themeColor = HanaThemeColor.defaultValue
    @AppStorage(HanaSettingsKey.demoModeEnabled) private var demoModeEnabled = false

    var body: some View {
        Form {
            Picker(selection: $appearanceMode) {
                ForEach(HanaAppearanceMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .tag(mode.rawValue)
                }
            } label: {
                Text("主题")
            }
            .pickerStyle(.inline)

            Picker(selection: $themeColor) {
                ForEach(HanaThemeColor.allCases) { theme in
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

private struct ThemeColorOptionLabel: View {
    let theme: HanaThemeColor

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

private struct NetworkSettingsScreen: View {
    @Environment(HanaServices.self) private var services
    @Environment(\.hanaReloadServices) private var reloadServices
    @AppStorage(HanaSettingsKey.siteBaseURL) private var storedSiteBaseURL = HanaSiteBaseURL.defaultValue
    @AppStorage(HanaSettingsKey.networkProxyMode) private var proxyMode = HanaNetworkProxyMode.system.rawValue
    @AppStorage(HanaSettingsKey.networkProxyHost) private var proxyHost = ""
    @AppStorage(HanaSettingsKey.networkProxyPort) private var proxyPort = 7890
    @State private var selectedBaseURL = HanaSiteBaseURL.defaultValue
    @State private var toastMessage: HanaToastMessage?
    @State private var alertMessage: HanaAlertMessage?
    @State private var latencyResults: [SiteLatencyResult] = []
    @State private var isTestingLatency = false
    @State private var isApplyingNetworkSettings = false

    var body: some View {
        Form {
            Section("站点") {
                LabeledContent {
                    Text(services.httpClient.baseURL.absoluteString)
                } label: {
                    Label("地址", systemImage: "link")
                }
                LabeledContent {
                    Text("\(services.siteSession.lastSyncedCookieCount)")
                } label: {
                    Label("Cookie", systemImage: "doc.badge.gearshape")
                }
                if let date = services.siteSession.lastCookieSyncAt {
                    LabeledContent {
                        Text(date.hanaChineseDateTimeText)
                    } label: {
                        Label("同步时间", systemImage: "clock.arrow.circlepath")
                    }
                }
                LabeledContent {
                    Text(services.siteSession.cloudflareStatusText)
                } label: {
                    Label("Cloudflare", systemImage: "shield.lefthalf.filled")
                }
                if let date = services.siteSession.lastCloudflareVerifiedAt {
                    LabeledContent {
                        Text(date.hanaChineseDateTimeText)
                    } label: {
                        Label("验证时间", systemImage: "checkmark.shield")
                    }
                }
            }

            Section("站点地址") {
                Picker(selection: selectedBaseURLBinding) {
                    ForEach(HanaSiteBaseURL.options, id: \.self) { url in
                        Text(url).tag(url)
                    }
                    if !HanaSiteBaseURL.options.contains(selectedBaseURL) {
                        Text(selectedBaseURL).tag(selectedBaseURL)
                    }
                } label: {
                    Label("当前选择", systemImage: "globe")
                }
            }

            Section("代理") {
                Picker(selection: $proxyMode) {
                    ForEach(HanaNetworkProxyMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                } label: {
                    Label("模式", systemImage: "network")
                }

                if selectedProxyMode.requiresEndpoint {
                    LabeledContent {
                        TextField("主机", text: $proxyHost)
                            .hanaTextInputAutocapitalizationNever()
                            .hanaURLKeyboard()
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("主机", systemImage: "server.rack")
                    }
                    LabeledContent {
                        TextField("端口", value: $proxyPort, format: .number)
                            .hanaNumberKeyboard()
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("端口", systemImage: "number")
                    }
                }

                Button {
                    Task { await applyNetworkSettings() }
                } label: {
                    if isApplyingNetworkSettings {
                        Label("应用中", systemImage: "hourglass")
                    } else {
                        Label("应用网络设置", systemImage: "network")
                    }
                }
                .disabled(isApplyingNetworkSettings)
            }

            Section("站点测速") {
                Button {
                    Task { await runLatencyTests() }
                } label: {
                    if isTestingLatency {
                        Label("测速中", systemImage: "hourglass")
                    } else {
                        Label("测试内置地址", systemImage: "speedometer")
                    }
                }
                .disabled(isTestingLatency)

                ForEach(latencyResults) { result in
                    LabeledContent {
                        Text(result.summary)
                            .foregroundStyle(result.isReachable ? Color.secondary : Color.red)
                    } label: {
                        Label(result.url.host() ?? result.url.absoluteString, systemImage: "globe")
                    }
                }
            }

            Section("当前网络") {
                LabeledContent {
                    Text(services.networkMonitor.statusTitle)
                } label: {
                    Label("状态", systemImage: "wave.3.right")
                }
                LabeledContent {
                    Text(services.networkMonitor.usesCellular ? "是" : "否")
                } label: {
                    Label("蜂窝网络", systemImage: "antenna.radiowaves.left.and.right")
                }
                LabeledContent {
                    Text(services.networkMonitor.isExpensive ? "是" : "否")
                } label: {
                    Label("按流量计费", systemImage: "gauge.with.dots.needle.67percent")
                }
            }

            // Signing in and out live on 我的; this stays as the reset for a broken
            // Cloudflare or cookie state, which also signs out.
            Section {
                Button(role: .destructive) {
                    Task { await services.logout() }
                } label: {
                    Label("清除站点 Cookie", systemImage: "trash")
                }
            } footer: {
                Text("Cloudflare 验证反复失败时使用。会同时退出登录。")
            }
        }
        .navigationTitle("网络与站点")
        .hanaToast($toastMessage)
        .hanaFeedbackAlert($alertMessage)
        .onAppear {
            selectedBaseURL = services.httpClient.baseURL.absoluteString
        }
    }

    private var selectedBaseURLBinding: Binding<String> {
        Binding(
            get: { selectedBaseURL },
            set: { newValue in
                selectedBaseURL = newValue
                applySiteBaseURL(newValue)
            }
        )
    }

    private var selectedProxyMode: HanaNetworkProxyMode {
        HanaNetworkProxyMode(rawValue: proxyMode) ?? .system
    }

    private func applyNetworkSettings() async {
        guard !services.downloadClient.hasActiveDownloads else {
            alertMessage = .error("有下载进行中，完成或取消后再应用网络设置")
            return
        }
        guard selectedProxyMode.requiresEndpoint == false || proxyPort > 0 else {
            alertMessage = .error("代理端口无效")
            return
        }

        isApplyingNetworkSettings = true
        defer { isApplyingNetworkSettings = false }
        await services.siteSession.invalidateCloudflareVerification()
        reloadServices(services.httpClient.baseURL)
        toastMessage = .success("网络设置已应用")
    }

    private func runLatencyTests() async {
        isTestingLatency = true
        latencyResults = []
        defer { isTestingLatency = false }

        for url in siteCandidates() {
            let result = await measureSiteLatency(url)
            latencyResults.append(result)
        }
    }

    private func siteCandidates() -> [URL] {
        let rawValues = HanaSiteBaseURL.options
        var seen = Set<String>()
        return rawValues.compactMap { value in
            guard let normalized = HanaSiteBaseURL.normalized(value),
                  seen.insert(normalized).inserted,
                  let url = URL(string: normalized) else {
                return nil
            }
            return url
        }
    }

    private func measureSiteLatency(_ url: URL) async -> SiteLatencyResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.connectionProxyDictionary = HanaNetworkProxySettings.current().connectionProxyDictionary
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue(HanaHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let startedAt = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            return SiteLatencyResult(
                url: url,
                milliseconds: milliseconds,
                status: statusCode.map { "HTTP \($0)" } ?? "响应有效",
                isReachable: statusCode.map { (200..<500).contains($0) } ?? true
            )
        } catch {
            let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
            return SiteLatencyResult(
                url: url,
                milliseconds: milliseconds,
                status: error.localizedDescription,
                isReachable: false
            )
        }
    }

    private func applySiteBaseURL(_ value: String) {
        guard let normalized = HanaSiteBaseURL.normalized(value),
              let url = URL(string: normalized) else {
            alertMessage = .error("地址无效")
            return
        }
        if services.httpClient.baseURL.absoluteString == normalized {
            storedSiteBaseURL = normalized
            selectedBaseURL = normalized
            toastMessage = .info("当前正在使用该地址")
            return
        }
        guard !services.downloadClient.hasActiveDownloads else {
            selectedBaseURL = services.httpClient.baseURL.absoluteString
            alertMessage = .error("有下载进行中，完成或取消后再切换站点")
            return
        }
        storedSiteBaseURL = normalized
        selectedBaseURL = normalized
        reloadServices(url)
        toastMessage = .success("已切换到 \(url.host() ?? normalized)")
    }
}

private struct SiteLatencyResult: Identifiable, Hashable {
    var id: String { url.absoluteString }

    let url: URL
    let milliseconds: Int
    let status: String
    let isReachable: Bool

    var summary: String {
        "\(milliseconds) ms · \(status)"
    }
}

private struct LocalDataSettingsScreen: View {
    @Environment(HanaServices.self) private var services
    @Environment(DisciplineModeStore.self) private var disciplineModeStore
    @Environment(\.hanaReloadServices) private var reloadServices
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SearchHistoryRecord.createdAt, order: .reverse) private var searchHistory: [SearchHistoryRecord]
    @Query(sort: \AdvancedSearchHistoryRecord.createdAt, order: .reverse) private var advancedSearchHistory: [AdvancedSearchHistoryRecord]
    @Query(sort: \WatchHistoryRecord.watchDate, order: .reverse) private var watchHistory: [WatchHistoryRecord]
    @Query(sort: \DownloadQueueRecord.createdAt, order: .reverse) private var downloadQueue: [DownloadQueueRecord]
    @Query(sort: \HKeyframeRecord.updatedAt, order: .reverse) private var hKeyframeRecords: [HKeyframeRecord]
    @State private var pendingDeletion: LocalDataDeletionTarget?
    @State private var toastMessage: HanaToastMessage?
    @State private var alertMessage: HanaAlertMessage?
    @State private var exportDocument: HanaBackupDocument?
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
                    title: "删除观看历史",
                    systemImage: "clock.arrow.circlepath",
                    count: watchHistory.count,
                    target: .watchHistory,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: "删除搜索历史",
                    systemImage: "magnifyingglass",
                    // Each search writes a record to both tables; count what the search tab lists.
                    count: advancedSearchHistory.count,
                    target: .searchHistory,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: "删除下载记录与文件",
                    systemImage: "arrow.down.circle",
                    count: downloadQueue.count,
                    target: .downloads,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: "删除 HKeyframes",
                    systemImage: "bookmark",
                    count: hKeyframeRecords.count,
                    target: .hKeyframes,
                    pendingDeletion: $pendingDeletion
                )
                LocalDataDeletionButton(
                    title: "删除全部本地数据",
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
            allowedContentTypes: HanaBackupDocument.readableContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleBackupImport(result)
        }
        .confirmationDialog(
            pendingDeletion?.confirmationTitle ?? "删除数据",
            isPresented: deletionDialogBinding,
            titleVisibility: .visible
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
                let prefix = target == .all ? "其他本地数据已删除；" : ""
                let message =
                    "\(prefix)部分下载文件未能删除，相关下载记录已保留："
                    + downloadDeletionError.localizedDescription
                alertMessage = .error(message)
            } else {
                toastMessage = .success("\(target.title)已删除")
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
                let archive = try HanaBackupService.makeArchive(modelContext: modelContext)
                let data = try await HanaBackupCodec.shared.encode(archive)
                exportDocument = HanaBackupDocument(data: data)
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
            toastMessage = .success("备份已导出")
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
                    throw HanaBackupError.activeDownloads
                }
                let previousBaseURL = services.httpClient.baseURL
                let archive = try await HanaBackupCodec.shared.readArchive(from: url)
                let summary = try HanaBackupService.importArchive(
                    archive,
                    modelContext: modelContext
                )
                let records = try modelContext.fetch(FetchDescriptor<DownloadQueueRecord>())
                await HanaDownloadRecordSynchronizer.synchronize(
                    downloadClient: services.downloadClient,
                    modelContext: modelContext,
                    records: records
                )
                disciplineModeStore.reload()
                if let normalizedBaseURL = HanaSiteBaseURL.normalized(archive.settings.siteBaseURL),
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
            services.downloadClient.cancel(id: item.id)
            if let localFileURLString = item.localFileURLString,
               let url = URL(string: localFileURLString) {
                do {
                    try services.downloadClient.deleteLocalDownload(fileURL: url)
                } catch {
                    firstError = firstError ?? error
                    continue
                }
            }
            modelContext.delete(item)
        }
        return firstError
    }
}

private enum LocalDataDeletionTarget: Identifiable, Equatable {
    case watchHistory
    case searchHistory
    case downloads
    case hKeyframes
    case all

    var id: String { title }

    var title: String {
        switch self {
        case .watchHistory:
            "观看历史"
        case .searchHistory:
            "搜索历史"
        case .downloads:
            "下载记录与文件"
        case .hKeyframes:
            "HKeyframes"
        case .all:
            "全部本地数据"
        }
    }

    var confirmationTitle: String {
        "确认删除\(title)"
    }

    var confirmationMessage: String {
        switch self {
        case .downloads:
            "会删除下载记录，并尝试删除本地视频文件。"
        case .hKeyframes:
            "会删除本机保存的 HKeyframes。"
        case .all:
            "会删除观看历史、搜索历史、下载记录、HKeyframes，并尝试删除本地视频文件。"
        default:
            "该操作只影响本机保存的数据。"
        }
    }

    var actionTitle: String {
        "删除\(title)"
    }
}

private struct LocalDataDeletionButton: View {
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
