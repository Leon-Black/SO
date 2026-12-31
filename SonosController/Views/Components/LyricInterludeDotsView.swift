import SwiftUI

/// 前奏或长间奏期间展示的苹果音乐风格三点呼吸进度指示器：
/// - 三个圆点带相位差独立微浮与柔和呼吸，避免同步抖动的机械感；
/// - 使用轻微重叠的缓入缓出曲线依次点亮，体现整段前奏/间奏进度；
/// - 即将开唱前轻盈蓄力微膨后顺滑收起，自然衔接到下一句歌词。
struct LyricInterludeDotsView: View {
    let startTime: Double
    let endTime: Double
    let isPlaying: Bool
    let fallbackTime: Double
    let liveElapsedTime: ((Date) -> Double)?
    let alignment: Alignment
    let horizontalPadding: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var dotSize: CGFloat {
        #if os(macOS)
        14
        #else
        12
        #endif
    }

    private var dotSpacing: CGFloat {
        #if os(macOS)
        11
        #else
        9
        #endif
    }

    var body: some View {
        let shouldRunLiveTimeline = isPlaying
            && liveElapsedTime != nil
            && scenePhase != .background
            && !reduceMotion

        TimelineView(.animation(paused: !shouldRunLiveTimeline)) { context in
            let playbackTime: Double = if isPlaying, let liveElapsedTime {
                liveElapsedTime(context.date)
            } else {
                fallbackTime
            }

            dotsRow(at: playbackTime)
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "前奏或间奏中"))
    }

    private func dotsRow(at playbackTime: Double) -> some View {
        let duration = max(endTime - startTime, 0.01)
        let elapsed = max(playbackTime - startTime, 0)
        let remaining = max(endTime - playbackTime, 0)
        let progress = min(max(elapsed / duration, 0), 1)

        // 开场柔和入场缩放（前 0.4 秒）
        let introScale: CGFloat = if !reduceMotion, elapsed < 0.4 {
            0.86 + 0.14 * CGFloat(Self.smoothstep(elapsed / 0.4))
        } else {
            1.0
        }

        // 开唱前蓄力微膨再轻盈收起
        let closingWindow = min(0.65, duration * 0.25)
        let closingScale: CGFloat
        let closingOpacity: Double
        let closingOffsetY: CGFloat
        if !reduceMotion, closingWindow > 0.1, remaining < closingWindow {
            let t = min(max(1 - remaining / closingWindow, 0), 1)
            if t < 0.45 {
                let swell = Self.smoothstep(t / 0.45)
                closingScale = 1.0 + 0.12 * CGFloat(swell)
                closingOpacity = 1.0
                closingOffsetY = -1.5 * CGFloat(swell)
            } else {
                let collapse = Self.smoothstep((t - 0.45) / 0.55)
                closingScale = 1.12 - 0.57 * CGFloat(collapse)
                closingOpacity = 1.0 - collapse
                closingOffsetY = -1.5 - 3.0 * CGFloat(collapse)
            }
        } else {
            closingScale = 1.0
            closingOpacity = 1.0
            closingOffsetY = 0
        }

        let isAnimatingMotion = isPlaying && !reduceMotion

        return HStack(spacing: dotSpacing) {
            ForEach(0..<3, id: \.self) { index in
                dotView(
                    index: index,
                    progress: progress,
                    playbackTime: playbackTime,
                    isAnimatingMotion: isAnimatingMotion
                )
            }
        }
        .scaleEffect(
            introScale * closingScale,
            anchor: alignment == .leading ? .leading : .center
        )
        .offset(y: closingOffsetY)
        .opacity(closingOpacity)
    }

    private func dotView(
        index: Int,
        progress: Double,
        playbackTime: Double,
        isAnimatingMotion: Bool
    ) -> some View {
        // 相邻圆点点亮区间轻微重叠，形成流动衔接感，并在末尾留出三点齐亮收尾窗
        let segmentStart = Double(index) * 0.29
        let segmentSpan = 0.40
        let rawLocal = min(max((progress - segmentStart) / segmentSpan, 0), 1)
        let lit = Self.smoothstep(rawLocal)

        // 每个圆点独立相位，形成舒缓的错峰波浪悬浮与呼吸
        let phase = playbackTime * 2.1 - Double(index) * 0.65
        let wave = isAnimatingMotion ? sin(phase) : 0
        let normalizedWave = wave * 0.5 + 0.5

        let restingOpacity = 0.22 + (isAnimatingMotion ? 0.06 * normalizedWave : 0)
        let activeOpacity = 0.90 + (isAnimatingMotion ? 0.10 * normalizedWave : 0.10)
        let dotOpacity = restingOpacity + (activeOpacity - restingOpacity) * lit

        let dotScale: CGFloat
        if reduceMotion {
            dotScale = 1.0
        } else {
            let baseScale = 0.78 + 0.22 * CGFloat(lit)
            let breathOffset = isAnimatingMotion ? CGFloat(wave) * (0.04 + 0.03 * CGFloat(lit)) : 0
            dotScale = baseScale + breathOffset
        }

        let floatOffsetY: CGFloat = isAnimatingMotion
            ? -CGFloat(wave) * (1.2 + 0.8 * CGFloat(lit))
            : 0

        let glowOpacity = (0.12 + 0.26 * lit) * (isAnimatingMotion ? (0.85 + 0.15 * normalizedWave) : 1.0)

        return Circle()
            .fill(.white.opacity(dotOpacity))
            .frame(width: dotSize, height: dotSize)
            .scaleEffect(dotScale)
            .offset(y: floatOffsetY)
            .shadow(color: .white.opacity(glowOpacity * lit), radius: 6)
    }

    private static func smoothstep(_ t: Double) -> Double {
        let clamped = min(max(t, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }
}

#if DEBUG
#Preview("前奏三点呼吸") {
    VStack(alignment: .leading, spacing: 24) {
        LyricInterludeDotsView(
            startTime: 0,
            endTime: 15,
            isPlaying: false,
            fallbackTime: 2.0,
            liveElapsedTime: nil,
            alignment: .leading,
            horizontalPadding: 16
        )

        LyricInterludeDotsView(
            startTime: 0,
            endTime: 15,
            isPlaying: false,
            fallbackTime: 7.5,
            liveElapsedTime: nil,
            alignment: .leading,
            horizontalPadding: 16
        )

        LyricInterludeDotsView(
            startTime: 0,
            endTime: 15,
            isPlaying: false,
            fallbackTime: 13.8,
            liveElapsedTime: nil,
            alignment: .leading,
            horizontalPadding: 16
        )
    }
    .padding()
    .background(.black)
}
#endif
