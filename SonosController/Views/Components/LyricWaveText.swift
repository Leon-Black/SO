import SwiftUI

/// 标记歌词文本中每个逐字词元的序号，
/// 供自定义文本渲染器在不破坏系统排版与换行的前提下施加逐字上浮微动效。
struct LyricWordIndexAttribute: TextAttribute {
    let index: Int
}

/// 基于真实逐字时间戳的文本渲染器：
/// 根据当前实时播放时间与每个词元的真实起止时间，逐词/逐字呈现轻盈上浮、点亮与柔和微光。
struct LyricWordTimedTextRenderer: TextRenderer {
    let playbackTime: Double
    let isActive: Bool
    let words: [LyricWord]
    let liftDistance: CGFloat
    let restingOpacity: Double
    let glowOpacity: Double

    /// 预留上下绘制溢出区，避免字符上浮或长拖音微光阴影被边界裁切，且不改变布局高度。
    var displayPadding: EdgeInsets {
        let vertical = liftDistance * 1.4 + 12
        return EdgeInsets(top: vertical, leading: 8, bottom: vertical, trailing: 8)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard isActive, !words.isEmpty else {
            for line in layout {
                for run in line {
                    context.draw(run, options: .disablesSubpixelQuantization)
                }
            }
            return
        }

        for line in layout {
            for run in line {
                guard let wordIndex = run[LyricWordIndexAttribute.self]?.index,
                      wordIndex < words.count else {
                    context.draw(run, options: .disablesSubpixelQuantization)
                    continue
                }

                let word = words[wordIndex]
                // 极短词元保留最少 0.14 秒的过渡时长，避免生硬跳变；长音按真实时长舒展推进
                let duration = max(word.duration, 0.14)
                let elapsed = playbackTime - word.startTime

                // 快路径：尚未唱到或已完全唱完的词元整块绘制，避免无谓的逐字形重绘开销
                if elapsed <= 0 {
                    drawRestingRun(run, in: &context)
                    continue
                }
                if elapsed >= duration {
                    context.draw(run, options: .disablesSubpixelQuantization)
                    continue
                }

                let sustainEmphasis = Self.sustainEmphasis(for: duration)

                if shouldAnimateByLetter(word.text),
                   let letterRange = activeLetterSliceRange(for: word.text, totalSlices: run.count),
                   letterRange.count >= 2 {
                    drawRunByLetter(
                        run,
                        letterRange: letterRange,
                        elapsed: elapsed,
                        duration: duration,
                        sustainEmphasis: sustainEmphasis,
                        in: &context
                    )
                } else {
                    let localProgress = min(max(elapsed / duration, 0), 1)
                    drawRun(
                        run,
                        progress: localProgress,
                        sustainEmphasis: sustainEmphasis,
                        in: &context
                    )
                }
            }
        }
    }

    private func drawRestingRun(
        _ run: Text.Layout.Run,
        in context: inout GraphicsContext
    ) {
        var copy = context
        copy.translateBy(x: 0, y: liftDistance)
        copy.opacity *= restingOpacity
        copy.draw(run, options: .disablesSubpixelQuantization)
    }

    private func drawRun(
        _ run: Text.Layout.Run,
        progress: Double,
        sustainEmphasis: Double,
        in context: inout GraphicsContext
    ) {
        var copy = context
        applyWaveTransform(to: &copy, progress: progress, sustainEmphasis: sustainEmphasis)
        copy.draw(run, options: .disablesSubpixelQuantization)
    }

    /// 英文单词在整词时长内按字形切片错峰上浮：
    /// 每个字母占约一半词长作为过渡窗并相互重叠，使波浪从首字母平滑推进到尾字母且严丝合缝对齐整词起止时间。
    private func drawRunByLetter(
        _ run: Text.Layout.Run,
        letterRange: Range<Int>,
        elapsed: Double,
        duration: Double,
        sustainEmphasis: Double,
        in context: inout GraphicsContext
    ) {
        let letterCount = letterRange.count
        let letterDuration = min(max(duration * 0.48, 0.12), duration)
        let staggerSpan = max(duration - letterDuration, 0)
        let maxIndex = Double(letterCount - 1)

        for (sliceIndex, slice) in run.enumerated() {
            let clampedSlice = min(max(sliceIndex, letterRange.lowerBound), letterRange.upperBound - 1)
            let letterOffset = Double(clampedSlice - letterRange.lowerBound)
            let letterDelay = staggerSpan * (letterOffset / maxIndex)
            let localProgress = min(max((elapsed - letterDelay) / letterDuration, 0), 1)

            var copy = context
            applyWaveTransform(to: &copy, progress: localProgress, sustainEmphasis: sustainEmphasis)
            copy.draw(slice, options: .disablesSubpixelQuantization)
        }
    }

    private func applyWaveTransform(
        to context: inout GraphicsContext,
        progress: Double,
        sustainEmphasis: Double
    ) {
        let liftFactor = easedLift(progress)
        let opacityFactor = easedOpacity(progress)
        let rawGlow = sin(progress * .pi)
        let glowFactor = sustainEmphasis > 0 ? pow(max(rawGlow, 0), 0.72) : rawGlow

        let baseLift = liftDistance * (1 - liftFactor)
        let sustainFloat = liftDistance * 0.35 * CGFloat(sustainEmphasis * glowFactor)
        context.translateBy(x: 0, y: baseLift - sustainFloat)
        context.opacity *= restingOpacity + (1 - restingOpacity) * opacityFactor

        if glowOpacity > 0, glowFactor > 0.02 {
            let effectiveGlowOpacity = min(glowOpacity * (1 + 0.45 * sustainEmphasis), 0.85)
            let effectiveGlowRadius: CGFloat = 6 + 5 * CGFloat(sustainEmphasis)
            context.addFilter(
                .shadow(
                    color: .white.opacity(effectiveGlowOpacity * glowFactor),
                    radius: effectiveGlowRadius
                )
            )
        }
    }

    /// 长拖音（>= 0.85 秒）返回 0...1 的强调系数，在 2.0 秒处达到满额。
    private static func sustainEmphasis(for duration: Double) -> Double {
        guard duration >= 0.85 else { return 0 }
        return min((duration - 0.85) / 1.15, 1.0)
    }

    /// 仅对包含至少 2 个拉丁字母且不含表意文字的词元启用逐字母上浮，
    /// 保持中文逐字、单字母词与纯标点的既有节奏不变。
    private func shouldAnimateByLetter(_ text: String) -> Bool {
        var latinLetterCount = 0
        for scalar in text.unicodeScalars {
            if scalar.properties.isIdeographic {
                return false
            }
            if isLatinLetter(scalar) {
                latinLetterCount += 1
            }
        }
        return latinLetterCount >= 2
    }

    private func isLatinLetter(_ scalar: UnicodeScalar) -> Bool {
        guard scalar.properties.isAlphabetic else { return false }
        switch scalar.value {
        case 0x0041...0x005A, // 基本拉丁大写 A-Z
             0x0061...0x007A, // 基本拉丁小写 a-z
             0x00C0...0x024F: // 拉丁补充与扩展字母（如 é, ñ）
            return true
        default:
            return false
        }
    }

    /// 剔除词元首尾空白对应的字形切片，避免尾随空格分摊时长导致最后一个字母偏早落位。
    private func activeLetterSliceRange(for text: String, totalSlices: Int) -> Range<Int>? {
        guard totalSlices >= 2 else { return nil }

        let leadingSpaces = text.prefix(while: \.isWhitespace).count
        let trailingSpaces = text.reversed().prefix(while: \.isWhitespace).count

        let lower = min(leadingSpaces, totalSlices)
        let upper = max(lower, totalSlices - trailingSpaces)
        guard upper - lower >= 2 else { return nil }
        return lower..<upper
    }

    /// 带轻微弹性过冲的上浮曲线：在字词唱到时轻盈浮起再平稳落位。
    private func easedLift(_ t: Double) -> CGFloat {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        let overshoot = 1.25
        let shifted = t - 1
        let value = 1 + (overshoot + 1) * pow(shifted, 3) + overshoot * pow(shifted, 2)
        return CGFloat(value)
    }

    /// 柔和的点亮缓出曲线。
    private func easedOpacity(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        return 1 - pow(1 - t, 2.0)
    }
}

/// 逐字歌词文本视图：
/// - 仅当歌词行包含真实逐字时间戳时启用逐词/逐字上浮微动效；
/// - 逐字行在激活与非激活态间保持统一的视图结构身份，避免受外层动画影响触发交叉淡入淡出重影；
/// - 播放中仅当前高亮的 1 行取消时间线暂停以直连屏幕刷新率，其余行保持暂停零重绘开销。
struct LyricWaveText: View {
    let text: String
    let words: [LyricWord]?
    let isActive: Bool
    let isSynced: Bool
    let isPlaying: Bool
    let fallbackTime: Double
    let liveElapsedTime: ((Date) -> Double)?
    let timeLeadOffset: Double
    let liftDistance: CGFloat
    let restingOpacity: Double
    let glowOpacity: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let cachedAttributedText: Text?

    init(
        text: String,
        words: [LyricWord]?,
        isActive: Bool,
        isSynced: Bool,
        isPlaying: Bool,
        fallbackTime: Double,
        liveElapsedTime: ((Date) -> Double)?,
        timeLeadOffset: Double,
        liftDistance: CGFloat,
        restingOpacity: Double,
        glowOpacity: Double
    ) {
        self.text = text
        self.words = words
        self.isActive = isActive
        self.isSynced = isSynced
        self.isPlaying = isPlaying
        self.fallbackTime = fallbackTime
        self.liveElapsedTime = liveElapsedTime
        self.timeLeadOffset = timeLeadOffset
        self.liftDistance = liftDistance
        self.restingOpacity = restingOpacity
        self.glowOpacity = glowOpacity
        if let words, !words.isEmpty, isSynced, liftDistance > 0 {
            self.cachedAttributedText = Self.wordAttributedText(for: words)
        } else {
            self.cachedAttributedText = nil
        }
    }

    var body: some View {
        if let words,
           let attributedText = cachedAttributedText,
           !reduceMotion {
            let shouldRunLiveTimeline = isActive
                && isPlaying
                && liveElapsedTime != nil
                && scenePhase != .background

            TimelineView(.animation(paused: !shouldRunLiveTimeline)) { context in
                let rawPlaybackTime: Double = if isActive, isPlaying, let liveElapsedTime {
                    liveElapsedTime(context.date)
                } else {
                    fallbackTime
                }
                let effectiveLead = (isPlaying && rawPlaybackTime > 0.01) ? timeLeadOffset : 0
                let playbackTime = rawPlaybackTime + effectiveLead

                renderedText(
                    attributedText: attributedText,
                    words: words,
                    isActive: isActive,
                    playbackTime: playbackTime
                )
            }
        } else {
            Text(text)
        }
    }

    private func renderedText(
        attributedText: Text,
        words: [LyricWord],
        isActive: Bool,
        playbackTime: Double
    ) -> some View {
        attributedText
            .textRenderer(
                LyricWordTimedTextRenderer(
                    playbackTime: playbackTime,
                    isActive: isActive,
                    words: words,
                    liftDistance: liftDistance,
                    restingOpacity: restingOpacity,
                    glowOpacity: glowOpacity
                )
            )
    }

    private static func wordAttributedText(for words: [LyricWord]) -> Text {
        words.enumerated().reduce(Text(verbatim: "")) { partial, item in
            let piece = Text(verbatim: item.element.text)
                .customAttribute(LyricWordIndexAttribute(index: item.offset))
            return Text("\(partial)\(piece)")
        }
    }
}
