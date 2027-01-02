import Foundation
import SwiftUI

struct ProfileScreen: View {
    @Environment(AppServices.self) private var services
    @State private var isLogoutConfirmationPresented = false

    var body: some View {
        content
            .navigationTitle("我的")
            .hanaDestructiveAlert("退出登录？", isPresented: $isLogoutConfirmationPresented) {
                Button("退出登录", role: .destructive) {
                    Task { await services.logout() }
                }
                Button("取消", role: .cancel) {}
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
                NavigationLink(value: Route.watchHistory) {
                    ProfileNavigationRow(
                        title: String(localized: "观看记录"),
                        systemImage: "clock.arrow.circlepath"
                    )
                }

                NavigationLink(value: Route.watchLater) {
                    ProfileNavigationRow(
                        title: String(localized: "稍后观看"),
                        systemImage: "text.badge.plus"
                    )
                }

                NavigationLink(value: Route.playlists) {
                    ProfileNavigationRow(
                        title: String(localized: "播放清单"),
                        systemImage: "list.bullet.rectangle"
                    )
                }

                NavigationLink(value: Route.downloads) {
                    ProfileNavigationRow(
                        title: String(localized: "已下载的视频"),
                        systemImage: "arrow.down.circle"
                    )
                }
            }

            Section {
                NavigationLink(value: Route.settings) {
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
                        title: String(localized: "观看记录"),
                        systemImage: "clock.arrow.circlepath"
                    )

                    MacOSProfileNavigationLink(
                        route: .watchLater,
                        title: String(localized: "稍后观看"),
                        systemImage: "text.badge.plus"
                    )

                    MacOSProfileNavigationLink(
                        route: .playlists,
                        title: String(localized: "播放清单"),
                        systemImage: "list.bullet.rectangle"
                    )

                    MacOSProfileNavigationLink(
                        route: .downloads,
                        title: String(localized: "已下载的视频"),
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
                        displayName: String(localized: "未登录"),
                        subtitle: String(localized: "登录后可同步订阅、收藏和账号列表"),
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

    private var avatarURL: URL? {
        services.siteSession.avatarURLString.flatMap(URL.init(string:))
    }


}

#if os(macOS)
private struct MacOSProfileNavigationLink: View {
    let route: Route
    let title: String
    let systemImage: String

    var body: some View {
        NavigationLink(value: route) {
            Label(title, systemImage: systemImage)
        }
    }
}
#endif

private struct ProfileNavigationRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
    }
}
