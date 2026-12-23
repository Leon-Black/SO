import SwiftUI

struct PlaybackControlsView: View {
    let isPlaying: Bool
    var isBuffering: Bool = false
    var canPrevious: Bool = true
    var canNext: Bool = true
    let playMode: PlayMode
    let onPrevious: () -> Void
    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onToggleShuffle: () -> Void
    let onCycleRepeatMode: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(
                playMode.isShuffleEnabled ? String(localized: "关闭随机播放") : String(localized: "开启随机播放"),
                systemImage: "shuffle",
                action: onToggleShuffle
            )
            .buttonStyle(
                .roundedSquareIcon(
                    tone: .standardSecondary,
                    symbolSize: 17,
                    isSelected: playMode.isShuffleEnabled
                )
            )

            Spacer()

            HStack(spacing: 16) {
                Button(action: onPrevious) {
                    Label("上一首", systemImage: "backward.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.borderless)
                .disabled(!canPrevious)
                .opacity(canPrevious ? 1 : 0.5)

                Button(action: onTogglePlayPause) {
                    Label(
                        isPlaying ? String(localized: "暂停") : String(localized: "播放"),
                        systemImage: isPlaying ? "pause.circle.fill" : "play.circle.fill"
                    )
                    .labelStyle(.iconOnly)
                    .font(.system(size: 52))
                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                    .animation(.default, value: isPlaying)
                    .frame(width: 56, height: 56)
                    .contentShape(.circle)
                }
                .buttonStyle(.borderless)
                .disabled(isBuffering)
                .opacity(isBuffering ? 0.5 : 1)

                Button(action: onNext) {
                    Label("下一首", systemImage: "forward.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.borderless)
                .disabled(!canNext)
                .opacity(canNext ? 1 : 0.5)
            }

            Spacer()

            Button(
                playMode.repeatMode.displayText,
                systemImage: playMode.repeatMode.systemImage,
                action: onCycleRepeatMode
            )
            .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
            .animation(.default, value: playMode.repeatMode)
            .buttonStyle(
                .roundedSquareIcon(
                    tone: .standardSecondary,
                    symbolSize: 17,
                    isSelected: playMode.repeatMode.isActive
                )
            )
        }
    }
}

#if DEBUG
#Preview("播放控制栏") {
    @Previewable @State var isPlaying = true
    @Previewable @State var playMode: PlayMode = .sequential

    PlaybackControlsView(
        isPlaying: isPlaying,
        playMode: playMode,
        onPrevious: {},
        onTogglePlayPause: { isPlaying.toggle() },
        onNext: {},
        onToggleShuffle: { playMode = playMode.togglingShuffle() },
        onCycleRepeatMode: { playMode = playMode.cyclingRepeatMode() }
    )
    .padding(24)
}
#endif
