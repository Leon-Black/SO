import SwiftUI

struct QueueListView: View {
    let tracks: [QueueTrack]
    var totalTrackCount: Int? = nil
    let currentTrackNumber: Int
    var immersiveHorizontalInset: CGFloat = 48
    var fallbackArtworkURL: ((QueueTrack) -> URL?)? = nil
    let onSelectTrack: (QueueTrack) -> Void
    var onClearQueue: (() -> Void)? = nil
    var onMoveTracks: ((IndexSet, Int) -> Void)? = nil
    var onRemoveTrack: ((QueueTrack) -> Void)? = nil
    var isTrackLiked: ((QueueTrack) -> Bool)? = nil
    var canToggleLike: ((QueueTrack) -> Bool)? = nil
    var onToggleLike: ((QueueTrack) -> Void)? = nil
    var targetPlaylists: [NetEaseWebPlaylist] = []
    var onAddToPlaylist: ((QueueTrack, NetEaseWebPlaylist) -> Void)? = nil
    var onPromptLoginForPlaylist: (() -> Void)? = nil
    var onOpenAlbum: ((QueueTrack) -> Void)? = nil
    var onOpenArtist: ((QueueTrack, String) -> Void)? = nil

    private var displayedTrackCount: Int {
        max(totalTrackCount ?? tracks.count, tracks.count)
    }

    #if os(macOS)
    private var contextMenuStateSignature: Int {
        var hasher = Hasher()
        hasher.combine(onToggleLike != nil)
        hasher.combine(onAddToPlaylist != nil)
        hasher.combine(onPromptLoginForPlaylist != nil)
        hasher.combine(targetPlaylists.map(\.id))
        for track in tracks {
            hasher.combine(track.id)
            hasher.combine(isTrackLiked?(track) ?? false)
            hasher.combine(canToggleLike?(track) ?? false)
        }
        return hasher.finalize()
    }
    #endif

    var body: some View {
        Group {
            if tracks.isEmpty {
                EmptyStateView(
                    String(localized: "播放队列为空"),
                    systemImage: "music.note.list",
                    description: String(localized: "当前音箱没有可显示的播放队列曲目。")
                )
            } else {
                immersiveQueueBody
            }
        }
    }

    private var immersiveQueueBody: some View {
        #if os(macOS)
        let listHorizontalPadding = max(0, immersiveHorizontalInset - 12)
        let headerTopPadding: CGFloat = 16
        let topContentMargin: CGFloat = 24
        let bottomContentMargin: CGFloat = 48
        let topFadeHeight: CGFloat = 24
        let bottomFadeHeight: CGFloat = 24
        let sectionSpacing: CGFloat = 8
        #else
        let listHorizontalPadding = max(0, immersiveHorizontalInset - 8)
        let headerTopPadding: CGFloat = 0
        let topContentMargin: CGFloat = 16
        let bottomContentMargin: CGFloat = 24
        let topFadeHeight: CGFloat = 16
        let bottomFadeHeight: CGFloat = 24
        let sectionSpacing: CGFloat = 12
        #endif

        return VStack(alignment: .leading, spacing: sectionSpacing) {
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("播放队列")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)

                    Text("\(displayedTrackCount) 首歌曲")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let onClearQueue {
                    Button("清除", action: onClearQueue)
                        .buttonStyle(.immersiveCapsule(horizontalPadding: 8, verticalPadding: 4))
                        .help(String(localized: "清除播放队列"))
                }
            }
            .padding(.horizontal, immersiveHorizontalInset)
            .padding(.top, headerTopPadding)

            #if os(iOS)
            ImmersiveQueueTableView(
                tracks: tracks,
                currentTrackNumber: currentTrackNumber,
                horizontalPadding: listHorizontalPadding,
                topContentMargin: topContentMargin,
                bottomContentMargin: bottomContentMargin,
                fallbackArtworkURL: fallbackArtworkURL,
                onSelectTrack: onSelectTrack,
                onMoveTracks: onMoveTracks,
                onRemoveTrack: onRemoveTrack,
                isTrackLiked: isTrackLiked,
                canToggleLike: canToggleLike,
                onToggleLike: onToggleLike,
                targetPlaylists: targetPlaylists,
                onAddToPlaylist: onAddToPlaylist,
                onPromptLoginForPlaylist: onPromptLoginForPlaylist,
                onOpenAlbum: onOpenAlbum,
                onOpenArtist: onOpenArtist
            )
            .verticalEdgeFade(top: topFadeHeight, bottom: bottomFadeHeight)
            #else
            MacImmersiveQueueTableView(
                tracks: tracks,
                currentTrackNumber: currentTrackNumber,
                horizontalPadding: listHorizontalPadding,
                topContentMargin: topContentMargin,
                bottomContentMargin: bottomContentMargin,
                fallbackArtworkURL: fallbackArtworkURL,
                onSelectTrack: onSelectTrack,
                onMoveTracks: onMoveTracks,
                onRemoveTrack: onRemoveTrack,
                isTrackLiked: isTrackLiked,
                canToggleLike: canToggleLike,
                onToggleLike: onToggleLike,
                targetPlaylists: targetPlaylists,
                onAddToPlaylist: onAddToPlaylist,
                onPromptLoginForPlaylist: onPromptLoginForPlaylist,
                contextMenuStateSignature: contextMenuStateSignature,
                onOpenAlbum: onOpenAlbum,
                onOpenArtist: onOpenArtist
            )
            .verticalEdgeFade(top: topFadeHeight, bottom: bottomFadeHeight)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#if DEBUG
#Preview("沉浸式待播队列") {
    let tracks: [QueueTrack] = [
        QueueTrack(id: "preview-q-1", position: 1, title: "晴天微风", artist: "林屿", album: "夏末来信", artworkURL: nil, durationSeconds: 214),
        QueueTrack(id: "preview-q-2", position: 2, title: "夜晚城市漫步", artist: "苏晚晴", album: "霓虹信件", artworkURL: nil, durationSeconds: 228),
        QueueTrack(id: "preview-q-3", position: 3, title: "海风与吉他", artist: "陈默", album: "海岸线", artworkURL: nil, durationSeconds: 196)
    ]

    QueueListView(
        tracks: tracks,
        currentTrackNumber: 2,
        onSelectTrack: { _ in },
        onClearQueue: {},
        onMoveTracks: { _, _ in },
        onRemoveTrack: { _ in }
    )
    .background(.black)
    #if os(macOS)
    .frame(width: 760, height: 480)
    #endif
}
#endif
