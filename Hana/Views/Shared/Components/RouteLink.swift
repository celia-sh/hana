import SwiftUI

/// A pushed screen, tagged with the link that pushed it.
struct RouteEntry: Hashable {
    let route: Route
    let origin: UUID
}

/// A `NavigationLink` for a `Route` that pushes a value only this link uses.
///
/// A SwiftUI bug: when a `List` first appears, a row whose link value is
/// anywhere in the navigation stack shows as selected and stays that way. With
/// plain `Route` values, tapping video X, then the author on its page, opened an
/// author list with X grey; passing through two videos could grey two rows. It
/// showed only when the rows were there on first appearance (a cached list), not
/// when they arrived later from the network, so it came and went. A link whose
/// value was already in the stack also did nothing when tapped.
///
/// Each link here tags its value with its own ID, so only the row that pushed a
/// screen matches it, and its highlight still clears when that screen is popped.
struct RouteLink<Label: View>: View {
    let route: Route
    @ViewBuilder let label: Label

    @State private var origin = UUID()

    init(_ route: Route, @ViewBuilder label: () -> Label) {
        self.route = route
        self.label = label()
    }

    var body: some View {
        NavigationLink(value: RouteEntry(route: route, origin: origin)) {
            label
        }
    }
}
