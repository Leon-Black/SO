import SwiftUI

/// 歌词视图（含加载骨架屏与真实歌词）的独立视觉样式配置。
/// 所有字号、颜色、间距、对齐、聚焦动效与容器外观均在此集中定义，
/// 确保骨架屏与真实歌词共用同一套排版参数。
struct LyricsStyle: Equatable {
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

    let lyricFont: Font
    let translationFont: Font

    // MARK: - 颜色

    let lyricColor: Color
    let translationColor: Color
    let skeletonTextColor: Color
    let footerColor: Color
    let hoverBackgroundColor: Color
    let pressedBackgroundColor: Color

    // MARK: - 聚焦与遮罩效果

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

    /// 沉浸式（macOS 28pt，iOS 26pt，聚焦缩放、景深模糊与上下渐隐）。
    static let immersive = LyricsStyle(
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
        lyricFont: {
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
        lyricColor: .white,
        translationColor: .white.opacity(0.76),
        skeletonTextColor: .white.opacity(0.7),
        footerColor: .white.opacity(0.38),
        hoverBackgroundColor: .white.opacity(0.10),
        pressedBackgroundColor: .white.opacity(0.20),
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

    func topVerticalInset(containerHeight: CGFloat, isSynced: Bool) -> CGFloat {
        if isSynced {
            return max(containerHeight * 0.28, skeletonVerticalPadding)
        }
        return defaultVerticalPadding
    }

    func bottomVerticalInset(containerHeight: CGFloat, isSynced: Bool) -> CGFloat {
        if isSynced {
            return max(containerHeight * 0.62, skeletonVerticalPadding)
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
        guard isSynced, !isUserScrolling, !isHovered, !reduceMotion else {
            return 0
        }
        #if os(macOS)
        switch distanceFromActive {
        case 0...2:
            return 0
        case 3:
            return 0.55
        default:
            return min(CGFloat(distanceFromActive - 2) * 0.45, 1.5)
        }
        #else
        switch distanceFromActive {
        case 0:
            return 0
        case 1:
            return 0.4
        case 2:
            return 1.0
        default:
			return 1.8
        }
        #endif
    }

    func opacity(
        isActive: Bool,
        distanceFromActive: Int,
        isSynced: Bool,
        isUserScrolling: Bool,
        isHovered: Bool
    ) -> Double {
        guard isSynced else {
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
        guard isSynced, !reduceMotion else {
            return 1.0
        }
        return isActive ? 1.0 : inactiveScale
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

#if DEBUG
private enum LyricsStylePreviewData {
    static let document = LyricsDocument(
        lines: [
            LyricLine(id: 0, time: 0, text: "City lights are fading out behind the rain", translation: "城市灯火在雨幕后渐渐淡去"),
            LyricLine(id: 1, time: 8, text: "Every quiet street remembers your name", translation: "每条安静的街道都记得你的名字"),
            LyricLine(id: 2, time: 16, text: "We were chasing echoes through the midnight air", translation: "我们在午夜空气里追逐回声"),
            LyricLine(id: 3, time: 24, text: "Waiting for the morning without a care", translation: "无忧无虑地等待清晨到来"),
            LyricLine(id: 4, time: 32, text: "Hold onto the rhythm while the room stands still", translation: "当房间静止时紧紧抓住这段节拍"),
            LyricLine(id: 5, time: 40, text: "Every single note is glowing on the windowsill", translation: "每一个音符都在窗台上微微发亮"),
            LyricLine(id: 6, time: 48, text: "Floating like a lantern over silver waves", translation: "宛如灯笼漂浮在银色波浪之上"),
            LyricLine(id: 7, time: 56, text: "Keeping all the melodies we tried to save", translation: "珍藏着我们曾努力留住的所有旋律"),
            LyricLine(id: 8, time: 64, text: "Softly till the night turns into gold", translation: "轻柔直到黑夜化作金色晨光")
        ],
        isSynced: true,
        source: "网易云音乐"
    )
}

#Preview("沉浸式样式") {
    LyricsView(
        state: .loaded(LyricsStylePreviewData.document),
        currentTime: 34,
        style: .immersive,
        onSeek: { _ in },
        onRetry: {}
    )
    .background(
        LinearGradient(
            colors: [
                Color(red: 0.13, green: 0.17, blue: 0.28),
                Color(red: 0.08, green: 0.10, blue: 0.18),
                Color(red: 0.18, green: 0.11, blue: 0.20)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )
    #if os(macOS)
    .frame(width: 520, height: 680)
    #endif
}
#endif
