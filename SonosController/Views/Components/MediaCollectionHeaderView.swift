import SwiftUI

/// 歌单与艺术家二级详情页复用的头部信息组件（对应设计稿 `Playlist/Info` 的 Playlist / Artist 变体）。
struct MediaCollectionHeaderView: View {
    let title: String
    let description: String
    let artworkURL: URL?
    let isArtistStyle: Bool
    var usesFlowingGradientCover: Bool = false
    let canPlay: Bool
    let canEnqueue: Bool
    let onPlay: () -> Void
    let onEnqueue: () async -> Bool
    var isPinned: Bool = false
    var onTogglePin: (() -> Void)? = nil
    var onTitleVisibilityChange: ((Bool) -> Void)? = nil

    private enum EnqueueVisualState: Equatable {
        case idle
        case loading
        case succeeded
    }

    @State private var enqueueState: EnqueueVisualState = .idle
    @State private var enqueueTask: Task<Void, Never>?
    @State private var resetEnqueueStateTask: Task<Void, Never>?
    @State private var isCoverVisible = true

    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var headerHeight: CGFloat {
        320
    }

    private var coverSize: CGFloat {
        isCompactWidth ? 200 : 240
    }

    private var actionButtonSize: CGFloat {
        isCompactWidth ? 48 : 56
    }

    private var actionIconFrameSize: CGFloat {
        actionButtonSize - 8
    }

    private var placeholderSymbol: String {
        isArtistStyle ? "person.fill" : "music.note.list"
    }

    var body: some View {
        Group {
            if isCompactWidth {
                VStack(spacing: 20) {
                    coverView
                    infoAndActionsView(alignment: .center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)
            } else {
                HStack(alignment: .top, spacing: 48) {
                    coverView
                    infoAndActionsView(alignment: .leading)
                }
                .padding(40)
                .frame(
                    maxWidth: .infinity,
                    minHeight: headerHeight,
                    maxHeight: headerHeight,
                    alignment: .leading
                )
            }
        }
        .onAppear {
            isCoverVisible = true
        }
        .onDisappear {
            isCoverVisible = false
            enqueueTask?.cancel()
            enqueueTask = nil
            resetEnqueueStateTask?.cancel()
            resetEnqueueStateTask = nil
        }
    }

    private var showsFlowingCover: Bool {
        usesFlowingGradientCover
    }

    private var coverView: some View {
        Group {
            if showsFlowingCover {
                FlowingGradientArtworkView(isPaused: !isCoverVisible, renderDimension: 128)
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
            } else {
                ArtworkView(
                    url: artworkURL,
                    cornerRadius: 16,
                    maxPixelSize: 600,
                    aspectRatio: 1,
                    isCircular: isArtistStyle,
                    placeholderSymbol: placeholderSymbol
                )
            }
        }
        .frame(width: coverSize, height: coverSize)
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.2 : 0.12),
            radius: 24,
            x: 0,
            y: 8
        )
        .background {
            if showsFlowingCover {
                FlowingGradientArtworkView(isPaused: !isCoverVisible, renderDimension: 64)
                    .clipShape(.rect(cornerRadius: 16))
                    .frame(width: coverSize, height: coverSize)
                    .scaleEffect(0.92)
                    .offset(y: 16)
                    .saturation(colorScheme == .dark ? 1.25 : 1.35)
                    .blur(radius: colorScheme == .dark ? 30 : 28)
                    .opacity(colorScheme == .dark ? 0.4 : 0.55)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if artworkURL != nil {
                ArtworkView(
                    url: artworkURL,
                    cornerRadius: 16,
                    maxPixelSize: 600,
                    aspectRatio: 1,
                    isCircular: isArtistStyle,
                    showsBorder: false,
                    placeholderSymbol: placeholderSymbol
                )
                .frame(width: coverSize, height: coverSize)
                .scaleEffect(0.92)
                .offset(y: 16)
                .saturation(colorScheme == .dark ? 1.25 : 1.35)
                .blur(radius: colorScheme == .dark ? 30 : 28)
                .opacity(colorScheme == .dark ? 0.4 : 0.55)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func infoAndActionsView(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 24) {
            VStack(alignment: alignment, spacing: 8) {
                Text(title)
                    .appTextStyle(.detailHeaderTitle)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                    .lineLimit(2)
                    .layoutPriority(1)
                    .onScrollVisibilityChange(threshold: 0.1) { isVisible in
                        onTitleVisibilityChange?(isVisible)
                    }

                if !description.isEmpty {
                    Text(description)
                        .appTextStyle(.detailHeaderDescription)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(alignment == .center ? .center : .leading)
                        .lineLimit(isCompactWidth ? 8 : nil)
                }
            }
            .frame(
                maxWidth: isCompactWidth ? nil : .infinity,
                maxHeight: isCompactWidth ? nil : .infinity,
                alignment: isCompactWidth ? .top : .topLeading
            )
            .clipped()

            if canPlay || canEnqueue || onTogglePin != nil {
                actionBarView
            }
        }
    }

    private var actionBarView: some View {
        GlassEffectContainer(spacing: 24) {
            HStack(spacing: 24) {
                if canPlay {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: isCompactWidth ? 18 : 20, weight: .semibold))
                            .frame(width: actionIconFrameSize, height: actionIconFrameSize)
                    }
                    .accessibilityLabel("播放「\(title)」")
                    .help("播放全部")
                }

                if canEnqueue {
                    Button(action: handleEnqueueTap) {
                        ZStack {
                            if enqueueState == .loading {
                                ProgressView()
                                    #if os(macOS)
                                    .controlSize(.regular)
                                    .scaleEffect(0.85)
                                    #else
                                    .controlSize(.regular)
                                    #endif
                                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                            } else {
                                Image(systemName: enqueueState == .succeeded ? "checkmark" : MediaAction.enqueue.systemImage)
                                    .font(.system(size: isCompactWidth ? 18 : 20, weight: .semibold))
                                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                            }
                        }
                        .frame(width: actionIconFrameSize, height: actionIconFrameSize)
                    }
                    .disabled(enqueueState == .loading)
                    .accessibilityLabel(enqueueAccessibilityLabel)
                    .help(enqueueHelpText)
                    .onDisappear {
                        resetEnqueueStateTask?.cancel()
                        resetEnqueueStateTask = nil
                    }
                }

                if let onTogglePin {
                    Button(action: onTogglePin) {
                        Image(systemName: isPinned ? "pin.slash" : "pin")
                            .font(.system(size: isCompactWidth ? 18 : 20, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                            .animation(.default, value: isPinned)
                            .frame(width: actionIconFrameSize, height: actionIconFrameSize)
                    }
                    .accessibilityLabel(
                        isPinned ? String(localized: "从侧边栏取消固定") : String(localized: "固定到侧边栏")
                    )
                    .help(isPinned ? String(localized: "固定到侧边栏：开") : String(localized: "固定到侧边栏：关"))
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .frame(minHeight: actionButtonSize)
        }
    }

    private var enqueueAccessibilityLabel: String {
        switch enqueueState {
        case .idle:
            String(localized: "将「\(title)」加入播放队列")
        case .loading:
            String(localized: "正在将「\(title)」加入播放队列")
        case .succeeded:
            String(localized: "已将「\(title)」加入播放队列")
        }
    }

    private var enqueueHelpText: String {
        switch enqueueState {
        case .idle:
            MediaAction.enqueue.title
        case .loading:
            String(localized: "正在加入播放队列")
        case .succeeded:
            String(localized: "已加入播放队列")
        }
    }

    private func handleEnqueueTap() {
        guard enqueueState != .loading else { return }
        enqueueTask?.cancel()
        resetEnqueueStateTask?.cancel()
        resetEnqueueStateTask = nil

        withAnimation(.snappy(duration: 0.2)) {
            enqueueState = .loading
        }

        enqueueTask = Task {
            let succeeded = await onEnqueue()
            guard !Task.isCancelled else { return }
            if succeeded {
                withAnimation(.snappy(duration: 0.2)) {
                    enqueueState = .succeeded
                }
                scheduleResetEnqueueState()
            } else {
                withAnimation(.snappy(duration: 0.2)) {
                    enqueueState = .idle
                }
            }
        }
    }

    private func scheduleResetEnqueueState() {
        resetEnqueueStateTask?.cancel()
        resetEnqueueStateTask = Task {
			try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            withAnimation {
                enqueueState = .idle
            }
        }
    }
}

#if DEBUG
#Preview("歌单头部") {
    @Previewable @State var isPinned = false

    MediaCollectionHeaderView(
        title: "深夜循环的华语精选",
        description: "收录适合夜间安静聆听的精选华语曲目与现场版本，共 32 首。",
        artworkURL: nil,
        isArtistStyle: false,
        canPlay: true,
        canEnqueue: true,
        onPlay: {},
        onEnqueue: {
            try? await Task.sleep(for: .milliseconds(800))
            return true
        },
        isPinned: isPinned,
        onTogglePin: {
            isPinned.toggle()
        }
    )
    #if os(macOS)
        .frame(width: 860)
    #endif
}

#Preview("艺人头部") {
    MediaCollectionHeaderView(
        title: "林海与乐队",
        description: "独立摇滚与器乐创作团体，代表专辑《漫游指南》。",
        artworkURL: nil,
        isArtistStyle: true,
        canPlay: true,
        canEnqueue: false,
        onPlay: {},
        onEnqueue: {
            try? await Task.sleep(for: .milliseconds(800))
            return true
        }
    )
    #if os(macOS)
        .frame(width: 860)
    #endif
}
#endif
