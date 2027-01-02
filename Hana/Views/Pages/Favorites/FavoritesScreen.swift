import Foundation
import SwiftUI

struct FavoritesScreen: View {
    var body: some View {
        AccountVideoListScreen(
            kind: .favorites,
            title: String(localized: "收藏"),
            emptyTitle: String(localized: "收藏暂无内容"),
            loginMessage: String(localized: "登录后可查看喜欢的影片。")
        )
    }
}
