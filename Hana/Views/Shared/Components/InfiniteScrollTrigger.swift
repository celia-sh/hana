import Foundation
import SwiftUI

/// The bottom of a paginated list. Rows ask for the next page a little before the
/// end (`InfiniteScrollPreload`); this footer is the backstop when the user
/// gets there first, and the place a failed page shows its retry.
///
/// - It keeps one height while more pages exist, so the spinner never pushes the
///   rows around, and it drops out once the list is complete.
/// - It asks again each time a page lands while it is still on screen (a page
///   that added nothing new would otherwise leave it waiting forever).
/// - A failed page stops the automatic requests until the user taps retry; the
///   rows already loaded stay.
struct PagingFooter: View {
    let hasMore: Bool
    let isLoading: Bool
    let errorMessage: String?
    /// Changes whenever a page lands, e.g. the current page number.
    let pageID: Int
    let loadMore: () -> Void
    let retry: () -> Void

    var body: some View {
        if hasMore {
            Group {
                if let errorMessage {
                    VStack(spacing: 6) {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Button("重试", action: retry)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                } else {
                    ProgressView()
                        .accessibilityLabel("正在加载更多")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .task(id: TaskKey(pageID: pageID, isLoading: isLoading, hasError: errorMessage != nil)) {
                guard errorMessage == nil, !isLoading else { return }
                loadMore()
            }
        }
    }

    private struct TaskKey: Hashable {
        let pageID: Int
        let isLoading: Bool
        let hasError: Bool
    }
}

enum InfiniteScrollPreload {
    static let threshold = 6

    static func shouldLoadNextPage<ID: Hashable>(currentID: ID, orderedIDs: [ID]) -> Bool {
        guard !orderedIDs.isEmpty else { return false }
        return orderedIDs.suffix(threshold).contains(currentID)
    }

    /// A short message for a page that failed to load, after letting the site
    /// session react (a Cloudflare challenge opens its own sheet).
    @MainActor
    static func failureMessage(for error: Error, session: SiteWebSession) -> String {
        session.handle(error) ? String(localized: "需要 Cloudflare 验证") : error.localizedDescription
    }
}
