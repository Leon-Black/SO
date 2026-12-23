import SwiftUI

/// 统一的卡片悬停缩放与投影效果，集中管理参数以便全局维护。
private struct CardHoverEffectModifier: ViewModifier {
    let isHovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let hoverScale: CGFloat = 1.04
    private static let animationDuration: Double = 0.16

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .shadow(
                color: .black.opacity(isHovering ? 0.12 : 0),
                radius: isHovering ? 16 : 4,
                x: 0,
                y: isHovering ? 16 : 4
            )
            .scaleEffect(isHovering && !reduceMotion ? Self.hoverScale : 1)
            .animation(.easeInOut(duration: Self.animationDuration), value: isHovering)
        #else
        content
        #endif
    }
}

extension View {
    func cardHoverEffect(isHovering: Bool) -> some View {
        modifier(CardHoverEffectModifier(isHovering: isHovering))
    }
}

#if DEBUG
#Preview("卡片悬停效果") {
    @Previewable @State var isHovering = false

    HStack(spacing: 24) {
        RoundedRectangle(cornerRadius: 14)
            .fill(.tint.opacity(0.2))
            .frame(width: 140, height: 140)
            .overlay {
                Text("默认状态")
                    .font(.subheadline)
            }
            .cardHoverEffect(isHovering: false)

        RoundedRectangle(cornerRadius: 14)
            .fill(.tint.opacity(0.25))
            .frame(width: 140, height: 140)
            .overlay {
                Text(isHovering ? "悬停中" : "移入预览")
                    .font(.subheadline)
            }
            .cardHoverEffect(isHovering: isHovering)
            .onHover { hovering in
                isHovering = hovering
            }
    }
    .padding(32)
}
#endif
