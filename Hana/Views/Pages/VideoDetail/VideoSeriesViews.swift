import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct VideoSeriesSection: View {
  let series: VideoSeries

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text("系列影片")
          .font(.headline)

        if let title = series.title {
          Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }

      ScrollViewReader { proxy in
        EdgeFadingScrollView(margin: horizontalScrollOverflow + 1) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach(series.videos) { video in
              Group {
                // The page already shows it; a link would push it again.
                if video.isCurrent {
                  VideoSeriesCard(video: video)
                } else {
                  RouteLink(.video(video.videoCode)) {
                    VideoSeriesCard(video: video)
                  }
                  .buttonStyle(.plain)
                }
              }
              .id(video.videoCode)
            }
          }
        }
        .padding(.horizontal, -horizontalScrollOverflow)
        .task(id: series.currentVideoCode) {
          scrollToCurrent(using: proxy)
        }
      }
    }
  }

  private func scrollToCurrent(using proxy: ScrollViewProxy) {
    guard let currentVideoCode = series.currentVideoCode else { return }
    withAnimation(.easeInOut(duration: 0.25)) {
      proxy.scrollTo(currentVideoCode, anchor: .center)
    }
  }

  private var horizontalScrollOverflow: CGFloat {
#if os(iOS)
    UIDevice.current.userInterfaceIdiom == .phone ? 20 : 0
#else
    0
#endif
  }
}

private struct VideoSeriesCard: View {
  let video: SeriesVideo

  private let width: CGFloat = 196

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      VideoGridCard(
        title: video.title,
        videoCode: video.videoCode,
        coverURL: video.coverURL,
        metadataItems: cardMetadata,
        style: cardStyle
      )

      if let attributionText {
        Text(attributionText)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      if let detailText {
        Text(detailText)
          .font(.caption2)
          .foregroundStyle(.tertiary)
          .lineLimit(1)
      }
    }
    // No panel around the card: like the other video cards, the cover is the
    // only rounded shape, and the current video is marked on the cover.
    .frame(width: width, alignment: .topLeading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(video.title)
    .accessibilityValue(accessibilityValue)
    .accessibilityAddTraits(video.isCurrent ? .isSelected : [])
  }

  private var cardStyle: VideoGridCardStyle {
    var style = VideoGridCardStyle.plain
    style.titleFont = .subheadline.weight(.semibold)
    style.marksCurrentVideo = video.isCurrent
    return style
  }

  private var cardMetadata: [VideoMetadataItem] {
    var items: [VideoMetadataItem] = []
    if let duration = video.duration {
      items.append(VideoMetadataItem(duration, systemImage: "clock"))
    }
    if let views = video.views {
      items.append(VideoMetadataItem(SiteDisplayText.views(views), systemImage: "eye"))
    }
    return items
  }

  private var attributionText: String? {
    joinedMetadata([video.author, displayCategory])
  }

  private var detailText: String? {
    joinedMetadata([video.rating, displayUploadTime])
  }

  private var displayCategory: String? {
    video.category.map { SearchOptionCatalog.displayLabel(forSiteLabel: $0) }
  }

  private var displayUploadTime: String? {
    video.uploadTime.map { SiteDisplayText.relativeTime($0) }
  }

  private var accessibilityValue: String {
    var values = [String]()
    if video.isCurrent {
      values.append(String(localized: "当前播放"))
    }
    values.append(
      contentsOf: [
        video.duration,
        video.views.map { SiteDisplayText.views($0) },
        video.rating,
        video.author,
        displayCategory,
        displayUploadTime,
      ].compactMap { $0 })
    return values.joined(separator: String(localized: "，", comment: "Separator between spoken values"))
  }

  private func joinedMetadata(_ values: [String?]) -> String? {
    let text = values.compactMap { $0 }.joined(separator: " · ")
    return text.isEmpty ? nil : text
  }
}
