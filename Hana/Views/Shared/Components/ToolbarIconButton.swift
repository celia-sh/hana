import SwiftUI

/// A toolbar action that always carries both a title and a symbol, so the system can
/// pick the right representation (icon in bars, title in overflow menus and vertical bars).
struct ToolbarIconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: systemImage, role: role, action: action)
    }
}

/// A sheet's cancel / confirm / destructive action. iOS shows the symbol in the sheet's
/// bar; macOS shows a titled push button, which is what macOS sheets use.
struct SheetActionButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var role: ButtonRole? = nil
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            if isWorking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(title)
            } else {
                Label(title, systemImage: systemImage)
                    .sheetActionLabelStyle()
            }
        }
        .sheetCancelTint(role == .cancel)
    }
}

private extension View {
    /// The app-wide accent tint colours every bordered button on macOS; a sheet's
    /// Cancel button should stay neutral there.
    @ViewBuilder
    func sheetCancelTint(_ isCancel: Bool) -> some View {
#if os(macOS)
        if isCancel {
            tint(.primary)
        } else {
            self
        }
#else
        self
#endif
    }

    @ViewBuilder
    func sheetActionLabelStyle() -> some View {
#if os(macOS)
        labelStyle(.titleOnly)
#else
        self
#endif
    }
}
