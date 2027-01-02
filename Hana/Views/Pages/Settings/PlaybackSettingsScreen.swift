import AVKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct PlaybackSettingsScreen: View {
    @AppStorage(SettingsKey.defaultVideoQuality) private var defaultVideoQuality = VideoQualityPreference.defaultValue.rawValue
    @AppStorage(SettingsKey.allowResumePlayback) private var allowResumePlayback = true
    @AppStorage(SettingsKey.showPlayedIndicator) private var showPlayedIndicator = false
    @AppStorage(SettingsKey.videoLanguage) private var videoLanguage = VideoLanguagePreference.zhHans.rawValue
    @AppStorage(SettingsKey.pictureInPictureEnabled) private var pictureInPictureEnabled = true
    @AppStorage(SettingsKey.loopPlaybackEnabled) private var loopPlaybackEnabled = false
    @AppStorage(SettingsKey.playerLongPressRate) private var playerLongPressRate = PlaybackSpeedCatalog.defaultLongPressRate

    var body: some View {
        Form {
            Section("播放器") {
                Picker(selection: defaultVideoQualityBinding) {
                    ForEach(VideoQualityPreference.allCases) { quality in
                        Text(quality.title).tag(quality.rawValue)
                    }
                } label: {
                    Label("默认清晰度", systemImage: "slider.horizontal.3")
                }
                Picker(selection: $videoLanguage) {
                    ForEach(VideoLanguagePreference.allCases) { language in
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
                    ForEach(PlaybackSpeedCatalog.longPressRates, id: \.self) { rate in
                        Text(PlaybackSpeedCatalog.title(for: rate)).tag(rate)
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
        .navigationTitle(String(localized: "settings.playback", defaultValue: "播放"))
        .onAppear {
            videoLanguage = VideoLanguagePreference.normalizedRawValue(videoLanguage)
        }
    }

    private var longPressRateBinding: Binding<Double> {
        Binding {
            PlaybackSpeedCatalog.normalizedLongPressRate(playerLongPressRate)
        } set: { newValue in
            playerLongPressRate = newValue
        }
    }

    private var defaultVideoQualityBinding: Binding<String> {
        Binding {
            VideoQualityPreference.normalizedRawValue(defaultVideoQuality)
        } set: { newValue in
            defaultVideoQuality = newValue
        }
    }
}
