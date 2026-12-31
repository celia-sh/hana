import Foundation
import Testing

@testable import Hana

/// 跟进 Han1meViewer 记录的站点改版。HTML 片段按上游提交里的测试样例去标识化。
@MainActor
@Suite("Site markup compatibility")
struct HanimeSiteCompatTests {
  private let parser = HanimeHTMLParser(baseURL: URL(string: "https://example.invalid/")!)

  // MARK: - Video sources (Han1meViewer 7d202f1f)

  @Test("video sources read data-src, fall back to src, and prefer data-src")
  func videoSourceAttributes() throws {
    let video = try parseVideo(
      sources: """
        <source data-src="https://media.example.invalid/1-1080p.mp4?secure=a" type="video/mp4" size="1080">
        <source src="https://media.example.invalid/1-720p.mp4?secure=b" type="video/mp4" size="720">
        <source src="https://media.example.invalid/placeholder.mp4" data-src="https://media.example.invalid/1-480p.mp4?secure=c" type="video/mp4" size="480">
        <source src="" type="video/mp4" size="240">
        """)

    #expect(video.resolutions.map(\.quality) == ["1080P", "720P", "480P"])
    #expect(
      video.resolutions.map(\.url.absoluteString) == [
        "https://media.example.invalid/1-1080p.mp4?secure=a",
        "https://media.example.invalid/1-720p.mp4?secure=b",
        "https://media.example.invalid/1-480p.mp4?secure=c",
      ])
  }

  // MARK: - Helpers

  private func parseVideo(sources: String, extraBody: String = "") throws -> HanimeVideo {
    let html = """
      <!doctype html>
      <html><head><title>Example</title></head><body>
      <h1 id="shareBtn-title">Example Video</h1>
      <video id="player" poster="https://media.example.invalid/poster.jpg">
      \(sources)
      </video>
      \(extraBody)
      </body></html>
      """
    return try parser.parseVideo(html, videoCode: "1000")
  }
}
