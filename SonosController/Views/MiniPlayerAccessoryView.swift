#if !os(macOS)
import SwiftUI

struct MiniPlayerAccessoryView: View {
    @Bindable var store: PlayerStore
    let onOpenNowPlaying: () -> Void

    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    private var isInline: Bool {
        placement == .inline
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpenNowPlaying) {
                HStack(spacing: 10) {
                    ArtworkView(
                        url: store.nowPlaying.artworkURL,
                        fallbackURL: store.nowPlayingFallbackArtworkURL,
                        cornerRadius: 6,
                        maxPixelSize: 120
                    )
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.nowPlaying.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)

                        if !isInline, !store.nowPlaying.artist.isEmpty {
                            Text(store.nowPlaying.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开正在播放页面")
            .accessibilityValue(trackAccessibilitySummary)

            HStack(spacing: 4) {
                Button {
                    store.togglePlayPause()
                } label: {
                    Label(
                        store.playbackState.isPlaying ? String(localized: "暂停") : String(localized: "播放"),
                        systemImage: store.playbackState.isPlaying ? "pause.fill" : "play.fill"
                    )
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                    .animation(.default, value: store.playbackState.isPlaying)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!store.canTogglePlayPause)
                .opacity(store.canTogglePlayPause ? 1 : RoundedSquareIconButtonStyle.Metrics.disabledOpacity)

                if !isInline {
                    Button {
                        store.nextTrack()
                    } label: {
                        Label("下一首", systemImage: "forward.fill")
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .frame(width: 36, height: 36)
                            .contentShape(.rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canSkipToNextTrack)
                    .opacity(store.canSkipToNextTrack ? 1 : RoundedSquareIconButtonStyle.Metrics.disabledOpacity)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private var trackAccessibilitySummary: String {
        if store.nowPlaying.artist.isEmpty {
            return store.nowPlaying.title
        }
        return "\(store.nowPlaying.title)，\(store.nowPlaying.artist)"
    }
}

#if DEBUG
#Preview("迷你播放附属条") {
    let store = PlayerStore()
    store.playbackState = .playing
    store.nowPlaying = NowPlayingTrack(
        trackNumber: 1,
        title: "夜晚城市漫步",
        artist: "苏晚晴",
        album: "霓虹信件",
        artworkURL: nil,
        elapsedSeconds: 74,
        durationSeconds: 228,
        resourceURI: ""
    )

    return MiniPlayerAccessoryView(store: store, onOpenNowPlaying: {})
        .padding(.vertical, 12)
}
#endif
#endif
