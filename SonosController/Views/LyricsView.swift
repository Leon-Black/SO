import SwiftUI

struct LyricsView: View, Equatable {
    let state: LyricsLoadState
    let currentTime: Double
    var isPlaying: Bool = false
    var liveElapsedTime: ((Date) -> Double)? = nil
    var style: LyricsStyle = .immersive
    let onSeek: (Double) -> Void
    let onRetry: () -> Void

    @AppStorage("showLyricsTranslation") private var showTranslation = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUserScrolling = false
    @State private var hoveredLineID: Int?
    @State private var resumeAutoFollowTask: Task<Void, Never>?
    @State private var scrollPosition = ScrollPosition()

    init(
        state: LyricsLoadState,
        currentTime: Double,
        isPlaying: Bool = false,
        liveElapsedTime: ((Date) -> Double)? = nil,
        style: LyricsStyle = .immersive,
        onSeek: @escaping (Double) -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.state = state
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.liveElapsedTime = liveElapsedTime
        self.style = style
        self.onSeek = onSeek
        self.onRetry = onRetry
    }

    var body: some View {
        Group {
            switch state {
            case .idle:
                EmptyStateView(
                    String(localized: "暂无播放内容"),
                    systemImage: "music.note",
                    description: String(localized: "开始播放歌曲后将自动匹配歌词")
                )
            case .loading:
                loadingView
            case .empty:
                EmptyStateView(
                    String(localized: "暂未找到歌词"),
                    systemImage: "quote.bubble",
                    description: String(localized: "当前曲目未在歌词库中匹配到内容")
                ) {
                    Button("重新查找", action: onRetry)
                }
            case .failed(let message):
                EmptyStateView(
                    String(localized: "加载失败"),
                    systemImage: "exclamationmark.triangle",
                    description: message
                ) {
                    Button("重试", action: onRetry)
                }
            case .loaded(let document):
                syncedLyricsView(for: document)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .onDisappear {
            hoveredLineID = nil
            resumeAutoFollowTask?.cancel()
        }
    }

    private var loadingView: some View {
        ScrollView {
            LazyVStack(alignment: style.stackAlignment, spacing: style.lineSpacing) {
                ForEach(LyricLine.skeletonLines) { line in
                    VStack(alignment: style.stackAlignment, spacing: style.translationSpacing) {
                        Text(line.text)
                            .font(style.lyricFont)
                            .foregroundStyle(style.skeletonTextColor)
                            .multilineTextAlignment(style.textAlignment)
                    }
                    .frame(maxWidth: .infinity, alignment: style.frameAlignment)
                    .padding(.horizontal, style.rowHorizontalPadding)
                    .padding(.vertical, style.rowVerticalPadding)
                }
            }
            .padding(.horizontal, style.horizontalPadding)
            .padding(.vertical, style.skeletonVerticalPadding)
        }
        .scrollDisabled(true)
        .verticalEdgeFade(top: style.topEdgeFadeHeight, bottom: style.bottomEdgeFadeHeight)
        .skeletonLoading(accessibilityLabel: String(localized: "正在查找歌词"))
    }

    private struct LyricInterlude: Equatable {
        let scrollID: Int
        let startTime: Double
        let endTime: Double
        let nextLineIndex: Int
    }

    private enum FocusTarget: Equatable {
        case interlude(LyricInterlude)
        case line(index: Int, id: Int)

        var scrollID: Int {
            switch self {
            case .interlude(let interlude):
                interlude.scrollID
            case .line(_, let id):
                id
            }
        }
    }

    private static let focusScrollAnchor = UnitPoint(x: 0.5, y: 0.15)

    @ViewBuilder
    private func syncedLyricsView(for document: LyricsDocument) -> some View {
        let focusTarget = Self.activeFocusTarget(in: document, currentTime: currentTime)
        let activeLineIndex: Int? = if case .line(let index, _) = focusTarget { index } else { nil }
        let activeInterlude: LyricInterlude? = if case .interlude(let interlude) = focusTarget { interlude } else { nil }
        let activeScrollID = focusTarget?.scrollID

        GeometryReader { geometry in
            let topInset = style.topVerticalInset(
                containerHeight: geometry.size.height,
                isSynced: document.isSynced
            )
            let bottomInset = style.bottomVerticalInset(
                containerHeight: geometry.size.height,
                isSynced: document.isSynced
            )

            ScrollView(.vertical) {
                VStack(
                    alignment: style.stackAlignment,
                    spacing: style.lineSpacing
                ) {
                    ForEach(Array(document.lines.enumerated()), id: \.element.id) { index, line in
                        if let interlude = activeInterlude, interlude.nextLineIndex == index {
                            LyricInterludeDotsView(
                                startTime: interlude.startTime,
                                endTime: interlude.endTime,
                                isPlaying: isPlaying,
                                fallbackTime: currentTime,
                                liveElapsedTime: liveElapsedTime,
                                alignment: style.frameAlignment,
                                horizontalPadding: style.rowHorizontalPadding
                            )
                            .id(interlude.scrollID)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(
                                        with: .scale(
                                            scale: 0.72,
                                            anchor: style.frameAlignment == .leading ? .leading : .center
                                        )
                                    )
                            )
                        }

                        let isActive = document.isSynced && index == activeLineIndex
                        let distance = Self.distanceFromFocus(for: index, focusTarget: focusTarget)
                        lyricRow(
                            line: line,
                            isActive: isActive,
                            distanceFromActive: distance,
                            isSynced: document.isSynced,
                            showTranslation: showTranslation
                        )
                    }

//                    Text(footerText(for: document))
//                        .font(.caption2)
//                        .foregroundStyle(style.footerColor)
//                        .frame(maxWidth: .infinity, alignment: style.frameAlignment)
//                        .padding(.horizontal, style.rowHorizontalPadding)
//                        .padding(.top, 16)
                }
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.44, bounce: 0.14),
                    value: activeInterlude?.scrollID
                )
                .scrollTargetLayout()
                .padding(.horizontal, style.horizontalPadding)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
            }
            .scrollPosition($scrollPosition, anchor: Self.focusScrollAnchor)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, newPhase in
                guard document.isSynced else { return }
                switch newPhase {
                case .interacting, .decelerating:
                    resumeAutoFollowTask?.cancel()
                    if !isUserScrolling {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isUserScrolling = true
                        }
                    }
                case .idle:
                    guard isUserScrolling else { return }
                    scheduleResumeAutoFollow(for: document)
                default:
                    break
                }
            }
            .onAppear {
                if scrollPosition.viewID(type: Int.self) == nil {
                    let initialID = activeScrollID ?? document.lines.first?.id
                    scrollToActiveLine(initialID, animated: false)
                }
            }
            .onChange(of: document) { _, newDocument in
                resumeAutoFollowTask?.cancel()
                resumeAutoFollowTask = nil
                isUserScrolling = false
                let targetID = Self.activeFocusTarget(in: newDocument, currentTime: currentTime)?.scrollID
                    ?? newDocument.lines.first?.id
                scrollToActiveLine(targetID, animated: false)
            }
            .onChange(of: activeScrollID) { _, newID in
                guard !isUserScrolling else { return }
                scrollToActiveLine(newID, animated: !reduceMotion)
            }
            .verticalEdgeFade(top: style.topEdgeFadeHeight, bottom: style.bottomEdgeFadeHeight)
        }
    }

    @ViewBuilder
    private func lyricRow(
        line: LyricLine,
        isActive: Bool,
        distanceFromActive: Int,
        isSynced: Bool,
        showTranslation: Bool
    ) -> some View {
        let isInteractive = isSynced && line.time != nil
        let isHovered = isInteractive && hoveredLineID == line.id
        let effectiveBlur = style.blurRadius(
            distanceFromActive: distanceFromActive,
            isSynced: isSynced,
            isUserScrolling: isUserScrolling,
            isHovered: isHovered,
            reduceMotion: reduceMotion
        )
        let effectiveOpacity = style.opacity(
            isActive: isActive,
            distanceFromActive: distanceFromActive,
            isSynced: isSynced,
            isUserScrolling: isUserScrolling,
            isHovered: isHovered
        )
        let scaleFactor = style.scale(
            isActive: isActive,
            isSynced: isSynced,
            reduceMotion: reduceMotion
        )

        let rippleDelay = (reduceMotion || isUserScrolling)
            ? 0
            : min(Double(distanceFromActive), 4) * 0.025

        let content = VStack(alignment: style.stackAlignment, spacing: style.translationSpacing) {
            LyricWaveText(
                text: line.text,
                words: line.words,
                isActive: isActive,
                isSynced: isSynced,
                isPlaying: isPlaying,
                fallbackTime: currentTime,
                liveElapsedTime: liveElapsedTime,
                timeLeadOffset: 0.06,
                liftDistance: style.waveLiftDistance,
                restingOpacity: style.waveRestingOpacity,
                glowOpacity: style.waveGlowOpacity
            )
            .font(style.lyricFont)
            .foregroundStyle(style.lyricColor)
            .multilineTextAlignment(style.textAlignment)

            if showTranslation, let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(style.translationFont)
                    .foregroundStyle(style.translationColor)
                    .multilineTextAlignment(style.textAlignment)
            }
        }
        .frame(maxWidth: .infinity, alignment: style.frameAlignment)
        .padding(.horizontal, style.rowHorizontalPadding)
        .padding(.vertical, style.rowVerticalPadding)
        .geometryGroup()
        .scaleEffect(scaleFactor, anchor: style.frameAlignment == .leading ? .leading : .center)
        .opacity(effectiveOpacity)
        .blur(radius: effectiveBlur)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.12),
            value: isActive
        )
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.36).delay(rippleDelay),
            value: distanceFromActive
        )
        .animation(.easeOut(duration: 0.22), value: isUserScrolling)
        .animation(.easeOut(duration: 0.14), value: isHovered)

        if isSynced, let time = line.time {
            Button {
                resumeAutoFollowTask?.cancel()
                isUserScrolling = false
                onSeek(time)
            } label: {
                content
            }
            .buttonStyle(LyricsRowButtonStyle(style: style, isHovered: isHovered))
            .onHover { hovering in
                hoveredLineID = hovering ? line.id : (hoveredLineID == line.id ? nil : hoveredLineID)
            }
            .accessibilityHint("点击跳转到该句歌词时间点")
        } else {
            content
        }
    }

    static func == (lhs: LyricsView, rhs: LyricsView) -> Bool {
        guard lhs.state == rhs.state,
              lhs.isPlaying == rhs.isPlaying,
              lhs.style == rhs.style else {
            return false
        }
        guard case .loaded(let document) = lhs.state, document.isSynced else {
            return true
        }
        let lhsFocus = Self.activeFocusTarget(in: document, currentTime: lhs.currentTime)
        let rhsFocus = Self.activeFocusTarget(in: document, currentTime: rhs.currentTime)
        guard lhsFocus == rhsFocus else {
            return false
        }
        return lhs.isPlaying || lhs.currentTime == rhs.currentTime
    }

    private static let introInterludeMinimumDuration: Double = 4.0
    private static let timedInterludeMinimumGap: Double = 5.0
    private static let untimedInterludeMinimumSpan: Double = 10.0
    private static let estimatedLineDuration: Double = 4.0

    private static func distanceFromFocus(for index: Int, focusTarget: FocusTarget?) -> Int {
        switch focusTarget {
        case .line(let activeIndex, _):
            abs(index - activeIndex)
        case .interlude(let interlude):
            index < interlude.nextLineIndex
                ? (interlude.nextLineIndex - index)
                : (index - interlude.nextLineIndex + 1)
        case nil:
            index + 1
        }
    }

    private static func activeFocusTarget(in document: LyricsDocument, currentTime: Double) -> FocusTarget? {
        guard document.isSynced else { return nil }
        let leadOffset = currentTime > 0.01 ? 0.15 : 0
        let threshold = currentTime + leadOffset
        let matchedIndex = activeLineIndex(in: document, currentTime: currentTime)

        if matchedIndex == nil {
            if let firstTimed = document.lines.enumerated().first(where: { $0.element.time != nil }),
               let firstTime = firstTimed.element.time,
               firstTime >= introInterludeMinimumDuration,
               threshold < firstTime {
                return .interlude(
                    LyricInterlude(
                        scrollID: -(firstTimed.offset + 1),
                        startTime: 0,
                        endTime: firstTime,
                        nextLineIndex: firstTimed.offset
                    )
                )
            }
            return nil
        }

        guard let matchedIndex else { return nil }
        let currentLine = document.lines[matchedIndex]

        if let prevTime = currentLine.time,
           let nextTimed = document.lines.enumerated().dropFirst(matchedIndex + 1).first(where: { $0.element.time != nil }),
           let nextTime = nextTimed.element.time,
           threshold < nextTime {
            if let interludeStart = interludeStartTime(
                after: currentLine,
                lineStartTime: prevTime,
                nextLineTime: nextTime
            ), currentTime >= interludeStart {
                return .interlude(
                    LyricInterlude(
                        scrollID: -(nextTimed.offset + 1),
                        startTime: interludeStart,
                        endTime: nextTime,
                        nextLineIndex: nextTimed.offset
                    )
                )
            }
        }

        return .line(index: matchedIndex, id: currentLine.id)
    }

    private static func interludeStartTime(
        after line: LyricLine,
        lineStartTime: Double,
        nextLineTime: Double
    ) -> Double? {
        let preciseEndTime: Double? = if let lastWordEnd = line.words?.last?.endTime {
            max(lastWordEnd, lineStartTime + (line.duration ?? 0))
        } else if let duration = line.duration, duration > 0 {
            lineStartTime + duration
        } else {
            nil
        }

        if let preciseEndTime {
            guard nextLineTime - preciseEndTime >= timedInterludeMinimumGap else {
                return nil
            }
            return preciseEndTime
        }

        guard nextLineTime - lineStartTime >= untimedInterludeMinimumSpan else {
            return nil
        }
        return lineStartTime + estimatedLineDuration
    }

    private static func activeLineIndex(in document: LyricsDocument, currentTime: Double) -> Int? {
        guard document.isSynced else { return nil }
        let leadOffset = currentTime > 0.01 ? 0.15 : 0
        let threshold = currentTime + leadOffset
        var matchedIndex: Int?
        for (index, line) in document.lines.enumerated() {
            guard let time = line.time else { continue }
            if time <= threshold {
                matchedIndex = index
            } else {
                break
            }
        }
        return matchedIndex
    }

    private func scrollToActiveLine(
        _ id: Int?,
        animated: Bool
    ) {
        guard let id else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.36)) {
                scrollPosition.scrollTo(id: id, anchor: Self.focusScrollAnchor)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollPosition.scrollTo(id: id, anchor: Self.focusScrollAnchor)
            }
        }
    }

    private func scheduleResumeAutoFollow(for document: LyricsDocument) {
        resumeAutoFollowTask?.cancel()
        resumeAutoFollowTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                isUserScrolling = false
            }
            let liveTime = liveElapsedTime?(.now) ?? currentTime
            let latestActiveID = Self.activeFocusTarget(in: document, currentTime: liveTime)?.scrollID
                ?? document.lines.first?.id
            scrollToActiveLine(latestActiveID, animated: !reduceMotion)
        }
    }

    private func footerText(for document: LyricsDocument) -> String {
        if document.isSynced {
            if document.hasWordTiming {
                return String(localized: "歌词来源：\(document.source) · 逐字同步")
            }
            return String(localized: "歌词来源：\(document.source)")
        }
        return String(localized: "歌词来源：\(document.source) · 当前为纯文本歌词")
    }
}

#if DEBUG
#Preview("沉浸式歌词") {
    let document = LyricsDocument(
        lines: [
            LyricLine(id: 0, time: 0, text: "It's a crazy world, the moment we call life", translation: "这是个疯狂的世界，就在我们称之为人生的瞬间"),
            LyricLine(id: 1, time: 12, text: "Taking off across the sea", translation: "跨越海洋启程"),
            LyricLine(id: 2, time: 24, text: "There's a bar and they call for me and you", translation: "有一间酒吧在呼唤着你和我"),
            LyricLine(id: 3, time: 36, text: "Floating up like there's water underneath", translation: "像漂浮在水面之上")
        ],
        isSynced: true,
        source: "网易云音乐"
    )

    LyricsView(
        state: .loaded(document),
        currentTime: 25,
        style: .immersive,
        onSeek: { _ in },
        onRetry: {}
    )
    .background(.black)
    #if os(macOS)
    .frame(width: 760, height: 640)
    #endif
}

#Preview("暂未找到歌词") {
    LyricsView(
        state: .empty,
        currentTime: 0,
        style: .immersive,
        onSeek: { _ in },
        onRetry: {}
    )
    .background(.black)
    .environment(\.colorScheme, .dark)
    #if os(macOS)
    .frame(width: 760, height: 640)
    #endif
}
#endif
