import SwiftUI

/// 歌词视图（含加载骨架屏与真实歌词）的独立视觉样式配置。
/// 所有字号、颜色、间距、对齐、聚焦动效与容器外观均在此集中定义，
/// 确保骨架屏与真实歌词共用同一套排版参数。
struct LyricsStyle: Equatable {
    enum Variant: Equatable {
        case compactCard
        case immersive
    }

    let variant: Variant

    // MARK: - 排版与对齐

    let stackAlignment: HorizontalAlignment
    let textAlignment: TextAlignment
    let frameAlignment: Alignment
    let lineSpacing: CGFloat
    let translationSpacing: CGFloat
    let rowVerticalPadding: CGFloat
    let rowHorizontalPadding: CGFloat
    let rowCornerRadius: CGFloat
    let horizontalPadding: CGFloat
    let defaultVerticalPadding: CGFloat
    let skeletonVerticalPadding: CGFloat

    // MARK: - 字体

    let activeLyricFont: Font
    let inactiveLyricFont: Font
    let translationFont: Font

    // MARK: - 颜色

    let activeLyricColor: Color
    let inactiveLyricColor: Color
    let activeTranslationColor: Color
    let inactiveTranslationColor: Color
    let skeletonTextColor: Color
    let footerColor: Color
    let hoverBackgroundColor: Color
    let pressedBackgroundColor: Color

    // MARK: - 聚焦与遮罩效果

    let usesImmersiveFocus: Bool
    let topEdgeFadeHeight: CGFloat
    let bottomEdgeFadeHeight: CGFloat
    let inactiveScale: CGFloat
    let pressedScale: CGFloat
    let unsyncedOpacity: Double
    let hoverOpacity: Double

    // MARK: - 逐词上浮微动效

    let waveLiftDistance: CGFloat
    let waveRestingOpacity: Double
    let waveGlowOpacity: Double

    // MARK: - 预设样式

    /// 紧凑卡片式（默认用于 iOS 正在播放页）。
    static let compactCard = LyricsStyle(
        variant: .compactCard,
        stackAlignment: .center,
        textAlignment: .center,
        frameAlignment: .center,
        lineSpacing: 8,
        translationSpacing: 4,
        rowVerticalPadding: 6,
        rowHorizontalPadding: 10,
        rowCornerRadius: 10,
        horizontalPadding: 6,
        defaultVerticalPadding: 28,
        skeletonVerticalPadding: 28,
        activeLyricFont: .headline,
        inactiveLyricFont: .body,
        translationFont: .subheadline,
        activeLyricColor: .primary,
        inactiveLyricColor: .secondary,
        activeTranslationColor: .secondary,
        inactiveTranslationColor: .secondary.opacity(0.65),
        skeletonTextColor: .secondary,
        footerColor: .secondary,
        hoverBackgroundColor: .primary.opacity(0.06),
        pressedBackgroundColor: .primary.opacity(0.13),
        usesImmersiveFocus: false,
        topEdgeFadeHeight: 0,
        bottomEdgeFadeHeight: 0,
        inactiveScale: 1.0,
        pressedScale: 0.98,
        unsyncedOpacity: 1.0,
        hoverOpacity: 1.0,
        waveLiftDistance: 3.0,
        waveRestingOpacity: 0.45,
        waveGlowOpacity: 0.0
    )

    /// 沉浸式（macOS 28pt，iOS 22pt，均复用聚焦缩放与渐隐逻辑）。
    static let immersive = LyricsStyle(
        variant: .immersive,
        stackAlignment: .leading,
        textAlignment: .leading,
        frameAlignment: .leading,
        lineSpacing: {
            #if os(macOS)
            14
            #else
            12
            #endif
        }(),
        translationSpacing: {
            #if os(macOS)
            6
            #else
            4
            #endif
        }(),
        rowVerticalPadding: 8,
        rowHorizontalPadding: {
            #if os(macOS)
            16
            #else
            12
            #endif
        }(),
        rowCornerRadius: 12,
        horizontalPadding: {
            #if os(macOS)
            32
            #else
            12
            #endif
        }(),
        defaultVerticalPadding: 28,
        skeletonVerticalPadding: {
            #if os(macOS)
            120
            #else
            72
            #endif
        }(),
        activeLyricFont: {
            #if os(macOS)
            .system(size: 28, weight: .bold).width(.expanded)
            #else
            .system(size: 26, weight: .bold).width(.expanded)
            #endif
        }(),
        inactiveLyricFont: {
            #if os(macOS)
            .system(size: 28, weight: .bold).width(.expanded)
            #else
            .system(size: 26, weight: .bold).width(.expanded)
            #endif
        }(),
        translationFont: {
            #if os(macOS)
            .system(size: 19, weight: .semibold)
            #else
            .system(size: 15, weight: .semibold)
            #endif
        }(),
        activeLyricColor: .white,
        inactiveLyricColor: .white,
        activeTranslationColor: .white.opacity(0.76),
        inactiveTranslationColor: .white.opacity(0.76),
        skeletonTextColor: .white.opacity(0.7),
        footerColor: .white.opacity(0.38),
        hoverBackgroundColor: .white.opacity(0.10),
        pressedBackgroundColor: .white.opacity(0.20),
        usesImmersiveFocus: true,
        topEdgeFadeHeight: {
            #if os(macOS)
            48
            #else
            32
            #endif
        }(),
        bottomEdgeFadeHeight: {
            #if os(macOS)
            48
            #else
            32
            #endif
        }(),
        inactiveScale: 0.86,
        pressedScale: 0.98,
        unsyncedOpacity: 0.88,
        hoverOpacity: 0.92,
        waveLiftDistance: 5.0,
        waveRestingOpacity: 0.36,
        waveGlowOpacity: 0.42
    )

    // MARK: - 动态样式计算

    func lyricFont(isActive: Bool) -> Font {
        isActive ? activeLyricFont : inactiveLyricFont
    }

    func lyricColor(isActive: Bool) -> Color {
        isActive ? activeLyricColor : inactiveLyricColor
    }

    func translationColor(isActive: Bool) -> Color {
        isActive ? activeTranslationColor : inactiveTranslationColor
    }

    func verticalInset(containerHeight: CGFloat, isSynced: Bool) -> CGFloat {
        if usesImmersiveFocus, isSynced {
            return max(containerHeight * 0.44, skeletonVerticalPadding)
        }
        return defaultVerticalPadding
    }

    func blurRadius(
        distanceFromActive: Int,
        isSynced: Bool,
        isUserScrolling: Bool,
        isHovered: Bool,
        reduceMotion: Bool
    ) -> CGFloat {
        guard usesImmersiveFocus, isSynced, !isUserScrolling, !isHovered, !reduceMotion else {
            return 0
        }
        switch distanceFromActive {
        case 0...2:
            return 0
        case 3:
            return 0.55
        default:
            return min(CGFloat(distanceFromActive - 2) * 0.45, 1.5)
        }
    }

    func opacity(
        isActive: Bool,
        distanceFromActive: Int,
        isSynced: Bool,
        isUserScrolling: Bool,
        isHovered: Bool
    ) -> Double {
        guard usesImmersiveFocus, isSynced else {
            return unsyncedOpacity
        }
        if isHovered {
            return isActive ? 1.0 : hoverOpacity
        }
        if isUserScrolling {
            return isActive ? 1.0 : 0.72
        }
        switch distanceFromActive {
        case 0:
            return 1.0
        case 1:
            return 0.45
        case 2:
            return 0.34
        default:
            return max(0.18, 0.32 - Double(distanceFromActive - 2) * 0.04)
        }
    }

    func scale(isActive: Bool, isSynced: Bool, reduceMotion: Bool) -> CGFloat {
        guard usesImmersiveFocus, isSynced, !reduceMotion else {
            return 1.0
        }
        return isActive ? 1.0 : inactiveScale
    }
}

private struct LyricsContainerModifier: ViewModifier {
    let style: LyricsStyle

    func body(content: Content) -> some View {
        switch style.variant {
        case .compactCard:
            content
                .frame(maxWidth: .infinity)
                .frame(height: 280)
                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))
        case .immersive:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    func lyricsContainerStyle(_ style: LyricsStyle) -> some View {
        modifier(LyricsContainerModifier(style: style))
    }
}

/// 歌词行的交互按钮样式：将悬停态（柔和圆角高亮）与点击按压态（加深底色 + 轻微按压缩放）区分开。
struct LyricsRowButtonStyle: ButtonStyle {
    let style: LyricsStyle
    let isHovered: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        let backgroundColor: Color = if isPressed {
            style.pressedBackgroundColor
        } else if isHovered {
            style.hoverBackgroundColor
        } else {
            .clear
        }

        configuration.label
            .background(
                backgroundColor,
                in: .rect(cornerRadius: style.rowCornerRadius)
            )
            .contentShape(.rect(cornerRadius: style.rowCornerRadius))
            .scaleEffect(isPressed && !reduceMotion ? style.pressedScale : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .animation(.easeOut(duration: 0.1), value: isPressed)
    }
}
