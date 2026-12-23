import SwiftUI

/// 沉浸式界面使用的胶囊文字按钮样式，复用现有图标按钮的色调与按压反馈逻辑。
struct ImmersiveCapsuleButtonStyle: ButtonStyle {
    var tone: RoundedSquareIconButtonStyle.Tone = .immersive
    var horizontalPadding: CGFloat = 8
    var verticalPadding: CGFloat = 4
    var showsRestingBackground: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        ImmersiveCapsuleButtonBody(
            configuration: configuration,
            tone: tone,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            showsRestingBackground: showsRestingBackground
        )
    }
}

private struct ImmersiveCapsuleButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let tone: RoundedSquareIconButtonStyle.Tone
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let showsRestingBackground: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var isActiveHighlight: Bool {
        isEnabled && isHovering
    }

    var body: some View {
        configuration.label
            .font(.footnote.weight(.medium))
            .foregroundStyle(
                tone.foregroundColor(
                    isSelected: false,
                    isActiveHighlight: isActiveHighlight,
                    showsRestingBackground: showsRestingBackground
                )
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                tone.backgroundColor(
                    isSelected: false,
                    isPressed: configuration.isPressed,
                    isActiveHighlight: isActiveHighlight,
                    showsRestingBackground: showsRestingBackground
                ),
                in: .capsule
            )
            .contentShape(.capsule)
            .buttonPressFeedback(isPressed: configuration.isPressed)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

extension ButtonStyle where Self == ImmersiveCapsuleButtonStyle {
    static func immersiveCapsule(
        tone: RoundedSquareIconButtonStyle.Tone = .immersive,
        horizontalPadding: CGFloat = 8,
        verticalPadding: CGFloat = 4,
        showsRestingBackground: Bool = true
    ) -> ImmersiveCapsuleButtonStyle {
        ImmersiveCapsuleButtonStyle(
            tone: tone,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            showsRestingBackground: showsRestingBackground
        )
    }
}

#if DEBUG
#Preview("沉浸式胶囊按钮") {
    HStack(spacing: 12) {
        Button("清除") {}
            .buttonStyle(.immersiveCapsule())
        Button("清除") {}
            .buttonStyle(.immersiveCapsule())
            .disabled(true)
    }
    .padding(24)
    .background(.black)
}
#endif
