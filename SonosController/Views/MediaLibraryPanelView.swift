import SwiftUI

enum MediaPanelTab: String, CaseIterable, Identifiable {
    case queue
    case favorites
    case netease

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .queue: String(localized: "当前队列")
        case .favorites: String(localized: "收藏夹")
        case .netease: String(localized: "网易云")
        }
    }
}

struct MediaLibraryPanelView: View {
    let speaker: SonosSpeaker
    let tracks: [QueueTrack]
    let currentTrackNumber: Int
    let favorites: [SonosFavorite]
    let netEaseStore: NetEaseMusicStore
    let onSelectTrack: (QueueTrack) -> Void
    let onSelectFavorite: (SonosFavorite) -> Void
    let onLoadPlaylistTracks: (SonosFavorite) async throws -> [PlaylistTrack]
    let onSelectPlaylistTrack: (SonosFavorite, PlaylistTrack) -> Void
    let onNetEasePlaybackStarted: (MusicServiceItem) -> Void

    @State private var selectedTab: MediaPanelTab = .queue

    var body: some View {
        VStack(spacing: 0) {
            Picker("内容面板", selection: $selectedTab) {
                ForEach(MediaPanelTab.allCases) { tab in
                    Text(tab.displayTitle).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            switch selectedTab {
            case .queue:
                QueueListView(
                    tracks: tracks,
                    currentTrackNumber: currentTrackNumber,
                    onSelectTrack: onSelectTrack
                )
            case .favorites:
                FavoritesListView(
                    favorites: favorites,
                    onSelectFavorite: onSelectFavorite,
                    onLoadPlaylistTracks: onLoadPlaylistTracks,
                    onSelectPlaylistTrack: onSelectPlaylistTrack
                )
            case .netease:
                NetEaseMusicView(
                    netEaseStore: netEaseStore,
                    speaker: speaker,
                    favorites: favorites,
                    onPlaybackStarted: onNetEasePlaybackStarted
                )
            }
        }
    }
}

#if DEBUG
#Preview("媒体库面板") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let tracks: [QueueTrack] = [
        QueueTrack(id: "preview-q-1", position: 1, title: "晴天微风", artist: "林屿", album: "夏末来信", artworkURL: nil),
        QueueTrack(id: "preview-q-2", position: 2, title: "夜晚城市漫步", artist: "苏晚晴", album: "霓虹信件", artworkURL: nil),
        QueueTrack(id: "preview-q-3", position: 3, title: "海风与吉他", artist: "陈默", album: "海岸线", artworkURL: nil)
    ]
    let favorites: [SonosFavorite] = [
        SonosFavorite(
            id: "preview-fav-1",
            title: "周末放松歌单",
            subtitle: "播放列表 · 24 首歌曲",
            artworkURL: nil,
            resourceURI: "file:///jffs/settings/savedqueues.rsq#1",
            resourceMetadata: "",
            favoriteType: "playlist",
            browseObjectID: "SQ:1"
        )
    ]
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true

    return MediaLibraryPanelView(
        speaker: speaker,
        tracks: tracks,
        currentTrackNumber: 2,
        favorites: favorites,
        netEaseStore: netEaseStore,
        onSelectTrack: { _ in },
        onSelectFavorite: { _ in },
        onLoadPlaylistTracks: { _ in [] },
        onSelectPlaylistTrack: { _, _ in },
        onNetEasePlaybackStarted: { _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 520)
    #endif
}
#endif
