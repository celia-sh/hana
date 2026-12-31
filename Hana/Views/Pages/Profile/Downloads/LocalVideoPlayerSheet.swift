import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct LocalVideoPlayback: Identifiable {
    let id = UUID()
    let fileURL: URL
    let title: String
}

struct LocalVideoPlayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.loopPlaybackEnabled) private var loopPlaybackEnabled = false
    let playback: LocalVideoPlayback
    @State private var player: AVPlayer?
    @State private var playbackLoopController = PlaybackLoopController()

    var body: some View {
        NavigationStack {
            VideoPlayer(player: player)
                .background(.black)
                .ignoresSafeArea(edges: .bottom)
            .navigationTitle(playback.title)
#if os(iOS) || os(visionOS)
            .hanaInlineNavigationTitleDisplayMode()
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetActionButton(title: "完成", systemImage: "checkmark") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                PlaybackAudioSession.activateForVideoPlayback()
                let nextPlayer = AVPlayer(url: playback.fileURL)
                nextPlayer.isMuted = false
                nextPlayer.volume = 1.0
                player = nextPlayer
                configurePlaybackLoop(player: nextPlayer)
                nextPlayer.play()
            }
            .onChange(of: loopPlaybackEnabled) {
                configurePlaybackLoop(player: player)
            }
            .onDisappear {
                playbackLoopController.invalidate()
                player?.pause()
                PlaybackAudioSession.deactivateAfterPlayback()
            }
        }
    }

    private func configurePlaybackLoop(player: AVPlayer?) {
        playbackLoopController.configure(
            player: player,
            item: player?.currentItem,
            isLoopingEnabled: loopPlaybackEnabled
        )
    }
}
