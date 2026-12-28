import SwiftUI

struct MusicSearchResultsView: View {
    let query: String
    @Bindable var netEaseStore: NetEaseMusicStore
    let speaker: SonosSpeaker?
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onPlayNextItem: ((MusicServiceItem) -> Void)? = nil
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil

    @State private var selectedCategoryID: String? = nil
    @State private var isShowingActionError = false
    @State private var actionErrorMessage = ""
    @State private var actionErrorNeedsWebLogin = false
    @State private var resolvingLinkTask: Task<Void, Never>?
    @State private var resolvingLinkToastID: UUID?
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

    private var effectiveResultsByCategory: [String: [MusicServiceItem]] {
        guard netEaseStore.activeSearchQuery == trimmedQuery else { return [:] }
        return netEaseStore.searchResultsByCategory
    }

    private var effectiveSearchPhase: ContentLoadPhase {
        guard netEaseStore.activeSearchQuery == trimmedQuery else {
            return trimmedQuery.isEmpty ? .loaded : .idle
        }
        return netEaseStore.searchLoadPhase
    }

    private var availableCategories: [MusicServiceSearchCategory] {
        netEaseStore.searchCategories
    }

    private var visibleCategories: [MusicServiceSearchCategory] {
        if let selectedCategoryID {
            return availableCategories.filter { $0.id == selectedCategoryID }
        }
        return availableCategories.filter { !(effectiveResultsByCategory[$0.id]?.isEmpty ?? true) }
    }

    private var totalResultCount: Int {
        effectiveResultsByCategory.values.reduce(0) { $0 + $1.count }
    }

    var body: some View {
        ZStack {
            if !netEaseStore.isAuthorized {
                EmptyStateView(
                    String(localized: "请先登录网易云音乐"),
                    systemImage: "magnifyingglass",
                    description: String(localized: "登录后即可搜索歌曲、专辑、艺人与歌单。")
                )
            } else if speaker == nil {
                EmptyStateView(
                    String(localized: "未连接到 Sonos 音箱"),
                    systemImage: "hifispeaker",
                    description: String(localized: "请先连接同一局域网内的 Sonos 音箱后再使用云端搜索。")
                )
            } else if totalResultCount == 0 && effectiveSearchPhase.showsSkeletonWhenEmpty {
                searchSkeletonView
            } else if let errorMessage = effectiveSearchPhase.errorMessage {
                EmptyStateView(
                    String(localized: "搜索失败"),
                    systemImage: "exclamationmark.triangle",
                    description: errorMessage
                )
            } else if totalResultCount == 0 {
                EmptyStateView.search(text: query)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        categoryFilterBar

                        ForEach(visibleCategories) { category in
                            let items = effectiveResultsByCategory[category.id] ?? []
                            if !items.isEmpty {
                                categorySection(category: category, items: items)
                            }
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollEdgeEffectStyle(.soft, for: .all)
                .refreshable {
                    guard let speaker else { return }
                    await netEaseStore.performSearch(query: trimmedQuery, using: speaker)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(speaker?.id ?? "")-\(speaker?.host ?? "")-\(trimmedQuery)") {
            guard let speaker else { return }
            async let webPlaylistsLoad: Void = netEaseStore.webAccountStore.loadCreatedPlaylistsIfNeeded()
            if netEaseStore.activeSearchQuery != trimmedQuery
                || (!netEaseStore.searchLoadPhase.hasLoaded && !netEaseStore.searchLoadPhase.isLoading) {
                await netEaseStore.performSearch(query: trimmedQuery, using: speaker)
            }
            _ = await webPlaylistsLoad
        }
        .netEaseActionErrorAlert(
            isPresented: $isShowingActionError,
            message: actionErrorMessage,
            needsWebLogin: $actionErrorNeedsWebLogin,
            webAccountStore: netEaseStore.webAccountStore
        )
        .onDisappear {
            resolvingLinkTask?.cancel()
            resolvingLinkTask = nil
            if let resolvingLinkToastID {
                toastStore?.dismiss(id: resolvingLinkToastID)
                self.resolvingLinkToastID = nil
            }
        }
        .onChange(of: query) {
            selectedCategoryID = nil
        }
    }

    private var searchSkeletonView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                categorySection(
                    category: MusicServiceSearchCategory(id: "skeleton-tracks", title: String(localized: "单曲")),
                    items: MusicServiceItem.skeletonTracks(prefix: "skeleton-search-track", count: 5)
                )

                categorySection(
                    category: MusicServiceSearchCategory(id: "skeleton-playlists", title: String(localized: "歌单与专辑")),
                    items: MusicServiceItem.skeletonCards(prefix: "skeleton-search-card", count: 4)
                )
            }
            .padding(contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDisabled(true)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .skeletonLoading(accessibilityLabel: String(localized: "正在搜索「\(query)」"))
    }

    @ViewBuilder
    private var categoryFilterBar: some View {
        if !availableCategories.isEmpty {
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        categoryFilterToggle(title: String(localized: "全部"), categoryID: nil)

                        ForEach(availableCategories) { category in
                            let count = effectiveResultsByCategory[category.id]?.count ?? 0
                            categoryFilterToggle(title: "\(category.title) (\(count))", categoryID: category.id)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    #if os(iOS)
					.controlSize(.small)
                    #endif
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    @ViewBuilder
    private func categoryFilterToggle(title: String, categoryID: String?) -> some View {
        let isSelected = selectedCategoryID == categoryID
        if isSelected {
            Toggle(title, isOn: categorySelectionBinding(for: categoryID))
                .toggleStyle(.button)
                .buttonStyle(.glassProminent)
        } else {
            Toggle(title, isOn: categorySelectionBinding(for: categoryID))
                .toggleStyle(.button)
                .buttonStyle(.glass)
        }
    }

    private func categorySelectionBinding(for categoryID: String?) -> Binding<Bool> {
        Binding(
            get: { selectedCategoryID == categoryID },
            set: { isOn in
                if isOn {
                    selectedCategoryID = categoryID
                }
            }
        )
    }

    @ViewBuilder
    private func categorySection(category: MusicServiceSearchCategory, items: [MusicServiceItem]) -> some View {
        let isCardCategory = items.contains { $0.isContainer }

        VStack(alignment: .leading, spacing: 16) {
            Text(category.title)
                .font(.title2.bold())
                .foregroundStyle(.primary)

            if isCardCategory {
                LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                    ForEach(items) { item in
                        MediaItemCardView(
                            item: item,
                            onOpen: onOpenItem,
                            onPlay: onPlayItem,
                            onEnqueue: onEnqueueItem,
                            onUnlike: netEaseStore.collectedSectionKind(for: item) != nil ? onUnlikeItem : nil,
                            isPinned: netEaseStore.isPinned(item),
                            onTogglePin: { netEaseStore.togglePinned($0) }
                        )
                    }
                }
            } else {
                let targetPlaylists = netEaseStore.webAccountStore.isSignedIn
                    ? netEaseStore.webTargetPlaylists()
                    : []
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        trackRow(
                            index: index + 1,
                            item: item,
                            targetPlaylists: item.isContainer ? [] : targetPlaylists
                        )
                    }
                }
            }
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
            onPlay: { track in
                if track.isBrowsable {
                    onOpenItem(track)
                } else if track.canPlay {
                    onPlayItem(track)
                }
            },
            onPlayNext: onPlayNextItem,
            onEnqueue: onEnqueueItem,
            isLiked: netEaseStore.isTrackLiked(item),
            onToggleLike: (!item.isContainer && speaker != nil) ? { track in
                guard let speaker else { return }
                toggleLike(for: track, using: speaker)
            } : nil,
            targetPlaylists: targetPlaylists,
            onAddToPlaylist: (!item.isContainer && netEaseStore.webAccountStore.isSignedIn) ? { track, playlist in
                addTrackToWebPlaylist(track, playlist: playlist)
            } : nil,
            onPromptLoginForPlaylist: (!item.isContainer && !netEaseStore.webAccountStore.isSignedIn) ? {
                netEaseStore.webAccountStore.isShowingLoginSheet = true
            } : nil,
            onOpenAlbum: speaker.map { currentSpeaker in
                { track in
                    openMetadataLink(for: track, target: .album, using: currentSpeaker)
                }
            },
            onOpenArtist: speaker.map { currentSpeaker in
                { track, artistName in
                    openMetadataLink(for: track, target: .artist(name: artistName), using: currentSpeaker)
                }
            }
        )
    }

    private func toggleLike(
        for track: MusicServiceItem,
        using speaker: SonosSpeaker
    ) {
        let targetLiked = !netEaseStore.isTrackLiked(track)
        toastStore?.showLoading(
            targetLiked
                ? String(localized: "正在将「\(track.title)」加入“我喜爱的歌曲”…")
                : String(localized: "正在将「\(track.title)」移出“我喜爱的歌曲”…")
        )

        Task {
            do {
                try await netEaseStore.setTrackLiked(targetLiked, track: track, using: speaker)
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

    private func openMetadataLink(
        for track: MusicServiceItem,
        target: MusicServiceLinkTarget,
        using speaker: SonosSpeaker
    ) {
        if let direct = netEaseStore.directDestinationItem(for: track, target: target) {
            onOpenItem(direct)
            return
        }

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
                    onOpenItem(destination)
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
}

#if DEBUG
#Preview("云端搜索结果") {
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.activeSearchQuery = "爵士"
    netEaseStore.searchCategories = [
        MusicServiceSearchCategory(id: "tracks", title: "歌曲"),
        MusicServiceSearchCategory(id: "playlists", title: "歌单")
    ]
    netEaseStore.searchResultsByCategory = [
        "tracks": [
            MusicServiceItem(
                id: "preview-search-t1",
                title: "午夜萨克斯",
                subtitle: "苏晚晴 · 城市夜色",
                artist: "苏晚晴",
                album: "城市夜色",
                artworkURL: nil,
                itemType: "track",
                isContainer: false,
                canPlay: true,
                canEnumerate: false,
                durationSeconds: 218,
                mimeType: ""
            ),
            MusicServiceItem(
                id: "preview-search-t2",
                title: "咖啡馆的雨",
                subtitle: "林屿 · 慢时光",
                artist: "林屿",
                album: "慢时光",
                artworkURL: nil,
                itemType: "track",
                isContainer: false,
                canPlay: true,
                canEnumerate: false,
                durationSeconds: 196,
                mimeType: ""
            )
        ],
        "playlists": [
            MusicServiceItem(
                id: "preview-search-p1",
                title: "经典爵士入眠精选",
                subtitle: "35 首歌曲",
                artworkURL: nil,
                itemType: "playlist",
                isContainer: true,
                canPlay: true,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            )
        ]
    ]

    return MusicSearchResultsView(
        query: "爵士",
        netEaseStore: netEaseStore,
        speaker: nil,
        onOpenItem: { _ in },
        onPlayItem: { _ in }
    )
    #if os(macOS)
    .frame(width: 760, height: 560)
    #endif
}

#Preview("搜索加载中") {
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.searchLoadPhase = .loading
    netEaseStore.activeSearchQuery = "爵士"

    return MusicSearchResultsView(
        query: "爵士",
        netEaseStore: netEaseStore,
        speaker: nil,
        onOpenItem: { _ in },
        onPlayItem: { _ in }
    )
    #if os(macOS)
    .frame(width: 760, height: 560)
    #endif
}
#endif
