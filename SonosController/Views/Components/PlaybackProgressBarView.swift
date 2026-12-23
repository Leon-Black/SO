import SwiftUI

struct PlaybackProgressBarView: View {
    enum VisualStyle {
        case accent
        case immersiveLight
    }

    @Bindable var store: PlayerStore
    var style: VisualStyle = .accent

    @State private var isDragging = false
    @State private var draggedSeconds: Double = 0

    private var isBuffering: Bool {
        store.playbackState == .transitioning
    }

    private var duration: Double {
        store.nowPlaying.durationSeconds
    }

    private var canSeek: Bool {
        duration > 0 && !isBuffering
    }

    private var activeTintColor: Color {
        switch style {
        case .accent:
            .accentColor
        case .immersiveLight:
            .white
        }
    }

    private var timeTextColor: Color {
        switch style {
        case .accent:
            .secondary
        case .immersiveLight:
            .white.opacity(0.68)
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !store.playbackState.isPlaying || isDragging)) { context in
            let currentElapsed = isDragging
                ? draggedSeconds
                : store.estimatedElapsedSeconds(at: context.date)
            let sliderUpperBound = max(duration, 1)

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: {
                            min(max(currentElapsed, 0), sliderUpperBound)
                        },
                        set: { newValue in
                            let clamped = min(max(newValue, 0), sliderUpperBound)
                            draggedSeconds = clamped
                            if !isDragging, canSeek {
                                store.seek(to: clamped)
                            }
                        }
                    ),
                    in: 0...sliderUpperBound
                ) { editing in
                    if editing {
                        guard canSeek else { return }
                        draggedSeconds = currentElapsed
                        isDragging = true
                        store.beginProgressSeek()
                    } else if isDragging {
                        isDragging = false
                        if canSeek {
                            store.commitProgressSeek(to: draggedSeconds)
                        } else {
                            store.cancelProgressSeek()
                        }
                    }
                }
                .onChange(of: canSeek) { _, newCanSeek in
                    if !newCanSeek, isDragging {
                        isDragging = false
                        store.cancelProgressSeek()
                    }
                }
                .onDisappear {
                    if isDragging {
                        isDragging = false
                        store.cancelProgressSeek()
                    }
                }
                .sliderThumbVisibility(.hidden)
                .tint(activeTintColor)
                .disabled(!canSeek)
                .accessibilityLabel("播放进度")
                .accessibilityValue(
                    isBuffering
                        ? String(localized: "正在缓冲")
                        : String(localized: "\(NowPlayingTrack.formatTime(currentElapsed))，剩余 \(NowPlayingTrack.formatRemainingTime(elapsed: currentElapsed, duration: duration))")
                )

                HStack {
                    if isBuffering {
                        Text("正在缓冲...")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(timeTextColor)
                        Spacer()
                    } else {
                        Text(NowPlayingTrack.formatTime(currentElapsed))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(timeTextColor)

                        Spacer()

                        if duration > 0 {
                            Text(NowPlayingTrack.formatRemainingTime(elapsed: currentElapsed, duration: duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(timeTextColor)
                        }
                    }
                }
            }
        }
    }
}
