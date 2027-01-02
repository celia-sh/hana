import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct HomeScreen: View {
    @Environment(AppServices.self) private var services
    @State private var state: LoadableState<HomePage> = .idle
    @State private var isDisciplineModePresented = false

    var body: some View {
        Group {
            switch state {
            case .idle, .loading:
                ProgressView("加载首页")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let homePage):
                if homePage.sections.isEmpty {
                    ContentUnavailableView("首页暂无内容", systemImage: "film")
                } else if let banner = homePage.banner {
                    HomeHeroContentTransition(
                        banner: banner,
                        sections: homePage.sections
                    )
                } else {
                    ScrollView {
                        HomeSectionsView(sections: homePage.sections)
                            .padding(.top, 16)
                        .padding(.bottom)
                    }
                    .hanaHomeTopScrollEdgeSoft()
                    .hanaSystemBackground()
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label(message, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("重试") {
                        Task { await loadHome() }
                    }
                }
            }
        }
        .navigationTitle("Hana")
        .hanaMobileNavigationChrome()
        .homeTitleHidden()
        .disciplineModeToolbar(isPresented: $isDisciplineModePresented)
        .sheet(isPresented: $isDisciplineModePresented) {
            DisciplineModeSetupSheet()
        }
        .task {
            if case .idle = state {
                await loadHome()
            }
        }
        .onChange(of: services.siteSession.lastCookieSyncAt) {
            Task { await loadHome() }
        }
    }

    private func loadHome() async {
        let previousState = state
        state = .loading
        do {
            state = .loaded(try await services.repository.homePage())
        } catch is CancellationError {
            // Switching tabs while the page loads cancels `.task`. Going back to
            // `.idle` lets it load again when the tab reappears; failing here left
            // "Swift.CancellationError" on the page until Retry was tapped.
            state = previousState
        } catch {
            if services.siteSession.handle(error) {
                state = .failed(String(localized: "需要 Cloudflare 验证"))
            } else {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

private extension View {
    /// The banner fills the top of the page, and when the bar comes back while
    /// scrolling up, the title landed on top of the blurred section header behind it.
    /// The title stays for accessibility and the back button; only the text is hidden.
    @ViewBuilder
    func homeTitleHidden() -> some View {
#if os(iOS)
        toolbar(removing: .title)
#else
        // Home is the one page whose hero runs under the window toolbar.
        toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
#endif
    }

    @ViewBuilder
    func disciplineModeToolbar(isPresented: Binding<Bool>) -> some View {
#if os(macOS)
        self
#else
        toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isPresented.wrappedValue = true
                } label: {
                    Label("自律模式", systemImage: "calendar.badge.lock")
                }
            }
        }
#endif
    }
}
