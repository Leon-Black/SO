import SwiftUI

/// 首页推荐分区的二级页面，支持在网格平铺与列表视图之间切换并记住用户偏好。
struct HomePlaylistSectionView: View {
    let destination: HomePlaylistSectionDestination
    @Bindable var netEaseStore: NetEaseMusicStore
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil

    @AppStorage(AppStorageKey.homePlaylistSectionDisplayMode)
    private var displayModeRawValue = MediaSectionDisplayMode.grid.rawValue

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
                .adaptive(minimum: isCompactWidth ? 148 : 200, maximum: 240),
                spacing: itemSpacing,
                alignment: .top
            )
        ]
    }

    private var displayMode: MediaSectionDisplayMode {
        MediaSectionDisplayMode(rawValue: displayModeRawValue) ?? .grid
    }

    private var displayModeBinding: Binding<MediaSectionDisplayMode> {
        Binding(
            get: { displayMode },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.2)) {
                    displayModeRawValue = newValue.rawValue
                }
            }
        )
    }

    private var items: [MusicServiceItem] {
        switch destination {
        case .allFeatured:
            return netEaseStore.homeContent.featuredRecommendations
        case .featuredSection(let id, _):
            if let section = netEaseStore.featuredSections.first(where: { $0.id == id }) {
                return netEaseStore.items(for: section)
            }
            return []
        }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                EmptyStateView(
                    String(localized: "暂无播放列表"),
                    systemImage: "music.note.list",
                    description: String(localized: "当前分组下暂时没有可展示的播放列表。")
                )
            } else {
                ScrollView {
                    Group {
                        switch displayMode {
                        case .grid:
                            LazyVGrid(columns: gridColumns, spacing: itemSpacing) {
                                ForEach(items) { item in
                                    MediaItemCardView(
                                        item: item,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: item) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(item),
                                        onTogglePin: { netEaseStore.togglePinned($0) },
                                        onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: item) != nil ? onDeletePlaylistItem : nil
                                    )
                                }
                            }
                        case .list:
                            LazyVStack(spacing: 4) {
                                ForEach(items) { item in
                                    MediaItemRowView(
                                        item: item,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: item) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(item),
                                        onTogglePin: { netEaseStore.togglePinned($0) },
                                        onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: item) != nil ? onDeletePlaylistItem : nil
                                    )
                                }
                            }
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .navigationTitle(destination.title)
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                MediaDisplayModeSwitch(displayMode: displayModeBinding)
            }
            .sharedBackgroundVisibility(.hidden)
            #else
            ToolbarItem(placement: .automatic) {
                MediaDisplayModeSwitch(displayMode: displayModeBinding)
            }
            #endif
        }
    }
}

#if DEBUG
#Preview("首页推荐分区") {
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.homeContent = MusicServiceHomeContent(
        featuredRecommendations: [
            MusicServiceItem(
                id: "preview-sec-1",
                title: "清晨咖啡馆轻音乐",
                subtitle: "24 首歌曲 · 网易云精选",
                artworkURL: nil,
                itemType: "playlist",
                isContainer: true,
                canPlay: true,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            ),
            MusicServiceItem(
                id: "preview-sec-2",
                title: "雨夜Lo-Fi节拍",
                subtitle: "36 首歌曲 · 专注伴侣",
                artworkURL: nil,
                itemType: "playlist",
                isContainer: true,
                canPlay: true,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            ),
            MusicServiceItem(
                id: "preview-sec-3",
                title: "华语独立民谣精选",
                subtitle: "28 首歌曲",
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

    return NavigationStack {
        HomePlaylistSectionView(
            destination: .allFeatured,
            netEaseStore: netEaseStore,
            onOpenItem: { _ in },
            onPlayItem: { _ in }
        )
    }
    #if os(macOS)
    .frame(width: 760, height: 540)
    #endif
}
#endif
