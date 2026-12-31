import SwiftUI

struct LocalSearchResultsView: View {
    enum Scope: String, Hashable {
        case currentPlaylist
        case library
    }

    let scope: Scope
    let query: String
    let activeFolder: MusicServiceBreadcrumb?
    @Bindable var netEaseStore: NetEaseMusicStore
    let speaker: SonosSpeaker?
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onPlayNextItem: ((MusicServiceItem) -> Void)? = nil
    let onEnqueueItem: (MusicServiceItem) -> Void
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil
    let onSwitchToCloud: () -> Void

    @State private var trackActions = NetEaseTrackActionCoordinator()

    @Environment(ToastStore.self) private var toastStore: ToastStore?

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

    private var contentPadding: CGFloat {
        isCompactWidth ? 16 : 24
    }

    private var itemSpacing: CGFloat {
        isCompactWidth ? 16 : 24
    }

    private var gridColumns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: isCompactWidth ? 148 : 180, maximum: 220),
                spacing: itemSpacing,
                alignment: .top
            )
        ]
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeFolderItems: [MusicServiceItem] {
        guard let activeFolder else { return [] }
        return netEaseStore.cachedItems(forFolderID: activeFolder.id)
    }

    private var filteredFolderTracks: [(index: Int, item: MusicServiceItem)] {
        let tracks = activeFolderItems.filter { !$0.isContainer }
        let indexed = tracks.enumerated().map { (index: $0.offset + 1, item: $0.element) }
        guard !trimmedQuery.isEmpty else { return [] }
        return indexed.filter { entry in
            entry.item.title.localizedStandardContains(trimmedQuery)
                || entry.item.artist.localizedStandardContains(trimmedQuery)
                || entry.item.album.localizedStandardContains(trimmedQuery)
                || entry.item.subtitle.localizedStandardContains(trimmedQuery)
        }
    }

    private var filteredFolderContainers: [MusicServiceItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        return activeFolderItems.filter { item in
            item.isContainer && (
                item.title.localizedStandardContains(trimmedQuery)
                    || item.subtitle.localizedStandardContains(trimmedQuery)
            )
        }
    }

    private var filteredLibrarySections: [MusicServiceLibrarySection] {
        netEaseStore.searchLibrarySections(matching: trimmedQuery)
    }

    private var filteredLibraryTracks: [MusicServiceItem] {
        netEaseStore.searchLibraryCachedTracks(matching: trimmedQuery)
    }

    private var filteredLibraryAlbums: [MusicServiceItem] {
        netEaseStore.searchLibraryCachedAlbums(matching: trimmedQuery)
    }

    var body: some View {
        Group {
            switch scope {
            case .currentPlaylist:
                currentPlaylistContent
            case .library:
                libraryContent
            }
        }
        .task(id: "\(scope.rawValue)-\(speaker?.id ?? "")-\(netEaseStore.isAuthorized)") {
            guard netEaseStore.isAuthorized else { return }
            async let webPlaylistsLoad: Void = netEaseStore.webAccountStore.loadCreatedPlaylistsIfNeeded()
            if scope == .library, let speaker {
                await netEaseStore.loadLibraryIfNeeded(using: speaker)
            }
            _ = await webPlaylistsLoad
        }
        .netEaseActionErrorAlert(
            isPresented: $trackActions.isShowingActionError,
            message: trackActions.actionErrorMessage,
            needsWebLogin: $trackActions.actionErrorNeedsWebLogin,
            webAccountStore: netEaseStore.webAccountStore
        )
        .onDisappear {
            trackActions.cancelPendingLinkResolution(toastStore: toastStore)
        }
    }

    @ViewBuilder
    private var currentPlaylistContent: some View {
        let folderTitle = activeFolder?.title ?? String(localized: "当前歌单")
        let folderTracks = filteredFolderTracks
        let folderContainers = filteredFolderContainers
        if trimmedQuery.isEmpty {
            EmptyStateView(
                String(localized: "在「\(folderTitle)」中查找"),
                systemImage: "magnifyingglass",
                description: String(localized: "输入歌名、艺人或专辑筛选当前歌单中的曲目。")
            )
        } else if folderTracks.isEmpty && folderContainers.isEmpty {
            EmptyStateView.search(
                text: trimmedQuery,
                description: String(localized: "「\(folderTitle)」中没有匹配曲目，可以切换到云端继续搜索。")
            ) {
                Button("在云端搜索", action: onSwitchToCloud)
            }
        } else {
            let playlists = (netEaseStore.isAuthorized && netEaseStore.webAccountStore.isSignedIn)
                ? netEaseStore.webTargetPlaylists()
                : []
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !folderTracks.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(folderTracks, id: \.item.id) { entry in
                                trackRow(index: entry.index, item: entry.item, targetPlaylists: playlists)
                            }
                        }
                    }

                    if !folderContainers.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("更多内容")
                                .font(.title2.bold())
                                .foregroundStyle(.primary)

                            LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                                ForEach(folderContainers) { item in
                                    let resolvedItem = netEaseStore.resolvedItem(item)
                                    MediaItemCardView(
                                        item: resolvedItem,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(item),
                                        onTogglePin: { netEaseStore.togglePinned($0) },
                                        onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: resolvedItem) != nil ? onDeletePlaylistItem : nil
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(contentPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        let libraryTracks = filteredLibraryTracks
        let libraryAlbums = filteredLibraryAlbums
        let librarySections = filteredLibrarySections
        let hasMatches = !libraryTracks.isEmpty || !libraryAlbums.isEmpty || !librarySections.isEmpty

        if !netEaseStore.isAuthorized {
            EmptyStateView(
                String(localized: "请先登录网易云音乐"),
                systemImage: "magnifyingglass",
                description: String(localized: "登录后即可搜索你的歌单与喜爱内容。")
            )
        } else if trimmedQuery.isEmpty {
            EmptyStateView(
                String(localized: "搜索资料库"),
                systemImage: "magnifyingglass",
                description: String(localized: "输入关键词快速查找你的歌单、喜爱内容以及已浏览过的专辑与单曲。")
            )
        } else if speaker != nil
                    && netEaseStore.libraryLoadPhase.showsSkeletonWhenEmpty
                    && netEaseStore.libraryContent.isEmpty
                    && !hasMatches {
            ProgressView("正在加载资料库…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !hasMatches {
            EmptyStateView.search(
                text: trimmedQuery,
                description: String(localized: "你的资料库中没有匹配项，可以切换到云端继续搜索。")
            ) {
                Button("在云端搜索", action: onSwitchToCloud)
            }
        } else {
            let playlists = (netEaseStore.isAuthorized && netEaseStore.webAccountStore.isSignedIn)
                ? netEaseStore.webTargetPlaylists()
                : []
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !libraryTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("单曲")
                                .font(.title2.bold())
                                .foregroundStyle(.primary)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(libraryTracks.enumerated()), id: \.element.id) { index, track in
                                    trackRow(index: index + 1, item: track, targetPlaylists: playlists)
                                }
                            }
                        }
                    }

                    if !libraryAlbums.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("专辑")
                                .font(.title2.bold())
                                .foregroundStyle(.primary)

                            LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                                ForEach(libraryAlbums) { album in
                                    let resolvedAlbum = netEaseStore.resolvedItem(album)
                                    MediaItemCardView(
                                        item: resolvedAlbum,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: resolvedAlbum) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(album),
                                        onTogglePin: { netEaseStore.togglePinned($0) }
                                    )
                                }
                            }
                        }
                    }

                    ForEach(librarySections) { section in
                        VStack(alignment: .leading, spacing: 16) {
                            Text(section.title)
                                .font(.title2.bold())
                                .foregroundStyle(.primary)

                            LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                                ForEach(section.items) { item in
                                    let resolvedItem = netEaseStore.resolvedItem(item)
                                    MediaItemCardView(
                                        item: resolvedItem,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(item),
                                        onTogglePin: { netEaseStore.togglePinned($0) },
                                        onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: resolvedItem) != nil ? onDeletePlaylistItem : nil
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(contentPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
    }

    private func trackRow(
        index: Int,
        item: MusicServiceItem,
        targetPlaylists: [NetEaseWebPlaylist]
    ) -> some View {
        return MediaTrackRowView(
            index: index,
            item: item,
            onPlay: onPlayItem,
            onPlayNext: onPlayNextItem,
            onEnqueue: onEnqueueItem,
            isLiked: netEaseStore.isTrackLiked(item),
            onToggleLike: speaker.map { currentSpeaker in
                { track in
                    trackActions.toggleLike(
                        for: track,
                        netEaseStore: netEaseStore,
                        speaker: currentSpeaker,
                        toastStore: toastStore
                    )
                }
            },
            targetPlaylists: targetPlaylists,
            onAddToPlaylist: (netEaseStore.isAuthorized && netEaseStore.webAccountStore.isSignedIn) ? { track, playlist in
                trackActions.addTrackToWebPlaylist(
                    track,
                    playlist: playlist,
                    netEaseStore: netEaseStore,
                    toastStore: toastStore
                )
            } : nil,
            onPromptLoginForPlaylist: (netEaseStore.isAuthorized && !netEaseStore.webAccountStore.isSignedIn) ? {
                netEaseStore.webAccountStore.isShowingLoginSheet = true
            } : nil,
            onOpenAlbum: speaker.map { currentSpeaker in
                { track in
                    trackActions.openMetadataLink(
                        for: track,
                        target: .album,
                        netEaseStore: netEaseStore,
                        speaker: currentSpeaker,
                        toastStore: toastStore,
                        onOpenItem: onOpenItem
                    )
                }
            },
            onOpenArtist: speaker.map { currentSpeaker in
                { track, artistName in
                    trackActions.openMetadataLink(
                        for: track,
                        target: .artist(name: artistName),
                        netEaseStore: netEaseStore,
                        speaker: currentSpeaker,
                        toastStore: toastStore,
                        onOpenItem: onOpenItem
                    )
                }
            }
        )
    }
}

#if DEBUG
#Preview("资料库本地搜索结果") {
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
                        id: "preview-local-1",
                        title: "爵士与深夜咖啡",
                        subtitle: "26 首歌曲",
                        artworkURL: nil,
                        itemType: "playlist",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    ),
                    MusicServiceItem(
                        id: "preview-local-2",
                        title: "复古爵士黑胶精选",
                        subtitle: "19 首歌曲",
                        artworkURL: nil,
                        itemType: "playlist",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    )
                ]
            )
        ]
    )

    return LocalSearchResultsView(
        scope: .library,
        query: "爵士",
        activeFolder: nil,
        netEaseStore: netEaseStore,
        speaker: nil,
        onOpenItem: { _ in },
        onPlayItem: { _ in },
        onEnqueueItem: { _ in },
        onSwitchToCloud: {}
    )
    #if os(macOS)
    .frame(width: 720, height: 480)
    #endif
}

#Preview("当前歌单无匹配") {
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true

    return LocalSearchResultsView(
        scope: .currentPlaylist,
        query: "交响乐",
        activeFolder: MusicServiceBreadcrumb(id: "preview-folder", title: "午后轻音乐"),
        netEaseStore: netEaseStore,
        speaker: nil,
        onOpenItem: { _ in },
        onPlayItem: { _ in },
        onEnqueueItem: { _ in },
        onSwitchToCloud: {}
    )
    #if os(macOS)
    .frame(width: 720, height: 420)
    #endif
}
#endif
