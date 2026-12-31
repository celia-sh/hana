import SwiftUI

struct ServiceReloadAction {
    var action: (URL) -> Void

    func callAsFunction(_ baseURL: URL) {
        action(baseURL)
    }
}

private struct ServiceReloadActionKey: EnvironmentKey {
    static let defaultValue = ServiceReloadAction { _ in }
}

extension EnvironmentValues {
    var hanaReloadServices: ServiceReloadAction {
        get { self[ServiceReloadActionKey.self] }
        set { self[ServiceReloadActionKey.self] = newValue }
    }
}
