import SwiftUI

struct FavoritePlaylistDetailView: View {
    let favorite: SonosFavorite
    let onBack: () -> Void
    let onPlayAll: () -> Void
    let onLoadTracks: () async throws -> [PlaylistTrack]
    let onSelectTrack: (PlaylistTrack) -> Void

    @State private var tracks: [PlaylistTrack] = []
    @State private var loadPhase: ContentLoadPhase = .idle
    @State private var activeFavoriteID: String?

    private var displayedTracks: [PlaylistTrack] {
        activeFavoriteID == favorite.id ? tracks : []
    }

    private var effectiveLoadPhase: ContentLoadPhase {
        activeFavoriteID == favorite.id ? loadPhase : .idle
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("收藏夹", systemImage: "chevron.backward", action: onBack)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)

                Spacer()

                Text(favorite.title)
                    .font(.headline)
                    .lineLimit(1)

                Spacer()

                Button("播放全部", systemImage: "play.fill", action: onPlayAll)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            content
        }
        .task(id: favorite.id) {
            await loadTracks()
        }
    }

    @ViewBuilder
    private var content: some View {
        if displayedTracks.isEmpty && effectiveLoadPhase.showsSkeletonWhenEmpty {
            List(PlaylistTrack.skeletonTracks) { track in
                trackRow(for: track, artworkURL: nil)
            }
            .scrollDisabled(true)
            .skeletonLoading(accessibilityLabel: String(localized: "正在读取曲目"))
        } else if let errorMessage = effectiveLoadPhase.errorMessage, displayedTracks.isEmpty {
            EmptyStateView(
                String(localized: "无法读取曲目"),
                systemImage: "exclamationmark.triangle",
                description: errorMessage
            ) {
                Button("重试") {
                    Task {
                        await loadTracks()
                    }
                }
            }
        } else if displayedTracks.isEmpty {
            EmptyStateView(
                String(localized: "播放列表为空"),
                systemImage: "music.note.list",
                description: String(localized: "这个播放列表中没有可显示的曲目。")
            )
        } else {
            List(displayedTracks) { track in
                Button {
                    onSelectTrack(track)
                } label: {
                    trackRow(for: track, artworkURL: track.artworkURL ?? favorite.artworkURL)
                }
                .buttonStyle(.plain)
            }
            .refreshable {
                await loadTracks()
            }
        }
    }

    private func trackRow(for track: PlaylistTrack, artworkURL: URL?) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: artworkURL, cornerRadius: 6, maxPixelSize: 132)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                let subtitle = [track.artist, track.album]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()
        }
        .contentShape(.rect)
    }

    private func loadTracks() async {
        let targetFavoriteID = favorite.id
        let isNewFavorite = activeFavoriteID != targetFavoriteID
        if isNewFavorite {
            tracks = []
            activeFavoriteID = targetFavoriteID
        }

        let previousPhase: ContentLoadPhase = isNewFavorite ? .idle : loadPhase
        loadPhase = .loading
        defer {
            if activeFavoriteID == targetFavoriteID && loadPhase == .loading {
                loadPhase = previousPhase
            }
        }

        do {
            let loaded = try await onLoadTracks()
            guard !Task.isCancelled, activeFavoriteID == targetFavoriteID else { return }
            tracks = loaded
            loadPhase = .loaded
        } catch where error.isCancellation && Task.isCancelled {
            return
        } catch {
            guard !Task.isCancelled, activeFavoriteID == targetFavoriteID else { return }
            loadPhase = .failed(error.localizedDescription)
        }
    }
}

#if DEBUG
#Preview("收藏夹歌单详情") {
    let favorite = SonosFavorite(
        id: "preview-fav-playlist",
        title: "周末放松歌单",
        subtitle: "Sonos 播放列表",
        artworkURL: nil,
        resourceURI: "file:///jffs/settings/savedqueues.rsq#1",
        resourceMetadata: "",
        favoriteType: "playlist",
        browseObjectID: "SQ:1"
    )
    let sampleTracks: [PlaylistTrack] = [
        PlaylistTrack(
            id: "preview-pt-1",
            position: 1,
            title: "晴天微风",
            artist: "林屿",
            album: "夏末来信",
            artworkURL: nil,
            resourceURI: "x-sonos-http:track1"
        ),
        PlaylistTrack(
            id: "preview-pt-2",
            position: 2,
            title: "午夜电车",
            artist: "苏晚晴",
            album: "城市夜色",
            artworkURL: nil,
            resourceURI: "x-sonos-http:track2"
        ),
        PlaylistTrack(
            id: "preview-pt-3",
            position: 3,
            title: "海风与吉他",
            artist: "陈默",
            album: "海岸线",
            artworkURL: nil,
            resourceURI: "x-sonos-http:track3"
        )
    ]

    FavoritePlaylistDetailView(
        favorite: favorite,
        onBack: {},
        onPlayAll: {},
        onLoadTracks: { sampleTracks },
        onSelectTrack: { _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 480)
    #endif
}
#endif
