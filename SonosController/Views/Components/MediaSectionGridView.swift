import SwiftUI

enum MediaSectionDisplayMode: String, CaseIterable {
    case grid
    case list
}

/// 可复用的工具栏视图模式切换控件（iOS 为玻璃胶囊切换器，macOS 为原生分段选择器）。
struct MediaDisplayModeSwitch: View {
    @Binding var displayMode: MediaSectionDisplayMode

    #if os(iOS)
    @Namespace private var displayModeSelectionNamespace
    #endif

    var body: some View {
        #if os(iOS)
        HStack(spacing: 4) {
            iOSDisplayModeButton(
                mode: .grid,
                title: String(localized: "网格视图"),
                systemImage: "square.grid.2x2"
            )
            iOSDisplayModeButton(
                mode: .list,
                title: String(localized: "列表视图"),
                systemImage: "list.bullet"
            )
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
        #else
        Picker("视图模式", selection: $displayMode) {
            Label("网格", systemImage: "square.grid.2x2")
                .tag(MediaSectionDisplayMode.grid)
            Label("列表", systemImage: "list.bullet")
                .tag(MediaSectionDisplayMode.list)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help(displayMode == .grid ? String(localized: "视图模式：网格") : String(localized: "视图模式：列表"))
        .accessibilityLabel("切换网格或列表视图")
        #endif
    }

    #if os(iOS)
    private func iOSDisplayModeButton(
        mode: MediaSectionDisplayMode,
        title: String,
        systemImage: String
    ) -> some View {
        let isSelected = displayMode == mode

        return Button {
            guard displayMode != mode else { return }
            withAnimation(.snappy(duration: 0.24)) {
                displayMode = mode
            }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(width: 36, height: 36)
                .background {
                    if isSelected {
                        Circle()
                            .fill(.primary.opacity(0.12))
                            .matchedGeometryEffect(
                                id: "activeDisplayMode",
                                in: displayModeSelectionNamespace
                            )
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    #endif
}

/// 可复用的分组媒体页面容器，统一承载音乐库（Library）与发现（Explore）页面的网格/列表布局、样式与状态视图。
struct MediaSectionGridView: View {
    @Bindable var playerStore: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let sections: [MediaGridSection]
    @Binding var displayMode: MediaSectionDisplayMode
    let loadPhase: ContentLoadPhase
    let unauthorizedDescription: String
    let loadingTitle: String
    let emptyTitle: String
    let emptySystemImage: String
    let emptyDescription: String
    let onLoadIfNeeded: (SonosSpeaker) async -> Void
    let onRefresh: (SonosSpeaker) async -> Void
    let onOpenItem: (MusicServiceItem) -> Void
    let onPlayItem: (MusicServiceItem) -> Void
    var onEnqueueItem: ((MusicServiceItem) -> Void)? = nil
    var onUnlikeItem: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylistItem: ((MusicServiceItem) -> Void)? = nil
    var onHideItem: ((MusicServiceItem, MediaGridSection) -> Void)? = nil
    var onHideSection: ((MediaGridSection) -> Void)? = nil
    var emptyActionTitle: String? = nil
    var onEmptyAction: (() -> Void)? = nil

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var availableContentWidth: CGFloat = 0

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
        isCompactWidth ? 28 : 40
    }

    private var itemSpacing: CGFloat {
        isCompactWidth ? 16 : 24
    }

    private var mediaGridColumns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: isCompactWidth ? 148 : 200, maximum: 240),
                spacing: itemSpacing,
                alignment: .top
            )
        ]
    }

    private var artistGridColumns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: isCompactWidth ? 112 : 140, maximum: 160),
                spacing: itemSpacing,
                alignment: .top
            )
        ]
    }

    private var isEmpty: Bool {
        sections.allSatisfy { $0.items.isEmpty }
    }

    private var showsSkeleton: Bool {
        isEmpty && loadPhase.showsSkeletonWhenEmpty
    }

    var body: some View {
        NetEaseAuthGateView(
            playerStore: playerStore,
            netEaseStore: netEaseStore,
            unauthorizedDescription: loadPhase.errorMessage ?? unauthorizedDescription
        ) { speaker in
            authorizedContent(using: speaker)
        }
    }

    private func authorizedContent(using speaker: SonosSpeaker) -> some View {
        ZStack {
            if showsSkeleton {
                ScrollView {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        ForEach(MediaGridSection.skeletonSections) { section in
                            if displayMode == .grid {
                                gridSectionView(section, isSkeleton: true)
                            } else {
                                listSectionView(section, isSkeleton: true)
                            }
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDisabled(true)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .skeletonLoading(accessibilityLabel: loadingTitle)
            } else if isEmpty {
                EmptyStateView(
                    emptyTitle,
                    systemImage: emptySystemImage,
                    description: loadPhase.errorMessage ?? emptyDescription
                ) {
                    if let emptyActionTitle, let onEmptyAction {
                        Button(emptyActionTitle) {
                            onEmptyAction()
                        }
                    } else {
                        Button("重新加载") {
                            Task {
                                await onRefresh(speaker)
                            }
                        }
                    }
                }
            } else if displayMode == .grid {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: itemSpacing) {
                        if let errorMessage = loadPhase.errorMessage {
                            Text(errorMessage)
                                .font(.callout)
                                .foregroundStyle(.red)
                                .padding(.bottom, max(0, sectionSpacing - itemSpacing))
                        }

                        let nonEmptySections = sections.filter { !$0.items.isEmpty }
                        ForEach(Array(nonEmptySections.enumerated()), id: \.element.id) { index, section in
                            let columns = gridColumnCount(isArtistGrid: section.isArtistGrid)
                            let rows = chunkedRows(from: section.items, sectionID: section.id, columns: columns)
                            Section {
                                ForEach(rows) { row in
                                    HStack(alignment: .top, spacing: itemSpacing) {
                                        ForEach(row.items) { item in
                                            let resolvedItem = netEaseStore.resolvedItem(item)
                                            MediaItemCardView(
                                                item: resolvedItem,
                                                onOpen: onOpenItem,
                                                onPlay: onPlayItem,
                                                onEnqueue: onEnqueueItem,
                                                onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                                                isPinned: netEaseStore.isPinned(resolvedItem),
                                                onTogglePin: { netEaseStore.togglePinned($0) },
                                                onHide: onHideItem.map { handler in
                                                    { hiddenItem in
                                                        handler(hiddenItem, section)
                                                    }
                                                },
                                                onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: resolvedItem) != nil ? onDeletePlaylistItem : nil
                                            )
                                            .frame(maxWidth: .infinity, alignment: .top)
                                        }

                                        if row.items.count < columns {
                                            ForEach(0 ..< (columns - row.items.count), id: \.self) { _ in
                                                Color.clear
                                                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 0)
                                            }
                                        }
                                    }
                                }
                            } header: {
                                sectionHeader(section)
                                    .padding(.top, index == 0 ? 0 : max(0, sectionSpacing - itemSpacing))
                            }
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { _, newWidth in
                    let contentWidth = max(0, newWidth - contentPadding * 2)
                    if abs(availableContentWidth - contentWidth) > 0.5 {
                        availableContentWidth = contentWidth
                    }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .refreshable {
                    await onRefresh(speaker)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if let errorMessage = loadPhase.errorMessage {
                            Text(errorMessage)
                                .font(.callout)
                                .foregroundStyle(.red)
                                .padding(.bottom, sectionSpacing - 4)
                        }

                        let nonEmptySections = sections.filter { !$0.items.isEmpty }
                        ForEach(Array(nonEmptySections.enumerated()), id: \.element.id) { index, section in
                            Section {
                                ForEach(section.items) { item in
                                    let resolvedItem = netEaseStore.resolvedItem(item)
                                    MediaItemRowView(
                                        item: resolvedItem,
                                        onOpen: onOpenItem,
                                        onPlay: onPlayItem,
                                        onEnqueue: onEnqueueItem,
                                        onUnlike: netEaseStore.collectedSectionKind(for: resolvedItem) != nil ? onUnlikeItem : nil,
                                        isPinned: netEaseStore.isPinned(resolvedItem),
                                        onTogglePin: { netEaseStore.togglePinned($0) },
                                        onHide: onHideItem.map { handler in
                                            { hiddenItem in
                                                handler(hiddenItem, section)
                                            }
                                        },
                                        onDeletePlaylist: netEaseStore.deletableCreatedPlaylist(for: resolvedItem) != nil ? onDeletePlaylistItem : nil
                                    )
                                }
                            } header: {
                                sectionHeader(section)
                                    .padding(.top, index == 0 ? 0 : sectionSpacing - 4)
                                    .padding(.bottom, itemSpacing - 4)
                            }
                        }
                    }
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .refreshable {
                    await onRefresh(speaker)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(speaker.id)-\(speaker.host)") {
            await onLoadIfNeeded(speaker)
        }
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                MediaDisplayModeSwitch(displayMode: $displayMode)
            }
        }
        #endif
    }

    private struct MediaGridRow: Identifiable {
        let id: String
        let items: [MusicServiceItem]
    }

    private func gridColumnCount(isArtistGrid: Bool) -> Int {
        let minimumWidth: CGFloat = isArtistGrid
            ? (isCompactWidth ? 112 : 140)
            : (isCompactWidth ? 148 : 200)
        let fallbackWidth: CGFloat = isCompactWidth ? 360 : 760
        let width = availableContentWidth > 0 ? availableContentWidth : fallbackWidth
        return max(1, Int(floor((width + itemSpacing) / (minimumWidth + itemSpacing))))
    }

    private func chunkedRows(
        from items: [MusicServiceItem],
        sectionID: String,
        columns: Int
    ) -> [MediaGridRow] {
        guard columns > 0, !items.isEmpty else { return [] }
        var rows: [MediaGridRow] = []
        rows.reserveCapacity((items.count + columns - 1) / columns)
        var startIndex = 0
        while startIndex < items.count {
            let endIndex = min(startIndex + columns, items.count)
            let slice = Array(items[startIndex ..< endIndex])
            let rowID = "\(sectionID)-\(slice.first?.id ?? "\(startIndex)")"
            rows.append(MediaGridRow(id: rowID, items: slice))
            startIndex = endIndex
        }
        return rows
    }

    private func sectionHeader(_ section: MediaGridSection, isSkeleton: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(section.title)
                .appTextStyle(.sectionTitle)
                .foregroundStyle(.primary)

            if !isSkeleton, let onHideSection {
                Spacer(minLength: 8)
                Menu {
                    Button {
                        onHideSection(section)
                    } label: {
                        Label(String(localized: "隐藏此分组"), systemImage: "eye.slash")
                    }
                    .labelStyle(.titleAndIcon)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        #if os(macOS)
                        .foregroundStyle(Color.secondary)
                        #endif
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.button)
                #if os(macOS)
                .buttonStyle(.bordered)
                #else
                .buttonStyle(.glass)
                #endif
                .buttonBorderShape(.circle)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "更多操作"))
                .accessibilityLabel(String(localized: "分组「\(section.title)」的更多操作"))
            }
        }
        .contextMenu {
            if !isSkeleton, let onHideSection {
                Button {
                    onHideSection(section)
                } label: {
                    Label(String(localized: "隐藏此分组"), systemImage: "eye.slash")
                }
                .labelStyle(.titleAndIcon)
            }
        }
    }

    private func gridSectionView(_ section: MediaGridSection, isSkeleton: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: itemSpacing) {
            sectionHeader(section, isSkeleton: isSkeleton)

            LazyVGrid(
                columns: section.isArtistGrid ? artistGridColumns : mediaGridColumns,
                spacing: itemSpacing
            ) {
                ForEach(section.items) { item in
                    MediaItemCardView(
                        item: item,
                        onOpen: onOpenItem,
                        onPlay: onPlayItem,
                        onEnqueue: !isSkeleton ? onEnqueueItem : nil,
                        onUnlike: (!isSkeleton && netEaseStore.collectedSectionKind(for: item) != nil) ? onUnlikeItem : nil,
                        isPinned: netEaseStore.isPinned(item),
                        onTogglePin: { netEaseStore.togglePinned($0) },
                        onHide: (!isSkeleton ? onHideItem : nil).map { handler in
                            { hiddenItem in
                                handler(hiddenItem, section)
                            }
                        },
                        onDeletePlaylist: (!isSkeleton && netEaseStore.deletableCreatedPlaylist(for: item) != nil) ? onDeletePlaylistItem : nil
                    )
                }
            }
        }
    }

    private func listSectionView(_ section: MediaGridSection, isSkeleton: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: itemSpacing) {
            sectionHeader(section, isSkeleton: isSkeleton)

            LazyVStack(spacing: 4) {
                ForEach(section.items) { item in
                    MediaItemRowView(
                        item: item,
                        onOpen: onOpenItem,
                        onPlay: onPlayItem,
                        onEnqueue: !isSkeleton ? onEnqueueItem : nil,
                        onUnlike: (!isSkeleton && netEaseStore.collectedSectionKind(for: item) != nil) ? onUnlikeItem : nil,
                        isPinned: netEaseStore.isPinned(item),
                        onTogglePin: { netEaseStore.togglePinned($0) },
                        onHide: (!isSkeleton ? onHideItem : nil).map { handler in
                            { hiddenItem in
                                handler(hiddenItem, section)
                            }
                        },
                        onDeletePlaylist: (!isSkeleton && netEaseStore.deletableCreatedPlaylist(for: item) != nil) ? onDeletePlaylistItem : nil
                    )
                }
            }
        }
    }
}

#if DEBUG
#Preview("分组媒体网格") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true

    let sections: [MediaGridSection] = [
        MediaGridSection(
            id: "preview-playlists",
            title: "我创建的歌单",
            items: [
                MusicServiceItem(
                    id: "preview-grid-1",
                    title: "午后爵士咖啡",
                    subtitle: "32 首歌曲",
                    artworkURL: nil,
                    itemType: "playlist",
                    isContainer: true,
                    canPlay: true,
                    canEnumerate: true,
                    durationSeconds: 0,
                    mimeType: ""
                ),
                MusicServiceItem(
                    id: "preview-grid-2",
                    title: "深夜专注白噪音",
                    subtitle: "18 首歌曲",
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
        MediaGridSection(
            id: "preview-artists",
            title: "我喜爱的艺人",
            items: [
                MusicServiceItem(
                    id: "preview-artist-1",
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
            ],
            isArtistGrid: true
        )
    ]

    return MediaSectionGridView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        sections: sections,
        displayMode: .constant(.grid),
        loadPhase: .loaded,
        unauthorizedDescription: "登录后即可浏览媒体内容。",
        loadingTitle: "正在加载…",
        emptyTitle: "暂无内容",
        emptySystemImage: "music.note.square.stack",
        emptyDescription: "当前没有可展示的内容。",
        onLoadIfNeeded: { _ in },
        onRefresh: { _ in },
        onOpenItem: { _ in },
        onPlayItem: { _ in }
    )
    #if os(macOS)
    .frame(width: 760, height: 560)
    #endif
}
#endif
