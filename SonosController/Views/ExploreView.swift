import SwiftUI

struct ExploreView: View {
    @Bindable var playerStore: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @AppStorage(AppStorageKey.exploreSectionDisplayMode)
    private var displayMode: MediaSectionDisplayMode = .grid

    private var sections: [MediaGridSection] {
        netEaseStore.exploreContent.sections.compactMap { section in
            guard !netEaseStore.isExploreSectionHidden(id: section.id) else {
                return nil
            }
            let visibleItems = section.items.filter { !netEaseStore.isExploreItemHidden(id: $0.id) }
            guard !visibleItems.isEmpty else {
                return nil
            }
            return MediaGridSection(
                id: section.id,
                title: section.title,
                items: visibleItems
            )
        }
    }

    private var isAllContentHiddenByUser: Bool {
        !netEaseStore.exploreContent.isEmpty && sections.isEmpty && netEaseStore.hasHiddenExploreContent
    }

    var body: some View {
        MediaSectionGridView(
            playerStore: playerStore,
            netEaseStore: netEaseStore,
            sections: sections,
            displayMode: $displayMode,
            loadPhase: netEaseStore.exploreLoadPhase,
            unauthorizedDescription: String(localized: "登录后即可浏览播客、电台、排行榜与分类内容，并推送到 Sonos 音箱播放。"),
            loadingTitle: String(localized: "正在加载发现内容…"),
            emptyTitle: isAllContentHiddenByUser
                ? String(localized: "已隐藏全部发现内容")
                : String(localized: "暂无发现内容"),
            emptySystemImage: isAllContentHiddenByUser ? "eye.slash" : "safari",
            emptyDescription: isAllContentHiddenByUser
                ? String(localized: "你可以恢复已隐藏的分组或项目。")
                : String(localized: "未能从网易云音乐获取到播客、电台、排行榜或分类内容。"),
            onLoadIfNeeded: { speaker in
                await netEaseStore.loadExploreIfNeeded(using: speaker)
            },
            onRefresh: { speaker in
                await netEaseStore.refreshExplore(using: speaker)
            },
            onOpenItem: onOpenItem,
            onPlayItem: onPlayItem,
            onEnqueueItem: onEnqueueItem,
            onUnlikeItem: onUnlikeItem,
            onDeletePlaylistItem: onDeletePlaylistItem,
            onHideItem: { item, section in
                withAnimation(.easeInOut(duration: 0.2)) {
                    netEaseStore.hideExploreItem(item, sectionTitle: section.title)
                }
            },
            onHideSection: { section in
                withAnimation(.easeInOut(duration: 0.2)) {
                    netEaseStore.hideExploreSection(id: section.id, title: section.title)
                }
            },
            emptyActionTitle: isAllContentHiddenByUser ? String(localized: "恢复全部已隐藏内容") : nil,
            onEmptyAction: isAllContentHiddenByUser
                ? {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        netEaseStore.restoreAllHiddenExploreContent()
                    }
                }
                : nil
        )
        .toolbar {
            #if os(iOS)
            if netEaseStore.hasHiddenExploreContent {
                ToolbarItem(placement: .topBarTrailing) {
                    hiddenContentMenu
                }
            }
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
            #else
            if netEaseStore.hasHiddenExploreContent {
                ToolbarItem(placement: .automatic) {
                    hiddenContentMenu
                }
            }
            #endif
        }
    }

    private var hiddenContentMenu: some View {
        Menu {
            if !netEaseStore.hiddenExploreSections.isEmpty {
                Section("已隐藏的分组") {
                    ForEach(netEaseStore.hiddenExploreSections) { entry in
                        Button(entry.title, systemImage: "eye") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                netEaseStore.unhideExploreSection(id: entry.id)
                            }
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
            }

            if !netEaseStore.hiddenExploreItems.isEmpty {
                Section("已隐藏的项目") {
                    ForEach(netEaseStore.hiddenExploreItems) { entry in
                        let label = if let sectionTitle = entry.sectionTitle, !sectionTitle.isEmpty {
                            String(localized: "\(entry.title)（\(sectionTitle)）")
                        } else {
                            entry.title
                        }
                        Button(label, systemImage: "eye") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                netEaseStore.unhideExploreItem(id: entry.id)
                            }
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
            }

            Divider()

            Button("恢复全部", systemImage: "arrow.uturn.backward") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    netEaseStore.restoreAllHiddenExploreContent()
                }
            }
            .labelStyle(.titleAndIcon)
        } label: {
            Label("已隐藏内容", systemImage: "eye.slash")
        }
        #if os(macOS)
        .help("管理并恢复已隐藏的发现分组与项目")
        #endif
    }
}

#if DEBUG
#Preview("发现页") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.exploreContent = MusicServiceExploreContent(
        sections: [
            MusicServiceExploreSection(
                id: "charts",
                title: "排行榜",
                kind: .charts,
                items: [
                    MusicServiceItem(
                        id: "preview-chart-1",
                        title: "飙升榜",
                        subtitle: "每天更新",
                        artworkURL: nil,
                        itemType: "playlist",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: true,
                        durationSeconds: 0,
                        mimeType: ""
                    ),
                    MusicServiceItem(
                        id: "preview-chart-2",
                        title: "新歌榜",
                        subtitle: "热门新作精选",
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
            MusicServiceExploreSection(
                id: "radio",
                title: "电台",
                kind: .radio,
                items: [
                    MusicServiceItem(
                        id: "preview-radio-1",
                        title: "城市深夜电台",
                        subtitle: "治愈系晚安节目",
                        artworkURL: nil,
                        itemType: "program",
                        isContainer: true,
                        canPlay: true,
                        canEnumerate: false,
                        durationSeconds: 0,
                        mimeType: ""
                    )
                ]
            )
        ]
    )

    return ExploreView(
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
