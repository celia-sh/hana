import SwiftUI

struct ProfileAccountHeader: View {
    let displayName: String
    let subtitle: String
    let avatarURL: URL?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ProfileAvatarView(url: avatarURL)

            VStack(alignment: .leading, spacing: 4) {
                Text(displayName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)

                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct ProfileAvatarView: View {
    let url: URL?

    var body: some View {
        ZStack {
            Circle()
                .fill(.secondary.opacity(0.16))

            CoverView(url: url, fallbackSystemImage: "person.crop.circle.fill", blurInDemoMode: false)
        }
        .frame(width: 56, height: 56)
        .clipShape(Circle())
    }
}
