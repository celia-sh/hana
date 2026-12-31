import SwiftData
import SwiftUI

private enum ProfileAccountSummaryState: Equatable {
    case idle
    case loading
    case loaded(watchLater: String, playlists: String)
    case unavailable
    case failed
}

struct ProfileScreen: View {
    @Environment(HanaServices.self) private var services
    @Query(sort: \WatchHistoryRecord.watchDate, order: .reverse) private var watchHistory: [WatchHistoryRecord]
    @Query(sort: \DownloadQueueRecord.createdAt, order: .reverse) private var downloadQueue: [DownloadQueueRecord]
    @State private var accountSummaryState: ProfileAccountSummaryState = .idle
    @State private var isLogoutConfirmationPresented = false

    var body: some View {
        content
            .navigationTitle("我的")
            .task(id: accountSummaryTaskID) {
                await loadAccountSummary()
            }
            .confirmationDialog("退出登录？", isPresented: $isLogoutConfirmationPresented, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task { await services.logout() }
                }
            } message: {
                Text("订阅、收藏和账号列表需要重新登录后才能查看。")
            }
    }

    @ViewBuilder
    private var content: some View {
#if os(macOS)
        macOSContent
#else
        mobileContent
#endif
    }

    private var mobileContent: some View {
        List {
            Section {
                profileHeader
            }

            Section {
                NavigationLink(value: HanaRoute.watchHistory) {
                    ProfileNavigationRow(
                        title: "观看记录",
                        value: "\(visibleWatchHistoryCount)",
                        systemImage: "clock.arrow.circlepath"
                    )
                }

                NavigationLink(value: HanaRoute.watchLater) {
                    ProfileNavigationRow(
                        title: "稍后观看",
                        value: watchLaterValue,
                        systemImage: "text.badge.plus"
                    )
                }

                NavigationLink(value: HanaRoute.playlists) {
                    ProfileNavigationRow(
                        title: "播放清单",
                        value: playlistValue,
                        systemImage: "list.bullet.rectangle"
                    )
                }

                NavigationLink(value: HanaRoute.downloads) {
                    ProfileNavigationRow(
                        title: "已下载的视频",
                        value: "\(downloadQueue.count)",
                        systemImage: "arrow.down.circle"
                    )
                }
            }

            Section {
                NavigationLink(value: HanaRoute.settings) {
                    Label("设置", systemImage: "gearshape")
                }
            }

            if services.siteSession.isLoggedIn {
                Section {
                    logoutButton
                }
            }
        }
    }

#if os(macOS)
    private var macOSContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                profileHeader

                Divider()

                Form {
                    MacOSProfileNavigationLink(
                        route: .watchHistory,
                        title: "观看记录",
                        value: "\(visibleWatchHistoryCount)",
                        systemImage: "clock.arrow.circlepath"
                    )

                    MacOSProfileNavigationLink(
                        route: .watchLater,
                        title: "稍后观看",
                        value: watchLaterValue,
                        systemImage: "text.badge.plus"
                    )

                    MacOSProfileNavigationLink(
                        route: .playlists,
                        title: "播放清单",
                        value: playlistValue,
                        systemImage: "list.bullet.rectangle"
                    )

                    MacOSProfileNavigationLink(
                        route: .downloads,
                        title: "已下载的视频",
                        value: "\(downloadQueue.count)",
                        systemImage: "arrow.down.circle"
                    )

                    if services.siteSession.isLoggedIn {
                        Section {
                            logoutButton
                        }
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .scrollContentBackground(.visible)
    }
#endif

    /// The account lives on this page: signed out, the header signs in; signed in,
    /// it only identifies the account and 退出登录 sits at the bottom. (There used to
    /// be a separate 个人资料 page that repeated this header plus a logout button.)
    @ViewBuilder
    private var profileHeader: some View {
        if services.siteSession.isLoggedIn {
            ProfileAccountHeader(
                displayName: services.siteSession.displayName,
                subtitle: services.siteSession.baseURL.host() ?? services.siteSession.baseURL.absoluteString,
                avatarURL: avatarURL
            )
        } else {
            Button {
                services.siteSession.requestLogin()
            } label: {
                HStack {
                    ProfileAccountHeader(
                        displayName: "未登录",
                        subtitle: "登录后可同步订阅、收藏和账号列表",
                        avatarURL: nil
                    )
                    Text("登录")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var logoutButton: some View {
        Button(role: .destructive) {
            isLogoutConfirmationPresented = true
        } label: {
            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
        }
    }

    private var accountSummaryTaskID: String {
        let syncTime = services.siteSession.lastCookieSyncAt?.timeIntervalSince1970 ?? 0
        return "\(services.siteSession.isLoggedIn)-\(services.siteSession.userID ?? "")-\(syncTime)"
    }

    private var avatarURL: URL? {
        services.siteSession.avatarURLString.flatMap(URL.init(string:))
    }

    private var visibleWatchHistoryCount: Int {
        watchHistory.filter(\.isHistoryEligible).count
    }

    private var watchLaterValue: String {
        accountSummaryValue { watchLater, _ in watchLater }
    }

    private var playlistValue: String {
        accountSummaryValue { _, playlists in playlists }
    }

    private func accountSummaryValue(_ pick: (String, String) -> String) -> String {
        switch accountSummaryState {
        case .loaded(let watchLater, let playlists):
            return pick(watchLater, playlists)
        case .idle, .loading:
            return services.siteSession.isLoggedIn ? "加载中" : "—"
        case .unavailable, .failed:
            return "—"
        }
    }

    private func loadAccountSummary() async {
        guard services.siteSession.isLoggedIn else {
            accountSummaryState = .unavailable
            return
        }
        guard let userID = services.siteSession.userID else {
            accountSummaryState = .unavailable
            return
        }

        if shouldShowInitialAccountSummaryLoading {
            accountSummaryState = .loading
        }
        do {
            let watchLater = try await services.repository.accountVideos(kind: .watchLater, userID: userID, page: 1)
            let playlists = try await services.repository.playlists(userID: userID, page: 1)
            accountSummaryState = .loaded(
                watchLater: Self.countText(watchLater.videos.count, hasMorePages: watchLater.maxPage > 1),
                playlists: Self.countText(playlists.playlists.count, hasMorePages: playlists.maxPage > 1)
            )
        } catch is CancellationError {
            return
        } catch {
            _ = services.siteSession.handle(error)
            if shouldShowAccountSummaryFailure {
                accountSummaryState = .failed
            }
        }
    }

    private var shouldShowAccountSummaryFailure: Bool {
        switch accountSummaryState {
        case .loaded:
            false
        case .idle, .loading, .unavailable, .failed:
            true
        }
    }

    private var shouldShowInitialAccountSummaryLoading: Bool {
        switch accountSummaryState {
        case .loaded:
            false
        case .idle, .loading, .unavailable, .failed:
            true
        }
    }

    /// Only the first page is read: the exact total needs every page of the list,
    /// which used to mean a dozen requests each time this tab appeared.
    private static func countText(_ firstPageCount: Int, hasMorePages: Bool) -> String {
        hasMorePages ? "\(firstPageCount)+" : "\(firstPageCount)"
    }
}

#if os(macOS)
private struct MacOSProfileNavigationLink: View {
    let route: HanaRoute
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        NavigationLink(value: route) {
            LabeledContent {
                Text(value)
                    .foregroundStyle(.secondary)
            } label: {
                Label(title, systemImage: systemImage)
            }
        }
    }
}
#endif

private struct ProfileNavigationRow: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
    }
}
