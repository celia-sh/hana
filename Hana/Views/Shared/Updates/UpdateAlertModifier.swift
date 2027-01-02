import Foundation
import SwiftUI

extension View {
    func hanaUpdateAlert(update: Binding<AvailableUpdate?>) -> some View {
        modifier(UpdateAlertModifier(update: update))
    }
}

private struct UpdateAlertModifier: ViewModifier {
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.updateLinkDestination) private var updateLinkDestination = UpdateLinkDestination.defaultValue
    @Binding var update: AvailableUpdate?

    private var isPresented: Binding<Bool> {
        Binding {
            update != nil
        } set: { isPresented in
            if !isPresented {
                update = nil
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .alert(
                update?.title ?? String(localized: "发现新版本"),
                isPresented: isPresented,
                actions: {
                    Button(openButtonTitle) {
                        if let update {
                            openUpdateDestination(update)
                        }
                        update = nil
                    }
                    Button("稍后", role: .cancel) {
                        update = nil
                    }
                },
                message: {
                    Text(update?.message ?? "")
                }
            )
    }

    private var destination: UpdateLinkDestination {
#if os(iOS)
        UpdateLinkDestination(rawValue: updateLinkDestination) ?? .github
#else
        .github
#endif
    }

    private var openButtonTitle: String {
        return destination.buttonTitle
    }

    private func openUpdateDestination(_ update: AvailableUpdate) {
        guard let launchURL = destination.launchURL else {
            openURL(update.releaseURL)
            return
        }

        openURL(launchURL)
    }
}
