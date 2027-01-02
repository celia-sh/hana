//
//  ContentView.swift
//  Hana
//
//  Created by Kanscape on 2026/5/16.
//

import SwiftUI
import SwiftData

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct ContentView: View {
    @Environment(AppServices.self) private var services
    @Environment(DisciplineModeStore.self) private var disciplineModeStore
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.appearanceMode) private var appearanceMode = AppearanceMode.system.rawValue
#if !os(macOS)
    @AppStorage(SettingsKey.themeColor) private var themeColor = ThemeColor.defaultValue
#endif
    @Query(sort: \DownloadQueueRecord.createdAt, order: .reverse) private var downloadQueue: [DownloadQueueRecord]
    @State private var selectedTab: AppTab = .discover
#if os(macOS)
    @State private var macOSNavigationPaths: [AppTab: [RouteEntry]] = [:]
#endif

#if !os(macOS)
    private var appThemeColor: Color {
        (ThemeColor(rawValue: themeColor) ?? .pink).color
    }
#endif


    var body: some View {
        let content = Group {
            if disciplineModeStore.isLocked {
                DisciplineModeLockScreen()
            } else {
                unlockedAppContent
            }
        }
        .task {
            await monitorDisciplineMode()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                disciplineModeStore.refresh()
            }
        }
        .onChange(of: services.downloadClient.completionCount) {
            DownloadRecordSynchronizer.recordCompletedDownloads(
                downloadClient: services.downloadClient,
                modelContext: modelContext
            )
        }

#if os(macOS)
        // macOS follows the system accent colour; with "Multicolor" selected the
        // asset catalog's AccentColor (pink) applies.
        content
            .onAppear {
                applyMacOSAppearance()
            }
            .onChange(of: appearanceMode) { _, _ in
                applyMacOSAppearance()
            }
#else
        content
            .tint(appThemeColor)
            .accentColor(appThemeColor)
            .preferredColorScheme(AppearanceMode(rawValue: appearanceMode)?.colorScheme)
#endif
    }

    private var unlockedAppContent: some View {
        @Bindable var siteSession = services.siteSession
        @Bindable var updateChecker = services.updateChecker

        return rootContent
            .sheet(item: $siteSession.activeFlow) { flow in
                SiteWebSessionSheet(
                    flow: flow,
                    onComplete: { cookies in
                        completeSiteWebFlow(
                            flowID: flow.id,
                            kind: flow.kind,
                            cookies: cookies
                        )
                    },
                    onCancel: {
                        services.siteSession.cancel(flowID: flow.id)
                    }
                )
            }
            .task {
                await refreshLoginStateFromStoredCookies()
                await synchronizeDownloadsAtLaunch()
                await services.updateChecker.checkAutomaticallyIfNeeded()
            }
            .hanaUpdateAlert(update: $updateChecker.availableUpdate)
    }

#if os(macOS)
    private func applyMacOSAppearance() {
        let mode = AppearanceMode(rawValue: appearanceMode) ?? .system
        mode.applyToApplication()
    }
#endif

    @ViewBuilder
    private var rootContent: some View {
#if os(macOS)
        TabView(selection: $selectedTab) {
            Tab("发现", systemImage: "sparkles", value: AppTab.discover) {
                macOSTabStack(.discover)
            }
            Tab("订阅", systemImage: "play.rectangle.on.rectangle", value: AppTab.subscriptions) {
                macOSTabStack(.subscriptions)
            }
            Tab("收藏", systemImage: "heart", value: AppTab.favorites) {
                macOSTabStack(.favorites)
            }
            Tab("我的", systemImage: "person.crop.circle", value: AppTab.profile) {
                macOSTabStack(.profile)
            }
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                macOSTabStack(.search)
            }
        }
        .tabViewStyle(.tabBarOnly)
        .hanaTabSearchActivation()
        .hanaMacOSWindowToolbarChrome()
        .labelReservedIconWidth(22)
#else
        TabView(selection: $selectedTab) {
            Tab("发现", systemImage: "sparkles", value: AppTab.discover) {
                NavigationStack {
                    HomeScreen()
                        .navigationDestination(for: RouteEntry.self) { destination($0.route) }
                }
            }

            Tab("订阅", systemImage: "play.rectangle.on.rectangle", value: AppTab.subscriptions) {
                NavigationStack {
                    SubscriptionsScreen()
                        .navigationDestination(for: RouteEntry.self) { destination($0.route) }
                }
            }

            Tab("收藏", systemImage: "heart", value: AppTab.favorites) {
                NavigationStack {
                    FavoritesScreen()
                        .navigationDestination(for: RouteEntry.self) { destination($0.route) }
                }
            }

            Tab(value: AppTab.profile) {
                NavigationStack {
                    ProfileScreen()
                        .navigationDestination(for: RouteEntry.self) { destination($0.route) }
                }
            } label: {
                ProfileTabLabel()
            }

            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                NavigationStack {
                    SearchScreen()
                        .navigationDestination(for: RouteEntry.self) { destination($0.route) }
                }
            }
        }
        .hanaTabSearchActivation()
#endif
    }

#if os(macOS)
    private func macOSTabStack(_ tab: AppTab) -> some View {
        NavigationStack(path: macOSNavigationPath(for: tab)) {
            tabContent(for: tab)
                .navigationDestination(for: RouteEntry.self) { entry in
                    routeView(entry.route, in: tab)
                }
        }
    }

    private func macOSNavigationPath(for tab: AppTab) -> Binding<[RouteEntry]> {
        Binding {
            macOSNavigationPaths[tab] ?? []
        } set: { path in
            macOSNavigationPaths[tab] = path
        }
    }

    @ViewBuilder
    private func tabContent(for tab: AppTab) -> some View {
        switch tab {
        case .discover:
            HomeScreen()
        case .subscriptions:
            SubscriptionsScreen()
        case .favorites:
            FavoritesScreen()
        case .profile:
            ProfileScreen()
        case .search:
            SearchScreen()
        }
    }
#endif

    private func destination(_ route: Route) -> some View {
        routeView(route, in: nil)
    }

    @ViewBuilder
    private func routeView(_ route: Route, in tab: AppTab?) -> some View {
        switch route {
        case .video(let code):
#if os(macOS)
            VideoDetailScreen(
                videoCode: code,
                isNavigationTop: tab == selectedTab && macOSNavigationPaths[selectedTab]?.last?.route == .video(code)
            )
#else
            VideoDetailScreen(videoCode: code)
#endif
        case .homeSection(let section):
            HomeSectionScreen(section: section)
        case .search(let criteria):
            SearchScreen(initialCriteria: criteria)
        case .lockedSearch(let criteria):
            SearchScreen(initialCriteria: criteria, locksQueryEditing: true)
        case .watchHistory:
            WatchHistoryScreen()
        case .watchLater:
            WatchLaterScreen()
        case .playlists:
            PlaylistsScreen()
        case .remotePlaylist(let playlist):
            RemotePlaylistDetailScreen(playlist: playlist)
        case .downloads:
            DownloadsScreen()
        case .settings:
            SettingsScreen()
        }
    }

    private func completeSiteWebFlow(
        flowID: UUID,
        kind: SiteWebFlowKind,
        cookies: [HTTPCookie]
    ) {
        guard services.siteSession.complete(flowID: flowID, with: cookies) else { return }
        if kind == .login {
            Task { await refreshLoginState() }
        }
    }

    private func refreshLoginStateFromStoredCookies() async {
        await services.siteSession.syncDefaultWebCookies()
        guard services.siteSession.hasStoredCookies || services.siteSession.isLoggedIn else {
            services.profileAvatarStore.clear()
            return
        }
        await verifyCurrentUser()
    }

    private func refreshLoginState() async {
        await services.siteSession.syncDefaultWebCookies()
        await verifyCurrentUser()
    }

    private func verifyCurrentUser() async {
        do {
            let user = try await services.repository.currentUser()
            await services.applyLoginState(user: user)
        } catch {
            if services.siteSession.handle(error)
                || services.siteSession.shouldPreserveLoginState(after: error) {
                return
            }
            await services.applyLoginState(user: nil)
        }
    }

    private func synchronizeDownloadsAtLaunch() async {
        await DownloadRecordSynchronizer.synchronize(
            downloadClient: services.downloadClient,
            modelContext: modelContext,
            records: downloadQueue
        )
    }

    private func monitorDisciplineMode() async {
        while !Task.isCancelled {
            disciplineModeStore.refresh()
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
        }
    }
}

private struct ProfileTabLabel: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        Label {
            Text("我的")
        } icon: {
            ProfileTabIcon(imageData: services.profileAvatarStore.imageData)
        }
    }
}

private struct ProfileTabIcon: View {
    let imageData: Data?
    private let side = ProfileAvatarStore.tabIconPointSize

    var body: some View {
#if canImport(UIKit)
        if let imageData,
           let image = UIImage(data: imageData, scale: ProfileAvatarStore.tabIconImageScale)?.withRenderingMode(.alwaysOriginal) {
            Image(uiImage: image)
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
                .frame(width: side, height: side)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .frame(width: side, height: side)
        }
#else
        Image(systemName: "person.crop.circle.fill")
            .frame(width: side, height: side)
#endif
    }
}

private enum AppTab: Hashable {
    case discover
    case subscriptions
    case favorites
    case profile
    case search
}

private extension View {
    @ViewBuilder
    func hanaMacOSWindowToolbarChrome() -> some View {
#if os(macOS)
        // The toolbar background stays automatic here so pages get the system edge
        // effect under the tabs; only home hides it (see HomeScreen.homeTitleHidden).
        toolbar(removing: .title)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaTabSearchActivation() -> some View {
#if os(iOS) || os(macOS)
        tabViewSearchActivation(.searchTabSelection)
#else
        self
#endif
    }
}

#Preview {
    ContentView()
        .environment(AppServices())
        .environment(DisciplineModeStore())
        .modelContainer(
            for: [
                WatchHistoryRecord.self,
                SearchHistoryRecord.self,
                AdvancedSearchHistoryRecord.self,
                FavoriteVideoRecord.self,
                WatchLaterRecord.self,
                PlaylistRecord.self,
                PlaylistItemRecord.self,
                DownloadQueueRecord.self,
                HKeyframeRecord.self,
            ],
            inMemory: true
        )
}
