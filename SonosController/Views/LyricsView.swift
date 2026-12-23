import SwiftUI

struct LyricsView: View, Equatable {
    let state: LyricsLoadState
    let currentTime: Double
    var isPlaying: Bool = false
    var liveElapsedTime: ((Date) -> Double)? = nil
    var style: LyricsStyle = .compactCard
    let onSeek: (Double) -> Void
    let onRetry: () -> Void

    @AppStorage("showLyricsTranslation") private var showTranslation = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUserScrolling = false
    @State private var hoveredLineID: Int?
    @State private var resumeAutoFollowTask: Task<Void, Never>?
    @State private var scrollPosition: ScrollPosition

    init(
        state: LyricsLoadState,
        currentTime: Double,
        isPlaying: Bool = false,
        liveElapsedTime: ((Date) -> Double)? = nil,
        style: LyricsStyle = .compactCard,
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

        if case .loaded(let document) = state,
           let initialID = Self.activeLineIndex(in: document, currentTime: currentTime).map({ document.lines[$0].id }) ?? document.lines.first?.id {
            _scrollPosition = State(initialValue: ScrollPosition(id: initialID, anchor: .center))
        } else {
            _scrollPosition = State(initialValue: ScrollPosition())
        }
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
        .lyricsContainerStyle(style)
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
                            .font(style.lyricFont(isActive: false))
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

    @ViewBuilder
    private func syncedLyricsView(for document: LyricsDocument) -> some View {
        let activeIndex = activeLineIndex(in: document)
        let activeID = activeIndex.map { document.lines[$0].id }

        GeometryReader { geometry in
            let verticalInset = style.verticalInset(
                containerHeight: geometry.size.height,
                isSynced: document.isSynced
            )

            ScrollView(.vertical) {
                LazyVStack(
                    alignment: style.stackAlignment,
                    spacing: style.lineSpacing
                ) {
                    ForEach(Array(document.lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = document.isSynced && index == activeIndex
                        let distance = activeIndex.map { abs(index - $0) } ?? (index + 1)
                        lyricRow(
                            line: line,
                            isActive: isActive,
                            distanceFromActive: distance,
                            isSynced: document.isSynced,
                            showTranslation: showTranslation
                        )
                    }

                    Text(footerText(for: document))
                        .font(.caption2)
                        .foregroundStyle(style.footerColor)
                        .frame(maxWidth: .infinity, alignment: style.frameAlignment)
                        .padding(.horizontal, style.rowHorizontalPadding)
                        .padding(.top, 16)
                }
                .scrollTargetLayout()
                .padding(.horizontal, style.horizontalPadding)
                .padding(.vertical, verticalInset)
            }
            .scrollPosition($scrollPosition, anchor: .center)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, newPhase in
                guard style.usesImmersiveFocus, document.isSynced else { return }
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
                    let initialID = activeID ?? document.lines.first?.id
                    scrollToActiveLine(initialID, animated: false)
                }
            }
            .onChange(of: document) { _, newDocument in
                resumeAutoFollowTask?.cancel()
                resumeAutoFollowTask = nil
                isUserScrolling = false
                let targetID = activeLineIndex(in: newDocument).map { newDocument.lines[$0].id }
                    ?? newDocument.lines.first?.id
                scrollToActiveLine(targetID, animated: false)
            }
            .onChange(of: activeID) { _, newID in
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
            .font(style.lyricFont(isActive: isActive))
            .foregroundStyle(style.lyricColor(isActive: isActive))
            .multilineTextAlignment(style.textAlignment)

            if showTranslation, let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(style.translationFont)
                    .foregroundStyle(style.translationColor(isActive: isActive))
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
        let lhsActiveIndex = Self.activeLineIndex(in: document, currentTime: lhs.currentTime)
        let rhsActiveIndex = Self.activeLineIndex(in: document, currentTime: rhs.currentTime)
        guard lhsActiveIndex == rhsActiveIndex else {
            return false
        }
        return lhs.isPlaying || lhs.currentTime == rhs.currentTime
    }

    private func activeLineIndex(in document: LyricsDocument) -> Int? {
        Self.activeLineIndex(in: document, currentTime: currentTime)
    }

    private static func activeLineIndex(in document: LyricsDocument, currentTime: Double) -> Int? {
        guard document.isSynced else { return nil }
        let threshold = currentTime + 0.15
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
                scrollPosition.scrollTo(id: id, anchor: .center)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollPosition.scrollTo(id: id, anchor: .center)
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
            let latestActiveID = Self.activeLineIndex(in: document, currentTime: liveTime)
                .map { document.lines[$0].id }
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
