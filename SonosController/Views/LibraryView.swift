import SwiftUI

struct LibraryView: View {
    @Bindable var playerStore: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @AppStorage(AppStorageKey.librarySectionDisplayMode)
    private var displayMode: MediaSectionDisplayMode = .grid

    private var sections: [MediaGridSection] {
        netEaseStore.displayLibrarySections.map { section in
            MediaGridSection(
                id: section.id,
                title: section.title,
                items: section.items,
                isArtistGrid: section.kind.isArtistGrid
            )
        }
    }

    var body: some View {
        MediaSectionGridView(
            playerStore: playerStore,
            netEaseStore: netEaseStore,
            sections: sections,
            displayMode: $displayMode,
            loadPhase: netEaseStore.libraryLoadPhase,
            unauthorizedDescription: String(localized: "登录后即可浏览我创建的歌单，以及我喜爱的歌单、专辑、艺人与播客，并推送到 Sonos 音箱播放。"),
            loadingTitle: String(localized: "正在加载资料库…"),
            emptyTitle: String(localized: "暂无资料库内容"),
            emptySystemImage: "music.note.square.stack",
            emptyDescription: String(localized: "未能从网易云音乐获取到你的歌单与喜爱内容。"),
            onLoadIfNeeded: { speaker in
                await netEaseStore.loadLibraryIfNeeded(using: speaker)
            },
            onRefresh: { speaker in
                await netEaseStore.refreshLibrary(using: speaker)
            },
            onOpenItem: onOpenItem,
            onPlayItem: onPlayItem,
            onEnqueueItem: onEnqueueItem,
            onUnlikeItem: onUnlikeItem,
            onDeletePlaylistItem: onDeletePlaylistItem
        )
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                MediaDisplayModeSwitch(displayMode: $displayMode)
            }
            .sharedBackgroundVisibility(.hidden)
            if let onOpenSettings {
                ToolbarItem(placement: .topBarTrailing) {
                    IOSAccountToolbarButton(netEaseStore: netEaseStore, action: onOpenSettings)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        #endif
    }
}

#if DEBUG
#Preview("音乐库") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.libraryContent = MusicServiceLibraryContent(
        sections: [
            MusicServiceLibrarySection(
                id: "created",
                title: "我创建的歌单",
                kind: .createdPlaylists,
                items: [
                    MusicServiceItem(
                        id: "preview-lib-1",
                        title: "我喜欢的音乐",
                        subtitle: "128 首歌曲",
                        artworkURL: nil,
                        itemType: "playlist",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    ),
                    MusicServiceItem(
                        id: "preview-lib-2",
                        title: "周末公路旅行",
                        subtitle: "42 首歌曲",
                        artworkURL: nil,
                        itemType: "playlist",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    )
                ]
            ),
            MusicServiceLibrarySection(
                id: "artists",
                title: "我喜爱的艺人",
                kind: .collectedArtists,
                items: [
                    MusicServiceItem(
                        id: "preview-lib-artist-1",
                        title: "林屿",
                        subtitle: "艺人",
                        artworkURL: nil,
                        itemType: "artist",
                        isContainer: true,
                        canPlay: false,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    ),
                    MusicServiceItem(
                        id: "preview-lib-artist-2",
                        title: "苏晚晴",
                        subtitle: "艺人",
                        artworkURL: nil,
                        itemType: "artist",
                        isContainer: true,
                        canPlay: false,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    )
                ]
            )
        ]
    )

    return LibraryView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        onOpenItem: { _ in },
        onPlayItem: { _ in }
    )
    #if os(macOS)
    .frame(width: 780, height: 600)
    #endif
}
#endif
