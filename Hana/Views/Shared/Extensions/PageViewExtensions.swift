import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension AccountVideoList {
    func merging(_ next: AccountVideoList) -> AccountVideoList {
        return AccountVideoList(
            videos: (videos + next.videos).deduplicatedByVideoCode(),
            description: description ?? next.description,
            csrfToken: next.csrfToken ?? csrfToken,
            maxPage: max(maxPage, next.maxPage)
        )
    }
}

extension PlaylistsPage {
    func merging(_ next: PlaylistsPage) -> PlaylistsPage {
        var seen = Set(playlists.map(\.listCode))
        let newPlaylists = next.playlists.filter { seen.insert($0.listCode).inserted }
        return PlaylistsPage(
            playlists: playlists + newPlaylists,
            csrfToken: next.csrfToken ?? csrfToken,
            maxPage: max(maxPage, next.maxPage)
        )
    }
}

extension SubscriptionsPage {
    func merging(_ next: SubscriptionsPage) -> SubscriptionsPage {
        var seenArtists = Set(artists.map(\.id))
        let newArtists = next.artists.filter { seenArtists.insert($0.id).inserted }
        return SubscriptionsPage(
            artists: artists + newArtists,
            videos: (videos + next.videos).deduplicatedByVideoCode(),
            csrfToken: next.csrfToken ?? csrfToken,
            maxPage: max(maxPage, next.maxPage)
        )
    }
}
