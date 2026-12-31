import Foundation
import Nuke
import Observation
#if os(iOS)
import UIKit
#endif

@Observable
final class AppServices {
    let httpClient: HTTPClient
    let imagePipeline: ImagePipeline
    let siteSession: SiteWebSession
    let repository: SiteRepository
    let downloadClient: DownloadClient
    let networkMonitor: NetworkMonitor
    let profileAvatarStore: ProfileAvatarStore
    let videoPlaybackStore: VideoPlaybackStore
    let updateChecker: UpdateChecker
#if os(iOS)
    @ObservationIgnored private var memoryWarningObserver: NSObjectProtocol?
#endif

    init(baseURL: URL = AppServices.configuredBaseURL()) {
        let sessionCookieStore = SessionCookieStore()
        let siteSession = SiteWebSession(baseURL: baseURL, cookieStore: sessionCookieStore)
        let httpClient = HTTPClient(
            baseURL: baseURL,
            sessionCookieStore: sessionCookieStore,
            cloudflareChallengeResolver: siteSession
        )
        let imagePipeline = ImagePipelineFactory.make()
        let parser = SiteHTMLParser(baseURL: baseURL)
        self.httpClient = httpClient
        self.imagePipeline = imagePipeline
        self.siteSession = siteSession
        self.repository = SiteRepository(httpClient: httpClient, parser: parser)
        self.downloadClient = DownloadClient(httpClient: httpClient)
        self.networkMonitor = NetworkMonitor()
        self.videoPlaybackStore = VideoPlaybackStore()
        self.updateChecker = UpdateChecker()
        self.profileAvatarStore = ProfileAvatarStore(
            imagePipeline: imagePipeline,
            makeImageURLRequest: httpClient.imageURLRequest(for:cachePolicy:timeoutInterval:)
        )
#if os(iOS)
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [repository, videoPlaybackStore] _ in
            repository.clearVideoCache()
            Task { @MainActor in
                videoPlaybackStore.trimForMemoryPressure()
            }
        }
#endif
    }

    func applyLoginState(user: UserProfile?) async {
        repository.clearVideoCache()
        siteSession.updateLoginState(user: user)
        await profileAvatarStore.refreshAvatar(from: user?.avatarURL, ownerID: user?.id)
    }

    func logout() async {
        repository.clearVideoCache()
        videoPlaybackStore.removeAll()
        await siteSession.logout()
        profileAvatarStore.clear()
    }

    static func configuredBaseURL(defaults: UserDefaults = .standard) -> URL {
        let stored = defaults.string(forKey: SettingsKey.siteBaseURL) ?? SiteBaseURL.defaultValue
        let normalized = SiteBaseURL.normalized(stored) ?? SiteBaseURL.defaultValue
        if normalized != stored {
            defaults.set(normalized, forKey: SettingsKey.siteBaseURL)
        }
        return URL(string: normalized) ?? URL(string: SiteBaseURL.defaultValue)!
    }
}
