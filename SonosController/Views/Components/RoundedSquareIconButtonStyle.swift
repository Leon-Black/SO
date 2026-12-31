import SwiftUI

/// 统一的圆角方形图标按钮样式。
/// 尺寸、圆角、形状与交互参数均集中在 `Metrics` 中定义，修改一处即可同步生效于背景与热区。
struct RoundedSquareIconButtonStyle: ButtonStyle {
    enum Metrics {
        static let size: CGFloat = 48
        static let cornerRadius: CGFloat = 14
        static let minCornerRadius: CGFloat = 6
        static let defaultSymbolSize: CGFloat = 16
        static let disabledOpacity: Double = 0.45
        static let pressedScale: CGFloat = 0.94
        static let pressAnimation: Animation = .easeOut(duration: 0.14)

        /// 按按钮容器尺寸以 48→14 为基准等比缩放并向下取整，确保不同尺寸的圆角方形按钮比例协调。
        static func cornerRadius(for containerSize: CGFloat) -> CGFloat {
            max(minCornerRadius, floor(containerSize * (cornerRadius / size)))
        }

        static func shape(for containerSize: CGFloat) -> RoundedRectangle {
            RoundedRectangle(cornerRadius: cornerRadius(for: containerSize), style: .continuous)
        }
    }

    enum ButtonShape: Equatable {
        case roundedSquare
        case circle
    }

    enum Tone {
        /// 标准界面（浅/深色自适应，未选中时使用主前景色，选中时使用主题色）
        case standard
        /// 标准界面次要图标（未选中时使用次要前景色，选中时使用主题色）
        case standardSecondary
        /// 沉浸式深色界面（白色系前景与半透明白底）
        case immersive

        func foregroundColor(
            isSelected: Bool,
            isActiveHighlight: Bool,
            showsRestingBackground: Bool
        ) -> Color {
            switch self {
            case .standard:
                isSelected ? Color.accentColor : Color.primary
            case .standardSecondary:
                isSelected ? Color.accentColor : Color.secondary
            case .immersive:
                if isSelected || isActiveHighlight {
                    .white
                } else {
                    .white.opacity(showsRestingBackground ? 0.65 : 0.82)
                }
            }
        }

        func backgroundColor(
            isSelected: Bool,
            isPressed: Bool,
            isActiveHighlight: Bool,
            showsRestingBackground: Bool
        ) -> Color {
            switch self {
            case .standard, .standardSecondary:
                if isSelected {
                    let opacity = isPressed ? 0.28 : (isActiveHighlight ? 0.22 : 0.14)
                    return Color.accentColor.opacity(opacity)
                }
                if isPressed {
                    return Color.primary.opacity(0.14)
                }
                if isActiveHighlight {
                    return Color.primary.opacity(0.08)
                }
                return showsRestingBackground ? Color.primary.opacity(0.06) : .clear

            case .immersive:
                if isSelected {
                    let opacity = isPressed ? 0.32 : (isActiveHighlight ? 0.26 : 0.18)
                    return .white.opacity(opacity)
                }
                if isPressed {
                    return .white.opacity(0.18)
                }
                if isActiveHighlight {
                    return .white.opacity(0.12)
                }
                return showsRestingBackground ? .white.opacity(0.1) : .clear
            }
        }
    }

    var tone: Tone = .standard
    var shape: ButtonShape = .roundedSquare
    var containerSize: CGFloat = Metrics.size
    var symbolSize: CGFloat = Metrics.defaultSymbolSize
    var isSelected: Bool = false
    var isHighlighted: Bool = false
    var showsRestingBackground: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(
            configuration: configuration,
            tone: tone,
            shape: shape,
            containerSize: containerSize,
            symbolSize: symbolSize,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
            showsRestingBackground: showsRestingBackground
        )
    }
}

private struct StyleBody: View {
    let configuration: ButtonStyle.Configuration
    let tone: RoundedSquareIconButtonStyle.Tone
    let shape: RoundedSquareIconButtonStyle.ButtonShape
    let containerSize: CGFloat
    let symbolSize: CGFloat
    let isSelected: Bool
    let isHighlighted: Bool
    let showsRestingBackground: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var isActiveHighlight: Bool {
        isEnabled && (isHovering || isHighlighted)
    }

    private var resolvedShape: AnyShape {
        switch shape {
        case .roundedSquare:
            AnyShape(RoundedSquareIconButtonStyle.Metrics.shape(for: containerSize))
        case .circle:
            AnyShape(Circle())
        }
    }

    var body: some View {
        let buttonShape = resolvedShape

        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: symbolSize, weight: .semibold))
            .imageScale(.medium)
            .foregroundStyle(
                tone.foregroundColor(
                    isSelected: isSelected,
                    isActiveHighlight: isActiveHighlight,
                    showsRestingBackground: showsRestingBackground
                )
            )
            .frame(
                width: containerSize,
                height: containerSize
            )
            .background(
                tone.backgroundColor(
                    isSelected: isSelected,
                    isPressed: configuration.isPressed,
                    isActiveHighlight: isActiveHighlight,
                    showsRestingBackground: showsRestingBackground
                ),
                in: buttonShape
            )
            .contentShape(buttonShape)
            .buttonPressFeedback(isPressed: configuration.isPressed)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

extension ButtonStyle where Self == RoundedSquareIconButtonStyle {
    static func roundedSquareIcon(
        tone: RoundedSquareIconButtonStyle.Tone = .standard,
        shape: RoundedSquareIconButtonStyle.ButtonShape = .roundedSquare,
        containerSize: CGFloat = RoundedSquareIconButtonStyle.Metrics.size,
        symbolSize: CGFloat = RoundedSquareIconButtonStyle.Metrics.defaultSymbolSize,
        isSelected: Bool = false,
        isHighlighted: Bool = false,
        showsRestingBackground: Bool = false
    ) -> RoundedSquareIconButtonStyle {
        RoundedSquareIconButtonStyle(
            tone: tone,
            shape: shape,
            containerSize: containerSize,
            symbolSize: symbolSize,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
            showsRestingBackground: showsRestingBackground
        )
    }
}

#if DEBUG
#Preview("圆角方形按钮样式") {
    VStack(spacing: 20) {
        HStack(spacing: 12) {
            Button("上一首", systemImage: "backward.fill") {}
                .buttonStyle(.roundedSquareIcon(symbolSize: 16))
            Button("随机播放", systemImage: "shuffle") {}
                .buttonStyle(.roundedSquareIcon(symbolSize: 15, isSelected: true))
            Button("翻译", systemImage: "character.bubble") {}
                .buttonStyle(.roundedSquareIcon(tone: .standardSecondary, showsRestingBackground: true))
        }
        .padding()

        HStack(spacing: 12) {
            Button("播放", systemImage: "play.fill") {}
                .buttonStyle(.roundedSquareIcon(tone: .immersive, symbolSize: 24))
            Button("歌词", systemImage: "quote.bubble") {}
                .buttonStyle(.roundedSquareIcon(tone: .immersive, isSelected: true))
            Button("翻译", systemImage: "character.bubble") {}
                .buttonStyle(.roundedSquareIcon(tone: .immersive, showsRestingBackground: true))
        }
        .padding()
        .background(.black.opacity(0.85), in: .rect(cornerRadius: 16))
    }
    .padding()
}
#endif
