#if os(iOS)
import AVFoundation
import AVKit
import Nuke
import UIKit

/// Title, creator and cover for the Lock Screen, Control Center and AirPlay.
/// AVPlayerViewController publishes an item's `externalMetadata` as now
/// playing info by itself (`updatesNowPlayingInfoCenter` is on by default), so
/// nothing here talks to MPNowPlayingInfoCenter. macOS has no
/// `externalMetadata`.
@MainActor
enum HanaNowPlayingMetadata {
    static func apply(
        to item: AVPlayerItem,
        title: String,
        artist: String?,
        coverRequest: ImageRequest?,
        pipeline: ImagePipeline,
        includesArtwork: Bool
    ) async {
        // A reused item already has it.
        guard !item.externalMetadata.contains(where: { $0.identifier == .commonIdentifierTitle }) else {
            return
        }
        var metadata = [textItem(.commonIdentifierTitle, title)]
        if let artist, !artist.isEmpty {
            metadata.append(textItem(.commonIdentifierArtist, artist))
        }
        item.externalMetadata = metadata

        guard includesArtwork,
              let coverRequest,
              let image = try? await pipeline.image(for: coverRequest),
              let data = image.jpegData(compressionQuality: 0.85) else {
            return
        }
        let artwork = AVMutableMetadataItem()
        artwork.identifier = .commonIdentifierArtwork
        artwork.value = data as NSData
        artwork.dataType = kCMMetadataBaseDataType_JPEG as String
        artwork.extendedLanguageTag = "und"
        item.externalMetadata.append(artwork)
    }

    private static func textItem(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}
#endif
