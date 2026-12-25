import SwiftUI

/// 歌单、专辑、播客与艺术家共用的二级详情页（对应设计稿 `Library/Created Playlist` 与 `Library/Artist`）。
struct NetEaseFolderDetailView: View {
    let folder: MusicServiceBreadcrumb
    @Bindable var netEaseStore: NetEaseMusicStore
    let speaker: SonosSpeaker?
    var externalSearchText: String? = nil
    var onSearchInCloud: ((String) -> Void)? = nil
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onPlayNextItem: ((MusicServiceItem) async -> Bool)? = nil
    let onEnqueueItem: (MusicServiceItem) async -> Bool
    let onPlayItems: ([MusicServiceItem], String) -> Void
    let onEnqueueItems: ([MusicServiceItem], String) async -> Bool
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onLoadItems: ((String, SonosSpeaker) async throws -> [MusicServiceItem])? = nil

    @State private var items: [MusicServiceItem] = []
    @State private var loadPhase: ContentLoadPhase = .idle
    @State private var activeFolderKey: String?
    @State private var resolvingLinkTask: Task<Void, Never>?
    @State private var resolvingLinkToastID: UUID?
    @State private var isShowingActionError = false
    @State private var actionErrorMessage = ""
    @State private var actionErrorNeedsWebLogin = false
    @State private var isHeaderTitleVisible = true

    @Environment(KeyboardCommandRouter.self) private var commandRouter: KeyboardCommandRouter?
    @Environment(PlayerStore.self) private var playerStore: PlayerStore?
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

    private var trackListPadding: CGFloat {
        contentPadding - 8
    }

    private var itemSpacing: CGFloat {
        isCompactWidth ? 16 : 24
    }

    private var gridColumns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: isCompactWidth ? 148 : 200, maximum: 240),
                spacing: itemSpacing,
                alignment: .top
            )
        ]
    }

    private var currentFolderKey: String? {
        speaker.map { "\($0.id)-\($0.host)-\(folder.id)" }
    }

    private var displayedItems: [MusicServiceItem] {
        guard let currentFolderKey else { return [] }
        if activeFolderKey == currentFolderKey {
            return items
        }
        if onLoadItems == nil {
            return netEaseStore.cachedItems(forFolderID: folder.id)
        }
        return []
    }

    private var effectiveLoadPhase: ContentLoadPhase {
        guard let currentFolderKey else { return .idle }
        if activeFolderKey == currentFolderKey {
            return loadPhase
        }
        if onLoadItems == nil, !netEaseStore.cachedItems(forFolderID: folder.id).isEmpty {
            return .loaded
        }
        return .idle
    }

    private var trackItems: [MusicServiceItem] {
        displayedItems.filter { !$0.isContainer }
    }

    private var trimmedSearchQuery: String {
        (externalSearchText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredIndexedTrackItems: [(index: Int, item: MusicServiceItem)] {
        let indexed = trackItems.enumerated().map { (index: $0.offset + 1, item: $0.element) }
        let query = trimmedSearchQuery
        guard !query.isEmpty else { return indexed }
        return indexed.filter { entry in
            entry.item.title.localizedStandardContains(query)
                || entry.item.artist.localizedStandardContains(query)
                || entry.item.album.localizedStandardContains(query)
                || entry.item.subtitle.localizedStandardContains(query)
        }
    }

    private var containerItems: [MusicServiceItem] {
        displayedItems.filter { $0.isContainer }
    }

    private var usesFlowingGradientCover: Bool {
        folder.isPersonalFM
    }

    private var resolvedArtworkURL: URL? {
        if usesFlowingGradientCover {
            return nil
        }
        return folder.artworkURL ?? displayedItems.first(where: { $0.artworkURL != nil })?.artworkURL
    }

    private var resolvedDescription: String {
        if !folder.subtitle.isEmpty {
            return folder.subtitle
        }
        if !trackItems.isEmpty {
            return String(localized: "\(trackItems.count) 首歌曲")
        }
        return ""
    }

    private var hasOnlySubContainers: Bool {
        !containerItems.isEmpty && trackItems.isEmpty
    }

    private var canPlayCollection: Bool {
        if hasOnlySubContainers {
            return false
        }
        if !displayedItems.isEmpty {
            return trackItems.contains(where: \.canPlay)
        }
        if effectiveLoadPhase.hasLoaded {
            return false
        }
        return folder.canPlay && !netEaseStore.isKnownNonPlayableContainer(id: folder.id)
    }

    private var pinAction: (() -> Void)? {
        #if os(macOS)
        guard folder.asMusicServiceItem.canPinToSidebar else { return nil }
        return {
            var updatedFolder = folder
            if updatedFolder.artworkURL == nil {
                updatedFolder.artworkURL = resolvedArtworkURL
            }
            netEaseStore.togglePinned(updatedFolder.asMusicServiceItem)
        }
        #else
        return nil
        #endif
    }

    private var navigationBarTitle: String {
        #if os(macOS)
        guard speaker != nil else { return folder.displayTitle }
        return isHeaderTitleVisible ? "" : folder.displayTitle
        #else
        folder.displayTitle
        #endif
    }

    var body: some View {
        Group {
            if let speaker {
                folderContent(using: speaker)
            } else {
                EmptyStateView(
                    String(localized: "未连接音箱"),
                    systemImage: "hifispeaker",
                    description: String(localized: "请先连接 Sonos 音箱后再浏览内容。")
                )
            }
        }
        .navigationTitle(navigationBarTitle)
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func folderContent(using speaker: SonosSpeaker) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MediaCollectionHeaderView(
                    title: folder.displayTitle,
                    description: resolvedDescription,
                    artworkURL: resolvedArtworkURL,
                    isArtistStyle: folder.isArtistStyle,
                    usesFlowingGradientCover: usesFlowingGradientCover,
                    canPlay: canPlayCollection,
                    canEnqueue: canPlayCollection,
                    onPlay: handlePlayCollection,
                    onEnqueue: handleEnqueueCollection,
                    isPinned: netEaseStore.isPinned(folder),
                    onTogglePin: pinAction,
                    onTitleVisibilityChange: { isVisible in
                        isHeaderTitleVisible = isVisible
                    }
                )

                if let displayError = effectiveLoadPhase.errorMessage ?? netEaseStore.errorMessage {
                    Text(displayError)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .padding(.horizontal, contentPadding)
                        .padding(.top, contentPadding)
                }

                if displayedItems.isEmpty && effectiveLoadPhase.showsSkeletonWhenEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(
                            Array(MusicServiceItem.skeletonTracks(prefix: "skeleton-folder", count: 8).enumerated()),
                            id: \.element.id
                        ) { index, item in
                            MediaTrackRowView(
                                index: index + 1,
                                item: item,
                                onPlay: { _ in },
                                onEnqueue: { _ in }
                            )
                        }
                    }
                    .padding(trackListPadding)
                    .skeletonLoading(accessibilityLabel: String(localized: "正在加载「\(folder.displayTitle)」"))
                } else if displayedItems.isEmpty {
                    EmptyStateView(
                        String(localized: "暂无内容"),
                        systemImage: "music.note.list",
                        description: String(localized: "当前目录下没有可显示的歌单或曲目。")
                    )
                    .padding(.vertical, 32)
                } else {
                    if !trackItems.isEmpty {
                        if filteredIndexedTrackItems.isEmpty {
                            if let onSearchInCloud {
                                EmptyStateView.search(
                                    text: trimmedSearchQuery,
                                    description: String(localized: "「\(folder.displayTitle)」中没有匹配曲目，可以切换到云端继续搜索。")
                                ) {
                                    Button("在云端搜索") {
                                        onSearchInCloud(trimmedSearchQuery)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                            } else {
                                EmptyStateView.search(text: trimmedSearchQuery)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 32)
                            }
                        } else {
                            let removableWebPlaylist = netEaseStore.matchingWebCreatedPlaylist(for: folder)
                            let isWebSignedIn = netEaseStore.webAccountStore.isSignedIn
                            let targetPlaylists = isWebSignedIn
                                ? netEaseStore.webTargetPlaylists(excludingFolder: folder)
                                : []
                            let indexedTracks = filteredIndexedTrackItems
                            LazyVStack(spacing: 0) {
                                ForEach(indexedTracks, id: \.item.id) { entry in
                                    MediaTrackRowView(
                                        index: entry.index,
                                        item: entry.item,
                                        onPlay: onPlayItem,
                                        onPlayNext: onPlayNextItem.map { handler in
                                            { track in
                                                Task {
                                                    _ = await handler(track)
                                                }
                                            }
                                        },
                                        onEnqueue: { track in
                                            Task {
                                                _ = await onEnqueueItem(track)
                                            }
                                        },
                                        isLiked: netEaseStore.isTrackLiked(entry.item, inFolder: folder),
                                        onToggleLike: { track in
                                            toggleLike(for: track, using: speaker)
                                        },
                                        targetPlaylists: targetPlaylists,
                                        onAddToPlaylist: isWebSignedIn
                                            ? { track, playlist in
                                                addTrackToWebPlaylist(track, playlist: playlist)
                                            }
                                            : nil,
                                        onRemoveFromPlaylist: removableWebPlaylist.map { playlist in
                                            { track in
                                                removeTrackFromWebPlaylist(track, playlist: playlist)
                                            }
                                        },
                                        onPromptLoginForPlaylist: !isWebSignedIn
                                            ? {
                                                netEaseStore.webAccountStore.isShowingLoginSheet = true
                                            }
                                            : nil,
                                        onOpenAlbum: { track in
                                            openMetadataLink(for: track, target: .album, using: speaker)
                                        },
                                        onOpenArtist: { track, artistName in
                                            openMetadataLink(for: track, target: .artist(name: artistName), using: speaker)
                                        }
                                    )
                                }
                            }
                            .padding(trackListPadding)
                        }
                    }

                    if !containerItems.isEmpty {
                        VStack(alignment: .leading, spacing: itemSpacing) {
                            if !trackItems.isEmpty {
                                Text("更多内容")
                                    .appTextStyle(.sectionTitle)
                                    .foregroundStyle(.primary)
                            }

                            LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                                ForEach(containerItems) { item in
                                    let resolvedItem = netEaseStore.resolvedItem(item)
                                    MediaItemCardView(
                                        item: resolvedItem,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: { target in
                                            Task {
                                                _ = await onEnqueueItem(target)
                                            }
                                        },
                                        onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(item),
                                        onTogglePin: { netEaseStore.togglePinned($0) }
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, contentPadding)
                        .padding(.top, trackItems.isEmpty ? contentPadding : 0)
                        .padding(.bottom, contentPadding)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(folder.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .opacity(isHeaderTitleVisible ? 0 : 1)
                    .animation(.easeInOut(duration: 0.2), value: isHeaderTitleVisible)
                    .accessibilityHidden(isHeaderTitleVisible)
            }
        }
        #endif
        .refreshable {
            await loadFolder(using: speaker, forceRefresh: true)
        }
        .task(id: "\(speaker.id)-\(speaker.host)-\(folder.id)") {
            isHeaderTitleVisible = true
            commandRouter?.registerFolderRefresh(id: folder.id) {
                await loadFolder(using: speaker, forceRefresh: true)
            }
            async let webPlaylistsLoad: Void = netEaseStore.webAccountStore.loadCreatedPlaylistsIfNeeded()
            await loadFolder(using: speaker)
            _ = await webPlaylistsLoad
        }
        .alert("操作失败", isPresented: $isShowingActionError) {
            if actionErrorNeedsWebLogin {
                Button("重新扫码登录") {
                    actionErrorNeedsWebLogin = false
                    netEaseStore.webAccountStore.isShowingLoginSheet = true
                }
            }
            Button("确定", role: .cancel) {
                actionErrorNeedsWebLogin = false
            }
        } message: {
            Text(actionErrorMessage)
        }
        .onDisappear {
            commandRouter?.unregisterFolderRefresh(id: folder.id)
            resolvingLinkTask?.cancel()
            resolvingLinkTask = nil
            if let resolvingLinkToastID {
                toastStore?.dismiss(id: resolvingLinkToastID)
                self.resolvingLinkToastID = nil
            }
        }
    }

    private func toggleLike(
        for track: MusicServiceItem,
        using speaker: SonosSpeaker
    ) {
        let targetFolderID = folder.id
        let targetLiked = !netEaseStore.isTrackLiked(track, inFolder: folder)
        toastStore?.showLoading(
            targetLiked
                ? String(localized: "正在将「\(track.title)」加入“我喜爱的歌曲”…")
                : String(localized: "正在将「\(track.title)」移出“我喜爱的歌曲”…")
        )

        Task {
            do {
                try await netEaseStore.setTrackLiked(targetLiked, track: track, using: speaker)
                if folder.id == targetFolderID && !targetLiked && netEaseStore.isLikedSongsPlaylist(folder) {
                    items.removeAll { $0.id == track.id }
                }
                toastStore?.show(
                    targetLiked
                        ? String(localized: "已将「\(track.title)」加入“我喜爱的歌曲”")
                        : String(localized: "已将「\(track.title)」移出“我喜爱的歌曲”"),
                    style: .favorite
                )
            } catch where error.isCancellation {
                return
            } catch {
                toastStore?.showError(error.localizedDescription)
            }
        }
    }

    private func addTrackToWebPlaylist(
        _ track: MusicServiceItem,
        playlist: NetEaseWebPlaylist
    ) {
        let toastID = toastStore?.showLoading(
            String(localized: "正在将「\(track.title)」添加到「\(playlist.name)」…")
        )

        Task {
            do {
                try await netEaseStore.addTrack(track, toWebPlaylist: playlist)
                toastStore?.showSuccess(
                    String(localized: "已将「\(track.title)」添加到「\(playlist.name)」")
                )
            } catch NetEaseWebClientError.trackAlreadyInPlaylist {
                toastStore?.showInfo(
                    NetEaseWebClientError.trackAlreadyInPlaylist.localizedDescription
                )
            } catch NetEaseWebClientError.sessionExpired {
                toastStore?.dismiss(id: toastID)
                actionErrorNeedsWebLogin = true
                actionErrorMessage = NetEaseWebClientError.sessionExpired.localizedDescription
                isShowingActionError = true
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
            } catch {
                toastStore?.showError(error.localizedDescription)
            }
        }
    }

    private func removeTrackFromWebPlaylist(
        _ track: MusicServiceItem,
        playlist: NetEaseWebPlaylist
    ) {
        let targetFolderID = folder.id
        let toastID = toastStore?.showLoading(
            String(localized: "正在将「\(track.title)」从「\(playlist.name)」移除…")
        )

        Task {
            do {
                try await netEaseStore.removeTrack(track, fromWebPlaylist: playlist, inFolder: folder)
                if folder.id == targetFolderID {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        items.removeAll { $0.id == track.id }
                    }
                }
                toastStore?.showSuccess(
                    String(localized: "已将「\(track.title)」从「\(playlist.name)」移除")
                )
            } catch NetEaseWebClientError.sessionExpired {
                toastStore?.dismiss(id: toastID)
                actionErrorNeedsWebLogin = true
                actionErrorMessage = NetEaseWebClientError.sessionExpired.localizedDescription
                isShowingActionError = true
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
            } catch {
                toastStore?.showError(error.localizedDescription)
            }
        }
    }

    private func openMetadataLink(
        for track: MusicServiceItem,
        target: MusicServiceLinkTarget,
        using speaker: SonosSpeaker
    ) {
        // 方案 A：单曲自带编号时直接跳转，避免多余网络请求与加载闪烁
        if let direct = netEaseStore.directDestinationItem(for: track, target: target) {
            if direct.id != folder.id {
                onOpenItem(direct)
            }
            return
        }

        // 方案 B：兜底查询扩展元数据或按名称搜索
        resolvingLinkTask?.cancel()
        if let resolvingLinkToastID {
            toastStore?.dismiss(id: resolvingLinkToastID)
            self.resolvingLinkToastID = nil
        }

        let label = target.displayLabel
        let displayName: String = switch target {
        case .album: track.album
        case .artist(let name): name
        }
        let loadingMessage = displayName.isEmpty
            ? String(localized: "正在查找\(label)…")
            : String(localized: "正在查找\(label)「\(displayName)」…")
        let toastID = toastStore?.showLoading(loadingMessage)
        resolvingLinkToastID = toastID

        resolvingLinkTask = Task {
            do {
                let destination = try await netEaseStore.resolveDestinationItem(
                    for: track,
                    target: target,
                    using: speaker
                )
                guard !Task.isCancelled else { return }
                if let destination {
                    toastStore?.dismiss(id: toastID)
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    if destination.id != folder.id {
                        onOpenItem(destination)
                    }
                } else {
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    toastStore?.showInfo(
                        displayName.isEmpty
                            ? String(localized: "未找到对应的\(label)页面。")
                            : String(localized: "未找到\(label)「\(displayName)」。")
                    )
                }
            } catch where error.isCancellation {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if resolvingLinkToastID == toastID {
                    resolvingLinkToastID = nil
                }
                toastStore?.showError(error.localizedDescription)
            }
        }
    }

    private func loadFolder(using speaker: SonosSpeaker, forceRefresh: Bool = false) async {
        let currentKey = "\(speaker.id)-\(speaker.host)-\(folder.id)"
        if !forceRefresh, activeFolderKey == currentKey, loadPhase.hasLoaded, !items.isEmpty {
            return
        }

        if !forceRefresh, onLoadItems == nil {
            let cached = netEaseStore.cachedItems(forFolderID: folder.id)
            if !cached.isEmpty {
                items = cached
                activeFolderKey = currentKey
                loadPhase = .loaded
                return
            }
        }

        let isNewFolder = activeFolderKey != currentKey
        if isNewFolder {
            items = []
            activeFolderKey = currentKey
        }

        let previousPhase: ContentLoadPhase = isNewFolder ? .idle : loadPhase
        loadPhase = .loading
        defer {
            if activeFolderKey == currentKey && loadPhase == .loading {
                loadPhase = previousPhase
            }
        }

        do {
            let fetched: [MusicServiceItem]
            if let onLoadItems {
                fetched = try await onLoadItems(folder.id, speaker)
            } else {
                fetched = try await netEaseStore.fetchFolderItems(id: folder.id, using: speaker)
            }
            guard !Task.isCancelled, activeFolderKey == currentKey else { return }
            items = fetched
            loadPhase = .loaded
            registerTrackArtworks(from: fetched, overwrite: false)
        } catch where error.isCancellation && Task.isCancelled {
            return
        } catch {
            guard !Task.isCancelled, activeFolderKey == currentKey else { return }
            loadPhase = .failed(error.localizedDescription)
        }
    }

    private func handlePlayCollection() {
        guard canPlayCollection else { return }
        if folder.canPlay && containerItems.isEmpty {
            registerTrackArtworks(from: trackItems, overwrite: true)
            onPlayItem(folder.asMusicServiceItem)
        } else {
            let playable = trackItems.filter(\.canPlay)
            if !playable.isEmpty {
                onPlayItems(playable, folder.title)
            }
        }
    }

    private func handleEnqueueCollection() async -> Bool {
        guard canPlayCollection else { return false }
        if folder.canPlay && containerItems.isEmpty {
            registerTrackArtworks(from: trackItems, overwrite: true)
            return await onEnqueueItem(folder.asMusicServiceItem)
        } else {
            let playable = trackItems.filter(\.canPlay)
            guard !playable.isEmpty else { return false }
            return await onEnqueueItems(playable, folder.title)
        }
    }

    private func registerTrackArtworks(from sourceItems: [MusicServiceItem], overwrite: Bool) {
        guard let playerStore else { return }
        let artworkEntries = sourceItems
            .filter { !$0.isContainer && $0.artworkURL != nil }
            .map { (title: $0.title, artist: $0.artist, artworkURL: $0.artworkURL) }
        guard !artworkEntries.isEmpty else { return }
        playerStore.registerFallbackArtworks(artworkEntries, overwrite: overwrite)
    }
}

#if DEBUG
#Preview("歌单详情") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true

    let folder = MusicServiceBreadcrumb(
        id: "preview-playlist-1",
        title: "午后咖啡馆轻音乐",
        subtitle: "温柔爵士与原声吉他精选 · 适合工作与阅读",
        itemType: "playlist",
        canPlay: true
    )

    let mockTracks: [MusicServiceItem] = [
        MusicServiceItem(
            id: "preview-track-1",
            title: "晴天微风",
            subtitle: "林屿 · 夏末来信",
            artist: "林屿",
            album: "夏末来信",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 214,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-track-2",
            title: "夜晚城市漫步",
            subtitle: "苏晚晴 · 霓虹信件",
            artist: "苏晚晴",
            album: "霓虹信件",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 228,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-track-3",
            title: "雨落窗台",
            subtitle: "陈默 · 慢时光",
            artist: "陈默",
            album: "慢时光",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 196,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-track-4",
            title: "咖啡馆的午后",
            subtitle: "林屿 / 苏晚晴 · 街角唱片",
            artist: "林屿 / 苏晚晴",
            album: "街角唱片",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 245,
            mimeType: ""
        )
    ]

    return NavigationStack {
        NetEaseFolderDetailView(
            folder: folder,
            netEaseStore: netEaseStore,
            speaker: speaker,
            onOpenItem: { _ in },
            onPlayItem: { _ in },
            onEnqueueItem: { _ in
                try? await Task.sleep(for: .milliseconds(800))
                return true
            },
            onPlayItems: { _, _ in },
            onEnqueueItems: { _, _ in
                try? await Task.sleep(for: .milliseconds(800))
                return true
            },
            onLoadItems: { _, _ in mockTracks }
        )
    }
    #if os(macOS)
    .frame(width: 780, height: 620)
    #endif
}

#Preview("艺术家详情") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true

    let artistFolder = MusicServiceBreadcrumb(
        id: "preview-artist-1",
        title: "苏晚晴",
        subtitle: "华语独立音乐人 · 热门单曲与精选专辑",
        itemType: "artist",
        canPlay: true,
        isArtistStyle: true
    )

    let mockItems: [MusicServiceItem] = [
        MusicServiceItem(
            id: "preview-artist-track-1",
            title: "夜晚城市漫步",
            subtitle: "苏晚晴 · 霓虹信件",
            artist: "苏晚晴",
            album: "霓虹信件",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 228,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-artist-track-2",
            title: "落日航线",
            subtitle: "苏晚晴 · 海岸线",
            artist: "苏晚晴",
            album: "海岸线",
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 205,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-artist-album-1",
            title: "霓虹信件",
            subtitle: "专辑 · 10 首歌曲",
            artworkURL: nil,
            itemType: "album",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-artist-album-2",
            title: "海岸线",
            subtitle: "专辑 · 8 首歌曲",
            artworkURL: nil,
            itemType: "album",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    ]

    return NavigationStack {
        NetEaseFolderDetailView(
            folder: artistFolder,
            netEaseStore: netEaseStore,
            speaker: speaker,
            onOpenItem: { _ in },
            onPlayItem: { _ in },
            onEnqueueItem: { _ in
                try? await Task.sleep(for: .milliseconds(800))
                return true
            },
            onPlayItems: { _, _ in },
            onEnqueueItems: { _, _ in
                try? await Task.sleep(for: .milliseconds(800))
                return true
            },
            onLoadItems: { _, _ in mockItems }
        )
    }
    #if os(macOS)
    .frame(width: 780, height: 680)
    #endif
}

#Preview("未连接音箱") {
    let netEaseStore = NetEaseMusicStore()
    let folder = MusicServiceBreadcrumb(
        id: "preview-folder-1",
        title: "午后咖啡馆轻音乐",
        subtitle: "温柔爵士与原声吉他精选",
        canPlay: true
    )

    return NavigationStack {
        NetEaseFolderDetailView(
            folder: folder,
            netEaseStore: netEaseStore,
            speaker: nil,
            onOpenItem: { _ in },
            onPlayItem: { _ in },
            onEnqueueItem: { _ in true },
            onPlayItems: { _, _ in },
            onEnqueueItems: { _, _ in true }
        )
    }
    #if os(macOS)
    .frame(width: 760, height: 560)
    #endif
}
#endif
