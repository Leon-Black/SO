import SwiftUI

struct HomeView: View {
    @Bindable var playerStore: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil
    let onOpenSection: (HomePlaylistSectionDestination) -> Void

    @Environment(\.scenePhase) private var scenePhase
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

    private var sectionSpacing: CGFloat {
        40
    }

    private var itemSpacing: CGFloat {
        isCompactWidth ? 16 : 24
    }

    private var carouselCardWidth: CGFloat {
        isCompactWidth ? 156 : 200
    }

    var body: some View {
        NetEaseAuthGateView(
            playerStore: playerStore,
            netEaseStore: netEaseStore,
            unauthorizedDescription: netEaseStore.homeLoadPhase.errorMessage ?? String(localized: "登录后即可浏览专属推荐、精选推荐并推送到 Sonos 音箱播放。")
        ) { speaker in
            authorizedContent(using: speaker)
        }
    }

    private func authorizedContent(using speaker: SonosSpeaker) -> some View {
        ZStack {
            if netEaseStore.homeContent.isEmpty && netEaseStore.homeLoadPhase.showsSkeletonWhenEmpty {
                homeSkeletonView
            } else if netEaseStore.homeContent.isEmpty {
                EmptyStateView(
                    String(localized: "暂无推荐内容"),
                    systemImage: "music.note.list",
                    description: netEaseStore.homeLoadPhase.errorMessage ?? String(localized: "未能从网易云音乐获取到首页推荐。")
                ) {
                    Button("重新加载") {
                        Task {
                            await netEaseStore.refreshHome(using: speaker)
                        }
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        if let errorMessage = netEaseStore.homeLoadPhase.errorMessage {
                            Text(errorMessage)
                                .font(.callout)
                                .foregroundStyle(.red)
                        }

                        if !netEaseStore.displayPersonalRecommendations.isEmpty {
                            personalSection
                        }

                        if !netEaseStore.homeContent.featuredRecommendations.isEmpty {
                            featuredSectionsView
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .refreshable {
                    await netEaseStore.refreshHome(using: speaker)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(speaker.id)-\(speaker.host)") {
            await netEaseStore.loadHomeIfNeeded(using: speaker)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                netEaseStore.retryFeaturedClassificationIfNeeded()
            }
        }
    }

    private var homeSkeletonView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                VStack(alignment: .leading, spacing: itemSpacing) {
                    Text("专属推荐")
                        .appTextStyle(.sectionTitle)
                        .foregroundStyle(.primary)

                    ScrollView(.horizontal) {
                        HStack(spacing: itemSpacing) {
                            ForEach(MusicServiceItem.skeletonFeaturedCards) { item in
                                FeaturedRecommendCardView(
                                    item: item,
                                    onOpen: { _ in },
                                    onPlay: { _ in }
                                )
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }

                playlistCarouselSection(
                    title: String(localized: "精选推荐"),
                    items: MusicServiceItem.skeletonCards(prefix: "skeleton-home", count: 8),
                    showsLoadingIndicator: false,
                    destination: nil
                )
            }
            .padding(contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDisabled(true)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .skeletonLoading(accessibilityLabel: String(localized: "正在加载首页内容"))
    }

    private var personalSection: some View {
        VStack(alignment: .leading, spacing: itemSpacing) {
            Text("专属推荐")
                .appTextStyle(.sectionTitle)
                .foregroundStyle(.primary)

            ScrollView(.horizontal) {
                HStack(spacing: itemSpacing) {
                    ForEach(netEaseStore.displayPersonalRecommendations) { item in
                        let resolvedItem = netEaseStore.resolvedItem(item)
                        FeaturedRecommendCardView(
                            item: resolvedItem,
                            onOpen: onOpenItem,
                            onPlay: onPlayItem,
                            onEnqueue: onEnqueueItem,
                            onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                            isPinned: netEaseStore.isPinned(resolvedItem),
                            onTogglePin: { netEaseStore.togglePinned($0) }
                        )
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    @ViewBuilder
    private var featuredSectionsView: some View {
        if netEaseStore.featuredSections.isEmpty {
            playlistCarouselSection(
                title: String(localized: "精选推荐"),
                items: netEaseStore.homeContent.featuredRecommendations,
                showsLoadingIndicator: netEaseStore.isClassifyingFeaturedPlaylists,
                destination: .allFeatured
            )
        } else {
            ForEach(Array(netEaseStore.featuredSections.enumerated()), id: \.element.id) { index, section in
                let sectionItems = netEaseStore.items(for: section)
                if !sectionItems.isEmpty {
                    playlistCarouselSection(
                        title: section.title,
                        items: sectionItems,
                        showsLoadingIndicator: index == netEaseStore.featuredSections.count - 1
                            && netEaseStore.isClassifyingFeaturedPlaylists,
                        destination: .featuredSection(id: section.id, title: section.title)
                    )
                }
            }
        }
    }

    private func playlistCarouselSection(
        title: String,
        items: [MusicServiceItem],
        showsLoadingIndicator: Bool,
        destination: HomePlaylistSectionDestination?
    ) -> some View {
        VStack(alignment: .leading, spacing: itemSpacing) {
            HStack(spacing: 10) {
                Text(title)
                    .appTextStyle(.sectionTitle)
                    .foregroundStyle(.primary)

                if showsLoadingIndicator {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer(minLength: 12)

                if let destination {
                    Button {
                        onOpenSection(destination)
                    } label: {
                        HStack(spacing: 4) {
                            Text("查看全部")
								.font(.body.weight(.semibold))
                            Image(systemName: "chevron.right")
								.font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看全部\(title)")
                }
            }

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: itemSpacing) {
                    ForEach(items) { item in
                        let resolvedItem = netEaseStore.resolvedItem(item)
                        MediaItemCardView(
                            item: resolvedItem,
                            onOpen: onOpenItem,
                            onPlay: onPlayItem,
                            onEnqueue: onEnqueueItem,
                            onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                            isPinned: netEaseStore.isPinned(resolvedItem),
                            onTogglePin: { netEaseStore.togglePinned($0) },
                            onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: resolvedItem) != nil ? onDeletePlaylistItem : nil
                        )
                        .frame(width: carouselCardWidth)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

#if DEBUG
#Preview("首页推荐") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    let featuredItems: [MusicServiceItem] = [
        MusicServiceItem(
            id: "preview-home-f1",
            title: "清晨咖啡馆轻音乐",
            subtitle: "温柔爵士与原声吉他",
            artworkURL: nil,
            itemType: "playlist",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-home-f2",
            title: "夜晚城市漫步指南",
            subtitle: "电子与梦幻流行精选",
            artworkURL: nil,
            itemType: "playlist",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-home-f3",
            title: "工作专注纯音乐",
            subtitle: "钢琴与环境音陪伴",
            artworkURL: nil,
            itemType: "playlist",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    ]
    netEaseStore.homeContent = MusicServiceHomeContent(
        personalRecommendations: [
            MusicServiceItem(
                id: "preview-home-daily",
                title: "每日歌曲推荐",
                subtitle: "根据你的听歌口味生成",
                artworkURL: nil,
                itemType: "playlist",
                isContainer: true,
                canPlay: true,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            ),
            MusicServiceItem(
                id: "preview-home-fm",
                title: "私人FM",
                subtitle: "无限漫游电台",
                artworkURL: nil,
                itemType: "stream",
                isContainer: false,
                canPlay: true,
                canEnumerate: false,
                durationSeconds: 0,
                mimeType: ""
            )
        ],
        featuredRecommendations: featuredItems
    )
    netEaseStore.featuredSections = [
        FeaturedPlaylistSection(
            title: "松弛氛围与专注时刻",
            itemIDs: featuredItems.map(\.id)
        )
    ]

    return HomeView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        onOpenItem: { _ in },
        onPlayItem: { _ in },
        onOpenSection: { _ in }
    )
    #if os(macOS)
    .frame(width: 820, height: 640)
    #endif
}
#endif
