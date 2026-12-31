#if !os(macOS)
import SwiftUI

struct IOSAccountToolbarButton: View {
    let netEaseStore: NetEaseMusicStore
    let action: () -> Void

    private var activeWebAccount: NetEaseWebCredentials? {
        netEaseStore.isAuthorized ? netEaseStore.webAccountStore.account : nil
    }

    private var accessibilityLabelText: String {
        if let nickname = activeWebAccount?.nickname, !nickname.isEmpty {
            return String(localized: "设置（\(nickname)）")
        }
        return String(localized: "设置")
    }

    var body: some View {
        let buttonSize: CGFloat = 44
        let symbolFontSize: CGFloat = 18
        let avatarPadding: CGFloat = 3
        let avatarSize = buttonSize - avatarPadding * 2
        let account = activeWebAccount

        Button(action: action) {
            Group {
                if let avatarURL = account?.avatarURL {
                    ArtworkView(
                        url: avatarURL,
                        cornerRadius: avatarSize / 2,
                        maxPixelSize: 128,
                        isCircular: true,
                        showsBorder: false,
                        placeholderSymbol: "person.fill"
                    )
                    .id(avatarURL)
                    .frame(width: avatarSize, height: avatarSize)
                    .padding(avatarPadding)
                } else {
                    Image(
                        systemName: account != nil
                            ? "person.crop.circle.badge.checkmark"
                            : "person.crop.circle"
                    )
                    .font(.system(size: symbolFontSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: buttonSize, height: buttonSize)
                }
            }
            .contentShape(.circle)
            .glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabelText)
    }
}
#endif
