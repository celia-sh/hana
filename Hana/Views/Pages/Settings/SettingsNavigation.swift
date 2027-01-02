import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct SettingsNavigationRow: View {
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

enum SettingsCategory {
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
            String(localized: "常规")
        case .playback:
            String(localized: "settings.playback", defaultValue: "播放")
        case .hKeyframes:
            "HKeyframes"
        case .downloads:
            String(localized: "下载")
        case .appearance:
            String(localized: "外观")
        case .network:
            String(localized: "网络与站点")
        case .localData:
            String(localized: "本地数据")
        case .about:
            String(localized: "关于")
        }
    }

    var description: String {
        switch self {
        case .general:
            String(localized: "主题、色彩和演示模式")
        case .playback:
            String(localized: "清晰度、字幕、手势和播放记录")
        case .hKeyframes:
            String(localized: "播放提醒、共享关键帧和本地管理")
        case .downloads:
            String(localized: "下载质量、并发、网络提醒和目录")
        case .appearance:
            String(localized: "跟随系统，或固定浅色、深色")
        case .network:
            String(localized: "站点地址、代理、测速和验证")
        case .localData:
            String(localized: "查看数量，删除本机保存的记录")
        case .about:
            String(localized: "版本、更新检查和项目页面")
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
