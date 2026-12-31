import SwiftUI

struct HanaSelectableRow<Content: View>: View {
    let isSelected: Bool
    let accessibilityLabel: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                HanaSelectionMark(isSelected: isSelected)

                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }
}

/// The circle / checkmark shown on items while a list is selecting.
struct HanaSelectionMark: View {
    let isSelected: Bool
    /// On a cover image: a white ring with a soft shadow, and a white tick on
    /// the accent fill once selected, so it reads on any picture.
    var isOverImage = false

    var body: some View {
        if isOverImage {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.white, Color.accentColor)
                .shadow(color: .black.opacity(0.35), radius: 2)
        } else {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 24)
        }
    }
}
