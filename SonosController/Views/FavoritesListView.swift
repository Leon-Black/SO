import SwiftUI

struct FavoritesListView: View {
    let favorites: [SonosFavorite]
    let onSelectFavorite: (SonosFavorite) -> Void
    let onLoadPlaylistTracks: (SonosFavorite) async throws -> [PlaylistTrack]
    let onSelectPlaylistTrack: (SonosFavorite, PlaylistTrack) -> Void

    @State private var selectedPlaylist: SonosFavorite?

    var body: some View {
        Group {
            if let playlist = selectedPlaylist {
            FavoritePlaylistDetailView(
                favorite: playlist,
                onBack: {
                    selectedPlaylist = nil
                },
                onPlayAll: {
                    onSelectFavorite(playlist)
                },
                onLoadTracks: {
                    try await onLoadPlaylistTracks(playlist)
                },
                onSelectTrack: { track in
                    onSelectPlaylistTrack(playlist, track)
                }
            )
        } else if favorites.isEmpty {
            EmptyStateView(
                String(localized: "收藏夹为空"),
                systemImage: "star",
                description: String(localized: "在官方 Sonos 应用中添加的“我的 Sonos”歌单、专辑或电台会显示在这里。")
            )
        } else {
            List(favorites) { favorite in
                HStack(spacing: 12) {
                    Button {
                        if favorite.canBrowseTracks {
                            selectedPlaylist = favorite
                        } else {
                            onSelectFavorite(favorite)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: favorite.artworkURL, cornerRadius: 6, maxPixelSize: 132)
                                .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(favorite.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if !favorite.subtitle.isEmpty {
                                    Text(favorite.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)

                    Button("播放", systemImage: "play.circle") {
                        onSelectFavorite(favorite)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    if favorite.canBrowseTracks {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        }
        .onChange(of: favorites) {
            if let playlist = selectedPlaylist,
               !favorites.contains(where: { $0.id == playlist.id }) {
                selectedPlaylist = nil
            }
        }
    }
}

#if DEBUG
#Preview("收藏夹列表") {
    let sampleFavorites: [SonosFavorite] = [
        SonosFavorite(
            id: "preview-fav-1",
            title: "周末放松歌单",
            subtitle: "播放列表 · 24 首歌曲",
            artworkURL: nil,
            resourceURI: "file:///jffs/settings/savedqueues.rsq#1",
            resourceMetadata: "",
            favoriteType: "playlist",
            browseObjectID: "SQ:1"
        ),
        SonosFavorite(
            id: "preview-fav-2",
            title: "经典爵士电台",
            subtitle: "网络电台",
            artworkURL: nil,
            resourceURI: "x-sonosapi-stream:s12345",
            resourceMetadata: "",
            favoriteType: "radio",
            browseObjectID: nil
        )
    ]

    FavoritesListView(
        favorites: sampleFavorites,
        onSelectFavorite: { _ in },
        onLoadPlaylistTracks: { _ in [] },
        onSelectPlaylistTrack: { _, _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 420)
    #endif
}

#Preview("收藏夹为空") {
    FavoritesListView(
        favorites: [],
        onSelectFavorite: { _ in },
        onLoadPlaylistTracks: { _ in [] },
        onSelectPlaylistTrack: { _, _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 320)
    #endif
}
#endif
