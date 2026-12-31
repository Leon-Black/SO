#if os(macOS)
import AppKit
#endif
import SwiftUI

struct MainNavigationView: View {
    @Bindable var store: PlayerStore
    var commandRouter: KeyboardCommandRouter
    @State private var netEaseStore: NetEaseMusicStore

    init(
        store: PlayerStore,
        commandRouter: KeyboardCommandRouter = KeyboardCommandRouter(),
        netEaseStore: NetEaseMusicStore = NetEaseMusicStore()
    ) {
        self.store = store
        self.commandRouter = commandRouter
        _netEaseStore = State(initialValue: netEaseStore)
    }

    #if os(macOS)
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var sidebarSelection: SidebarSelection? = .section(.home)
    @State private var navigationPath: [DetailRoute] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var macNowPlaying = MacNowPlayingController()
    @State private var isShowingCommandShortcutHints = false
    @Environment(\.openSettings) private var openSettings
    #else
    @State private var selectedTab: AppTab = .home
    @State private var lastContentTab: AppTab = .home
    @State private var homePath: [HomeNavigationRoute] = []
    @State private var libraryPath: [MusicServiceBreadcrumb] = []
    @State private var explorePath: [MusicServiceBreadcrumb] = []
    @State private var searchPath: [MusicServiceBreadcrumb] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var submittedSearchQuery = ""
    @State private var searchScope: GlobalSearchScope = .library
    @State private var isShowingNowPlaying = false
    @State private var isShowingSettings = false
    @State private var iosActivePanel: NowPlayingView.RightPanel = .none
    @Namespace private var nowPlayingTransition
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var systemColorScheme
    #endif

    @State private var isShowingUnlikeError = false
    @State private var unlikeErrorMessage = ""
    @State private var unlikeErrorNeedsWebLogin = false
    @State private var pendingPlaylistDeletion: PendingPlaylistDeletion?
    @State private var isShowingDeletePlaylistError = false
    @State private var deletePlaylistErrorMessage = ""
    @State private var deletePlaylistErrorNeedsWebLogin = false
    @State private var fallbackToastStore = ToastStore()
    @State private var fallbackSettingsCoordinator = SettingsCoordinator()
    @Environment(ToastStore.self) private var injectedToastStore: ToastStore?
    @Environment(SettingsCoordinator.self) private var injectedSettingsCoordinator: SettingsCoordinator?
    @Environment(\.scenePhase) private var scenePhase

    private var activeToastStore: ToastStore {
        injectedToastStore ?? fallbackToastStore
    }

    private var activeSettingsCoordinator: SettingsCoordinator {
        injectedSettingsCoordinator ?? fallbackSettingsCoordinator
    }

    private var isMainWindowToastActive: Bool {
        #if os(macOS)
        !macNowPlaying.isPresented
        #else
        !isShowingNowPlaying
        #endif
    }

    var body: some View {
        platformNavigationView
            .environment(store)
            .environment(activeToastStore)
            .toastOverlay(toastStore: activeToastStore, isActive: isMainWindowToastActive)
            .onAppear {
                #if os(macOS)
                macNowPlaying.configure(
                    store: store,
                    netEaseStore: netEaseStore,
                    toastStore: activeToastStore,
                    commandRouter: commandRouter,
                    onOpenDestinationItem: openItemOnMac
                )
                #endif
                registerKeyboardCommands()
                syncCommandRouterPanelState()
            }
            .onDisappear {
                #if os(macOS)
                macNowPlaying.teardown()
                #endif
                commandRouter.unregister()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await netEaseStore.pollAuthorizationImmediatelyIfNeeded()
                        await netEaseStore.webAccountStore.pollQRImmediatelyIfNeeded()
                    }
                }
            }
            #if os(macOS)
            .sheet(isPresented: macAccountLoginSheetBinding) {
                NetEaseQRLoginSheet(
                    webAccountStore: netEaseStore.webAccountStore,
                    isPresentedAsSheet: true
                )
            }
            #else
            .sheet(isPresented: $isShowingSettings) {
                SettingsView(
                    store: store,
                    netEaseStore: netEaseStore,
                    coordinator: activeSettingsCoordinator
                )
            }
            .sheet(isPresented: iosAccountSheetBinding) {
                NetEaseQRLoginSheet(
                    webAccountStore: netEaseStore.webAccountStore,
                    isPresentedAsSheet: true
                )
            }
            #endif
            .alert("取消喜爱失败", isPresented: $isShowingUnlikeError) {
                if unlikeErrorNeedsWebLogin {
                    Button("重新扫码登录") {
                        unlikeErrorNeedsWebLogin = false
                        netEaseStore.webAccountStore.isShowingLoginSheet = true
                    }
                }
                Button("确定", role: .cancel) {
                    unlikeErrorNeedsWebLogin = false
                }
            } message: {
                Text(unlikeErrorMessage)
            }
            .alert(
                "删除歌单？",
                isPresented: Binding(
                    get: { pendingPlaylistDeletion != nil },
                    set: { isPresented in
                        if !isPresented {
                            pendingPlaylistDeletion = nil
                        }
                    }
                ),
                presenting: pendingPlaylistDeletion
            ) { target in
                Button("删除", role: .destructive) {
                    pendingPlaylistDeletion = nil
                    confirmDeletePlaylist(target)
                }
                Button("取消", role: .cancel) {
                    pendingPlaylistDeletion = nil
                }
            } message: { target in
                Text("将永久删除歌单「\(target.title)」，此操作无法撤销。")
            }
            .alert("删除歌单失败", isPresented: $isShowingDeletePlaylistError) {
                if deletePlaylistErrorNeedsWebLogin {
                    Button("重新扫码登录") {
                        deletePlaylistErrorNeedsWebLogin = false
                        netEaseStore.webAccountStore.isShowingLoginSheet = true
                    }
                }
                Button("确定", role: .cancel) {
                    deletePlaylistErrorNeedsWebLogin = false
                }
            } message: {
                Text(deletePlaylistErrorMessage)
            }
    }

    private var activeWebAccount: NetEaseWebCredentials? {
        netEaseStore.isAuthorized ? netEaseStore.webAccountStore.account : nil
    }

    private var netEaseAccountAccessibilityLabel: String {
        if let nickname = activeWebAccount?.nickname, !nickname.isEmpty {
            return String(localized: "设置（\(nickname)）")
        }
        return String(localized: "设置")
    }

    #if os(macOS)
    private var macAccountLoginSheetBinding: Binding<Bool> {
        Binding(
            get: { netEaseStore.webAccountStore.isShowingLoginSheet },
            set: { netEaseStore.webAccountStore.isShowingLoginSheet = $0 }
        )
    }

    private var macSidebarAccountTitle: String {
        if let nickname = activeWebAccount?.nickname, !nickname.isEmpty {
            return nickname
        }
        return activeWebAccount != nil
            ? String(localized: "已登录网易云")
            : String(localized: "登录网易云账号")
    }

    private var macSidebarAccountBar: some View {
        let account = activeWebAccount
        return Button {
            activeSettingsCoordinator.selectedTab = .account
            openSettings()
        } label: {
            HStack(spacing: 12) {
                if let avatarURL = account?.avatarURL {
                    ArtworkView(
                        url: avatarURL,
                        cornerRadius: 16,
                        maxPixelSize: 128,
                        isCircular: true,
                        placeholderSymbol: "person.fill"
                    )
                    .id(avatarURL)
                    .frame(width: 32, height: 32)
                } else {
                    Image(
                        systemName: account != nil
                            ? "person.crop.circle.badge.checkmark"
                            : "person.crop.circle"
                    )
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                }

                Text(macSidebarAccountTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.accessoryBar)
        .controlSize(.small)
        .accessibilityLabel(netEaseAccountAccessibilityLabel)
        .help(String(localized: "打开设置"))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
    #else
    private var iosAccountSheetBinding: Binding<Bool> {
        Binding(
            get: { netEaseStore.webAccountStore.isShowingLoginSheet },
            set: { netEaseStore.webAccountStore.isShowingLoginSheet = $0 }
        )
    }

    private var netEaseAccountToolbarButton: some View {
        IOSAccountToolbarButton(netEaseStore: netEaseStore) {
            isShowingSettings = true
        }
    }
    #endif

    #if os(macOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var platformNavigationView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $sidebarSelection) {
                Section {
                    ForEach(SidebarSection.allCases) { section in
                        let selection = SidebarSelection.section(section)
                        Label(section.title, systemImage: section.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .badge(
                                isShowingCommandShortcutHints
                                    ? Text(section.shortcutHint).foregroundStyle(.tertiary)
                                    : nil
                            )
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    handleMacSidebarItemTap(selection)
                                }
                            )
                            .tag(selection)
                    }
                }

                if !netEaseStore.pinnedPlaylists.isEmpty {
                    Section("已固定") {
                        ForEach(netEaseStore.pinnedPlaylists) { playlist in
                            let selection = SidebarSelection.pinnedPlaylist(playlist.id)
                            Label {
                                Text(playlist.title)
                                    .lineLimit(1)
                            } icon: {
                                ArtworkView(
                                    url: playlist.artworkURL,
                                    cornerRadius: 4,
                                    maxPixelSize: 80,
                                    placeholderSymbol: "music.note.list"
                                )
                                .id(playlist.artworkURL)
                                .frame(width: 20, height: 20)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    handleMacSidebarItemTap(selection)
                                }
                            )
                            .tag(selection)
                            .contextMenu {
                                let unpinDescriptor = MediaAction.togglePinToSidebar(isPinned: true)
                                Button(unpinDescriptor.title, systemImage: unpinDescriptor.systemImage) {
                                    netEaseStore.unpinPlaylist(id: playlist.id)
                                }
                                .labelStyle(.titleAndIcon)

                                if netEaseStore.deletableCreatedPlaylist(for: playlist) != nil {
                                    Divider()
                                    let deleteDescriptor = MediaAction.deletePlaylist
                                    Button(
                                        deleteDescriptor.title,
                                        systemImage: deleteDescriptor.systemImage,
                                        role: .destructive
                                    ) {
                                        pendingPlaylistDeletion = .pinnedFolder(playlist)
                                    }
                                    .labelStyle(.titleAndIcon)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaBar(edge: .bottom) {
                macSidebarAccountBar
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 280)
        } detail: {
            NavigationStack(path: $navigationPath) {
                macRootSectionView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaBar(edge: .bottom) {
                        macMiniPlayerBar
                    }
                    .navigationDestination(for: DetailRoute.self) { route in
                        macDestinationView(for: route)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .safeAreaBar(edge: .bottom) {
                                macMiniPlayerBar
                            }
                    }
            }
            .frame(minWidth: 808)
            .navigationSplitViewColumnWidth(min: 808, ideal: 840)
        }
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: .toolbar,
            prompt: macSearchPrompt
        )
        .searchSuggestions {
            if shouldShowMacCloudSearchSuggestion {
                let query = trimmedMacSearchText
                Button {
                    submitMacCloudSearch(query: query)
                } label: {
                    Label("在网易云音乐中搜索「\(query)」", systemImage: "magnifyingglass")
                }
                .buttonStyle(.plain)
            }
        }
        .onSubmit(of: .search) {
            submitMacSearch()
        }
        .onChange(of: sidebarSelection) {
            resetMacDetailToRoot()
        }
        .onChange(of: netEaseStore.pinnedPlaylists) { oldValue, newValue in
            if case .pinnedPlaylist(let selectedID) = sidebarSelection,
               !newValue.contains(where: { $0.id == selectedID }) {
                if let previous = oldValue.first(where: { $0.id == selectedID }),
                   let migrated = newValue.first(where: { NetEaseMusicStore.matchesPinnedEntry(previous, $0) }) {
                    sidebarSelection = .pinnedPlaylist(migrated.id)
                } else {
                    sidebarSelection = .section(.home)
                }
            }
        }
        .onChange(of: searchText) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty, case .search = navigationPath.last {
                netEaseStore.clearSearch()
                navigationPath.removeLast()
            } else if !trimmed.isEmpty, case .search(let currentQuery, .library) = navigationPath.last, currentQuery != trimmed {
                navigationPath[navigationPath.count - 1] = .search(query: trimmed, scope: .library)
            }
        }
        .task(id: macPinnedSyncTaskKey) {
            guard netEaseStore.isAuthorized,
                  !netEaseStore.pinnedPlaylists.isEmpty,
                  let speaker = store.selectedSpeaker else {
                return
            }
            await netEaseStore.loadLibraryIfNeeded(using: speaker)
        }
        .background {
            MacNowPlayingWindowHost(controller: macNowPlaying)
        }
        .background {
            MacKeyboardShortcutMonitor(
                canTogglePlayPause: { store.canTogglePlayPause },
                onTogglePlayPause: { store.togglePlayPause() },
                isShowingNowPlaying: { macNowPlaying.isPresented },
                onDismissNowPlaying: { macNowPlaying.close() },
                onCommandKeyHintVisibilityChanged: { visible in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                        isShowingCommandShortcutHints = visible
                    }
                }
            )
        }
        .onChange(of: columnVisibility) {
            syncCommandRouterPanelState()
        }
    }

    private var macPinnedSyncTaskKey: String {
        let speakerID = store.selectedSpeaker?.id ?? "none"
        let hasPinned = !netEaseStore.pinnedPlaylists.isEmpty
        return "\(speakerID)-\(netEaseStore.isAuthorized)-\(hasPinned)"
    }

    private func handleMacSidebarItemTap(_ selection: SidebarSelection) {
        guard sidebarSelection == selection else { return }
        resetMacDetailToRoot()
    }

    private func resetMacDetailToRoot() {
        if !navigationPath.isEmpty {
            navigationPath.removeAll()
        }
        if !searchText.isEmpty {
            searchText = ""
        }
        if isSearchPresented {
            isSearchPresented = false
        }
        netEaseStore.clearSearch()
    }

    private var macMiniPlayerBar: some View {
        MacMiniPlayerBarView(store: store, onOpenNowPlaying: { macNowPlaying.open() })
    }

    private var trimmedMacSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeMacFolder: MusicServiceBreadcrumb? {
        if let lastRoute = navigationPath.last {
            if case .folder(let folder) = lastRoute {
                return folder
            }
            return nil
        }
        if case .pinnedPlaylist(let playlistID) = sidebarSelection {
            return netEaseStore.pinnedPlaylists.first(where: { $0.id == playlistID })
        }
        return nil
    }

    private var macSearchPrompt: String {
        if let folder = activeMacFolder {
            if !folder.title.isEmpty {
                return String(localized: "在「\(folder.title)」中查找")
            }
            return String(localized: "在当前歌单中查找")
        }
        return String(localized: "搜索资料库中的歌单、专辑与单曲")
    }

    private var shouldShowMacCloudSearchSuggestion: Bool {
        let query = trimmedMacSearchText
        guard !query.isEmpty else { return false }
        if case .search(let currentQuery, .cloud) = navigationPath.last, currentQuery == query {
            return false
        }
        return true
    }

    @ViewBuilder
    private var macRootSectionView: some View {
        switch sidebarSelection ?? .section(.home) {
        case .section(.home):
            HomeView(
                playerStore: store,
                netEaseStore: netEaseStore,
                onOpenItem: openItemOnMac,
                onPlayItem: playItem,
                onEnqueueItem: enqueueItemInBackground,
                onUnlikeItem: unlikeLibraryItem,
                onDeletePlaylistItem: requestDeletePlaylist,
                onOpenSection: openHomeSectionOnMac
            )
            .navigationTitle(SidebarSection.home.title)
        case .section(.library):
            LibraryView(
                playerStore: store,
                netEaseStore: netEaseStore,
                onOpenItem: openItemOnMac,
                onPlayItem: playItem,
                onEnqueueItem: enqueueItemInBackground,
                onUnlikeItem: unlikeLibraryItem,
                onDeletePlaylistItem: requestDeletePlaylist
            )
            .navigationTitle(SidebarSection.library.title)
        case .section(.explore):
            ExploreView(
                playerStore: store,
                netEaseStore: netEaseStore,
                onOpenItem: openItemOnMac,
                onPlayItem: playItem,
                onEnqueueItem: enqueueItemInBackground,
                onUnlikeItem: unlikeLibraryItem,
                onDeletePlaylistItem: requestDeletePlaylist
            )
            .navigationTitle(SidebarSection.explore.title)
        case .pinnedPlaylist(let playlistID):
            if let playlist = netEaseStore.pinnedPlaylists.first(where: { $0.id == playlistID }) {
                NetEaseFolderDetailView(
                    folder: playlist,
                    netEaseStore: netEaseStore,
                    speaker: store.selectedSpeaker,
                    externalSearchText: searchText,
                    onSearchInCloud: { query in
                        submitMacCloudSearch(query: query)
                    },
                    onOpenItem: openItemOnMac,
                    onPlayItem: playItem,
                    onPlayNextItem: playNextItem,
                    onEnqueueItem: enqueueItem,
                    onPlayItems: playItems,
                    onEnqueueItems: enqueueItems,
                    onUnlikeItem: unlikeLibraryItem,
                    onDeletePlaylistItem: requestDeletePlaylist
                )
                .id(playlist.id)
            } else {
                HomeView(
                    playerStore: store,
                    netEaseStore: netEaseStore,
                    onOpenItem: openItemOnMac,
                    onPlayItem: playItem,
                    onEnqueueItem: enqueueItemInBackground,
                    onUnlikeItem: unlikeLibraryItem,
                    onDeletePlaylistItem: requestDeletePlaylist,
                    onOpenSection: openHomeSectionOnMac
                )
                .navigationTitle(SidebarSection.home.title)
            }
        }
    }

    @ViewBuilder
    private func macDestinationView(for route: DetailRoute) -> some View {
        switch route {
        case .homeSection(let destination):
            HomePlaylistSectionView(
                destination: destination,
                netEaseStore: netEaseStore,
                onOpenItem: openItemOnMac,
                onPlayItem: playItem,
                onEnqueueItem: enqueueItemInBackground,
                onUnlikeItem: unlikeLibraryItem,
                onDeletePlaylistItem: requestDeletePlaylist
            )
        case .folder(let folder):
            NetEaseFolderDetailView(
                folder: folder,
                netEaseStore: netEaseStore,
                speaker: store.selectedSpeaker,
                externalSearchText: searchText,
                onSearchInCloud: { query in
                    submitMacCloudSearch(query: query)
                },
                onOpenItem: openItemOnMac,
                onPlayItem: playItem,
                onPlayNextItem: playNextItem,
                onEnqueueItem: enqueueItem,
                onPlayItems: playItems,
                onEnqueueItems: enqueueItems,
                onUnlikeItem: unlikeLibraryItem,
                onDeletePlaylistItem: requestDeletePlaylist
            )
        case .search(let query, let scope):
            switch scope {
            case .library, .currentPlaylist:
                LocalSearchResultsView(
                    scope: .library,
                    query: query,
                    activeFolder: nil,
                    netEaseStore: netEaseStore,
                    speaker: store.selectedSpeaker,
                    onOpenItem: openItemOnMac,
                    onPlayItem: playItem,
                    onPlayNextItem: { item in
                        Task {
                            await playNextItem(item)
                        }
                    },
                    onEnqueueItem: enqueueItemInBackground,
                    onUnlikeItem: unlikeLibraryItem,
                    onDeletePlaylistItem: requestDeletePlaylist,
                    onSwitchToCloud: {
                        submitMacCloudSearch(query: query)
                    }
                )
                .navigationTitle(String(localized: "搜索资料库"))
            case .cloud:
                MusicSearchResultsView(
                    query: query,
                    netEaseStore: netEaseStore,
                    speaker: store.selectedSpeaker,
                    onOpenItem: openItemOnMac,
                    onPlayItem: playItem,
                    onPlayNextItem: { item in
                        Task {
                            await playNextItem(item)
                        }
                    },
                    onEnqueueItem: enqueueItemInBackground,
                    onUnlikeItem: unlikeLibraryItem,
                    onDeletePlaylistItem: requestDeletePlaylist
                )
                .navigationTitle(String(localized: "搜索云端"))
            }
        }
    }

    private func submitMacSearch() {
        let trimmed = trimmedMacSearchText
        guard !trimmed.isEmpty else { return }
        if case .search(_, .cloud) = navigationPath.last {
            navigationPath[navigationPath.count - 1] = .search(query: trimmed, scope: .cloud)
            return
        }
        if activeMacFolder != nil {
            return
        }
        if case .search = navigationPath.last {
            navigationPath[navigationPath.count - 1] = .search(query: trimmed, scope: .library)
        } else {
            navigationPath.append(.search(query: trimmed, scope: .library))
        }
    }

    private func submitMacCloudSearch(query: String? = nil) {
        let trimmed = (query ?? searchText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if case .search = navigationPath.last {
            navigationPath[navigationPath.count - 1] = .search(query: trimmed, scope: .cloud)
        } else {
            navigationPath.append(.search(query: trimmed, scope: .cloud))
        }
    }

    private func openItemOnMac(_ item: MusicServiceItem) {
        guard item.isBrowsable else { return }
        navigationPath.append(.folder(MusicServiceBreadcrumb(item: item)))
        if !searchText.isEmpty {
            searchText = ""
        }
    }

    private func openHomeSectionOnMac(_ destination: HomePlaylistSectionDestination) {
        navigationPath.append(.homeSection(destination))
        if !searchText.isEmpty {
            searchText = ""
        }
    }
    #else
    private var platformNavigationView: some View {
        TabView(selection: $selectedTab) {
            Tab(SidebarSection.home.title, systemImage: SidebarSection.home.systemImage, value: .home) {
                NavigationStack(path: $homePath) {
                    HomeView(
                        playerStore: store,
                        netEaseStore: netEaseStore,
                        onOpenItem: { item in
                            guard item.isBrowsable else { return }
                            homePath.append(.folder(MusicServiceBreadcrumb(item: item)))
                        },
                        onPlayItem: playItem,
                        onEnqueueItem: enqueueItemInBackground,
                        onUnlikeItem: unlikeLibraryItem,
                        onDeletePlaylistItem: requestDeletePlaylist,
                        onOpenSection: { destination in
                            homePath.append(.section(destination))
                        }
                    )
                    .navigationTitle(SidebarSection.home.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            netEaseAccountToolbarButton
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                    .navigationDestination(for: HomeNavigationRoute.self) { route in
                        switch route {
                        case .folder(let folder):
                            NetEaseFolderDetailView(
                                folder: folder,
                                netEaseStore: netEaseStore,
                                speaker: store.selectedSpeaker,
                                onOpenItem: { item in
                                    guard item.isBrowsable else { return }
                                    homePath.append(.folder(MusicServiceBreadcrumb(item: item)))
                                },
                                onPlayItem: playItem,
                                onPlayNextItem: playNextItem,
                                onEnqueueItem: enqueueItem,
                                onPlayItems: playItems,
                                onEnqueueItems: enqueueItems,
                                onUnlikeItem: unlikeLibraryItem,
                                onDeletePlaylistItem: requestDeletePlaylist
                            )
                        case .section(let destination):
                            HomePlaylistSectionView(
                                destination: destination,
                                netEaseStore: netEaseStore,
                                onOpenItem: { item in
                                    guard item.isBrowsable else { return }
                                    homePath.append(.folder(MusicServiceBreadcrumb(item: item)))
                                },
                                onPlayItem: playItem,
                                onEnqueueItem: enqueueItemInBackground,
                                onUnlikeItem: unlikeLibraryItem,
                                onDeletePlaylistItem: requestDeletePlaylist
                            )
                        }
                    }
                }
            }

            Tab(SidebarSection.library.title, systemImage: SidebarSection.library.systemImage, value: .library) {
                NavigationStack(path: $libraryPath) {
                    LibraryView(
                        playerStore: store,
                        netEaseStore: netEaseStore,
                        onOpenItem: { item in
                            guard item.isBrowsable else { return }
                            libraryPath.append(MusicServiceBreadcrumb(item: item))
                        },
                        onPlayItem: playItem,
                        onEnqueueItem: enqueueItemInBackground,
                        onUnlikeItem: unlikeLibraryItem,
                        onDeletePlaylistItem: requestDeletePlaylist,
                        onOpenSettings: { isShowingSettings = true }
                    )
                    .navigationTitle(SidebarSection.library.title)
                    .navigationDestination(for: MusicServiceBreadcrumb.self) { folder in
                        NetEaseFolderDetailView(
                            folder: folder,
                            netEaseStore: netEaseStore,
                            speaker: store.selectedSpeaker,
                            onOpenItem: { item in
                                guard item.isBrowsable else { return }
                                libraryPath.append(MusicServiceBreadcrumb(item: item))
                            },
                            onPlayItem: playItem,
                            onPlayNextItem: playNextItem,
                            onEnqueueItem: enqueueItem,
                            onPlayItems: playItems,
                            onEnqueueItems: enqueueItems,
                            onUnlikeItem: unlikeLibraryItem,
                            onDeletePlaylistItem: requestDeletePlaylist
                        )
                    }
                }
            }

            Tab(SidebarSection.explore.title, systemImage: SidebarSection.explore.systemImage, value: .explore) {
                NavigationStack(path: $explorePath) {
                    ExploreView(
                        playerStore: store,
                        netEaseStore: netEaseStore,
                        onOpenItem: { item in
                            guard item.isBrowsable else { return }
                            explorePath.append(MusicServiceBreadcrumb(item: item))
                        },
                        onPlayItem: playItem,
                        onEnqueueItem: enqueueItemInBackground,
                        onUnlikeItem: unlikeLibraryItem,
                        onDeletePlaylistItem: requestDeletePlaylist,
                        onOpenSettings: { isShowingSettings = true }
                    )
                    .navigationTitle(SidebarSection.explore.title)
                    .navigationDestination(for: MusicServiceBreadcrumb.self) { folder in
                        NetEaseFolderDetailView(
                            folder: folder,
                            netEaseStore: netEaseStore,
                            speaker: store.selectedSpeaker,
                            onOpenItem: { item in
                                guard item.isBrowsable else { return }
                                explorePath.append(MusicServiceBreadcrumb(item: item))
                            },
                            onPlayItem: playItem,
                            onPlayNextItem: playNextItem,
                            onEnqueueItem: enqueueItem,
                            onPlayItems: playItems,
                            onEnqueueItems: enqueueItems,
                            onUnlikeItem: unlikeLibraryItem,
                            onDeletePlaylistItem: requestDeletePlaylist
                        )
                    }
                }
            }

            Tab(value: .search, role: .search) {
                NavigationStack(path: $searchPath) {
                    Group {
                        switch searchScope {
                        case .currentPlaylist, .library:
                            LocalSearchResultsView(
                                scope: searchScope == .currentPlaylist ? .currentPlaylist : .library,
                                query: searchText,
                                activeFolder: activeSearchFolder,
                                netEaseStore: netEaseStore,
                                speaker: store.selectedSpeaker,
                                onOpenItem: { item in
                                    guard item.isBrowsable else { return }
                                    searchPath.append(MusicServiceBreadcrumb(item: item))
                                },
                                onPlayItem: playItem,
                                onPlayNextItem: { item in
                                    Task {
                                        await playNextItem(item)
                                    }
                                },
                                onEnqueueItem: enqueueItemInBackground,
                                onUnlikeItem: unlikeLibraryItem,
                                onDeletePlaylistItem: requestDeletePlaylist,
                                onSwitchToCloud: switchIOSSearchToCloud
                            )
                        case .cloud:
                            if submittedSearchQuery.isEmpty {
                                EmptyStateView(
                                    String(localized: "搜索云端"),
                                    systemImage: "magnifyingglass",
                                    description: String(localized: "输入关键词搜索歌曲、专辑、艺人、歌单等云端内容。")
                                )
                            } else {
                                MusicSearchResultsView(
                                    query: submittedSearchQuery,
                                    netEaseStore: netEaseStore,
                                    speaker: store.selectedSpeaker,
                                    onOpenItem: { item in
                                        guard item.isBrowsable else { return }
                                        searchPath.append(MusicServiceBreadcrumb(item: item))
                                    },
                                    onPlayItem: playItem,
                                    onPlayNextItem: { item in
                                        Task {
                                            await playNextItem(item)
                                        }
                                    },
                                    onEnqueueItem: enqueueItemInBackground,
                                    onUnlikeItem: unlikeLibraryItem,
                                    onDeletePlaylistItem: requestDeletePlaylist
                                )
                            }
                        }
                    }
                    .navigationTitle("搜索")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            netEaseAccountToolbarButton
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                    .searchable(text: $searchText, isPresented: $isSearchPresented, prompt: iosSearchPrompt)
                    .searchScopes($searchScope) {
                        ForEach(availableSearchScopes) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .searchSuggestions {
                        if searchScope == .cloud {
                            let query = trimmedIOSSearchText
                            if !query.isEmpty, submittedSearchQuery != query {
                                Button {
                                    submittedSearchQuery = query
                                } label: {
                                    Label("在网易云音乐中搜索「\(query)」", systemImage: "magnifyingglass")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .onSubmit(of: .search) {
                        guard searchScope == .cloud else { return }
                        let trimmed = trimmedIOSSearchText
                        submittedSearchQuery = trimmed
                        if trimmed.isEmpty {
                            netEaseStore.clearSearch()
                        }
                    }
                    .onChange(of: searchText) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            submittedSearchQuery = ""
                            netEaseStore.clearSearch()
                        }
                    }
                    .onChange(of: searchScope) { _, newScope in
                        if newScope == .cloud {
                            let trimmed = trimmedIOSSearchText
                            if !trimmed.isEmpty, submittedSearchQuery != trimmed {
                                submittedSearchQuery = trimmed
                            }
                        }
                    }
                    .navigationDestination(for: MusicServiceBreadcrumb.self) { folder in
                        NetEaseFolderDetailView(
                            folder: folder,
                            netEaseStore: netEaseStore,
                            speaker: store.selectedSpeaker,
                            onOpenItem: { item in
                                guard item.isBrowsable else { return }
                                searchPath.append(MusicServiceBreadcrumb(item: item))
                            },
                            onPlayItem: playItem,
                            onPlayNextItem: playNextItem,
                            onEnqueueItem: enqueueItem,
                            onPlayItems: playItems,
                            onEnqueueItems: enqueueItems,
                            onUnlikeItem: unlikeLibraryItem,
                            onDeletePlaylistItem: requestDeletePlaylist
                        )
                    }
                }
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .search {
                syncSearchScopeForEntry()
            } else {
                lastContentTab = newTab
            }
        }
        .onChange(of: activeSearchFolder) { _, newFolder in
            if newFolder == nil, searchScope == .currentPlaylist {
                searchScope = .library
            } else if newFolder != nil, searchScope == .library {
                searchScope = .currentPlaylist
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSearchActivation(.searchTabSelection)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerAccessoryView(store: store) {
                isShowingNowPlaying = true
            }
            .matchedTransitionSource(id: "nowPlaying", in: nowPlayingTransition)
        }
        .fullScreenCover(isPresented: $isShowingNowPlaying) {
            NowPlayingView(
                store: store,
                netEaseStore: netEaseStore,
                activePanel: $iosActivePanel,
                sheetColorScheme: systemColorScheme,
                onOpenDestinationItem: openItemOnIOS,
                onDismiss: { isShowingNowPlaying = false }
            )
            .environment(activeToastStore)
            .toastOverlay(toastStore: activeToastStore)
            .presentationBackground(.clear)
            .navigationTransition(.zoom(sourceID: "nowPlaying", in: nowPlayingTransition))
        }
        .onChange(of: isShowingNowPlaying) {
            syncCommandRouterPanelState()
        }
        .onChange(of: iosActivePanel) {
            syncCommandRouterPanelState()
        }
    }

    private func openItemOnIOS(_ item: MusicServiceItem) {
        guard item.isBrowsable else { return }
        isShowingNowPlaying = false
        let folder = MusicServiceBreadcrumb(item: item)
        switch selectedTab {
        case .home:
            homePath.append(.folder(folder))
        case .library:
            libraryPath.append(folder)
        case .explore:
            explorePath.append(folder)
        case .search:
            searchPath.append(folder)
        }
    }

    private var trimmedIOSSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeSearchFolder: MusicServiceBreadcrumb? {
        switch lastContentTab {
        case .home:
            if case .folder(let folder) = homePath.last {
                return folder
            }
            return nil
        case .library:
            return libraryPath.last
        case .explore:
            return explorePath.last
        case .search:
            return nil
        }
    }

    private var availableSearchScopes: [GlobalSearchScope] {
        if activeSearchFolder != nil {
            [.currentPlaylist, .cloud]
        } else {
            [.library, .cloud]
        }
    }

    private var iosSearchPrompt: String {
        switch searchScope {
        case .currentPlaylist:
            if let title = activeSearchFolder?.title, !title.isEmpty {
                String(localized: "在「\(title)」中查找")
            } else {
                String(localized: "在当前歌单中查找")
            }
        case .library:
            String(localized: "搜索资料库中的歌单、专辑与单曲")
        case .cloud:
            String(localized: "搜索云端")
        }
    }

    private func syncSearchScopeForEntry() {
        if activeSearchFolder != nil {
            searchScope = .currentPlaylist
        } else {
            searchScope = .library
        }
    }

    private func switchIOSSearchToCloud() {
        searchScope = .cloud
        let trimmed = trimmedIOSSearchText
        if !trimmed.isEmpty {
            submittedSearchQuery = trimmed
        }
    }
    #endif

    private func registerKeyboardCommands() {
        commandRouter.register(
            onSelectSection: { section in
                selectSectionFromKeyboard(section)
            },
            onFocusSearch: {
                focusSearchFromKeyboard()
            },
            onToggleNowPlaying: {
                toggleNowPlayingFromKeyboard()
            },
            onToggleQueue: {
                toggleQueuePanelFromKeyboard()
            },
            onToggleLyrics: {
                toggleLyricsPanelFromKeyboard()
            },
            onToggleSidebar: {
                toggleSidebarFromKeyboard()
            },
            onRefresh: {
                await refreshCurrentPageFromKeyboard()
            }
        )
    }

    private func syncCommandRouterPanelState() {
        #if os(macOS)
        commandRouter.isShowingNowPlaying = macNowPlaying.isPresented
        commandRouter.isSidebarVisible = columnVisibility != .detailOnly
        commandRouter.canToggleSidebar = !macNowPlaying.isPresented
        #else
        commandRouter.isShowingNowPlaying = isShowingNowPlaying
        commandRouter.isShowingQueuePanel = isShowingNowPlaying && iosActivePanel == .playlist
        commandRouter.isShowingLyricsPanel = isShowingNowPlaying && iosActivePanel == .lyrics
        #endif
    }

    private func toggleSidebarFromKeyboard() {
        #if os(macOS)
        guard !macNowPlaying.isPresented else { return }
        withAnimation {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
        #endif
    }

    private func selectSectionFromKeyboard(_ section: SidebarSection) {
        #if os(macOS)
        if macNowPlaying.isPresented {
            macNowPlaying.close()
        }
        sidebarSelection = .section(section)
        resetMacDetailToRoot()
        #else
        isShowingNowPlaying = false
        switch section {
        case .home:
            selectedTab = .home
        case .library:
            selectedTab = .library
        case .explore:
            selectedTab = .explore
        }
        #endif
    }

    private func focusSearchFromKeyboard() {
        #if os(macOS)
        let wasShowingNowPlaying = macNowPlaying.isPresented
        if wasShowingNowPlaying {
            macNowPlaying.close()
        }
        Task { @MainActor in
            if wasShowingNowPlaying {
                await Task.yield()
            }
            isSearchPresented = true
            await Task.yield()
            MacKeyboardShortcutMonitor.focusToolbarSearchField()
        }
        #else
        isShowingNowPlaying = false
        selectedTab = .search
        isSearchPresented = true
        #endif
    }

    private func toggleNowPlayingFromKeyboard() {
        #if os(macOS)
        if macNowPlaying.isPresented {
            macNowPlaying.close()
        } else {
            macNowPlaying.open()
        }
        #else
        isShowingNowPlaying.toggle()
        #endif
    }

    private func toggleQueuePanelFromKeyboard() {
        #if os(macOS)
        macNowPlaying.togglePanel(.playlist)
        #else
        if !isShowingNowPlaying {
            iosActivePanel = .playlist
            isShowingNowPlaying = true
        } else {
            iosActivePanel = iosActivePanel == .playlist ? .none : .playlist
        }
        #endif
    }

    private func toggleLyricsPanelFromKeyboard() {
        #if os(macOS)
        macNowPlaying.togglePanel(.lyrics)
        #else
        if !isShowingNowPlaying {
            iosActivePanel = .lyrics
            isShowingNowPlaying = true
        } else {
            iosActivePanel = iosActivePanel == .lyrics ? .none : .lyrics
        }
        #endif
    }

    private func refreshCurrentPageFromKeyboard() async {
        guard let speaker = store.selectedSpeaker else {
            await store.scanSpeakers()
            return
        }

        #if os(macOS)
        if macNowPlaying.isPresented {
            await store.refreshCurrentSpeaker(includeQueue: true)
            if macNowPlaying.activePanel == .lyrics {
                store.refreshLyricsIfNeeded(force: true)
            }
            return
        }
        #else
        if isShowingNowPlaying {
            await store.refreshCurrentSpeaker(includeQueue: true)
            if iosActivePanel == .lyrics {
                store.refreshLyricsIfNeeded(force: true)
            }
            return
        }
        #endif

        #if os(macOS)
        if MacKeyboardShortcutMonitor.triggerNativeRefreshInKeyWindow() {
            return
        }

        if let lastRoute = navigationPath.last {
            switch lastRoute {
            case .folder(let folder):
                await commandRouter.refreshFolder(id: folder.id)
            case .homeSection:
                await netEaseStore.refreshHome(using: speaker)
            case .search(let query, let scope):
                if scope == .cloud {
                    await netEaseStore.performSearch(query: query, using: speaker)
                } else {
                    await netEaseStore.refreshLibrary(using: speaker)
                }
            }
            return
        }

        switch sidebarSelection ?? .section(.home) {
        case .section(let section):
            await refreshSection(section, using: speaker)
        case .pinnedPlaylist(let playlistID):
            await commandRouter.refreshFolder(id: playlistID)
        }
        #else
        switch selectedTab {
        case .home:
            if case .folder(let folder) = homePath.last {
                await commandRouter.refreshFolder(id: folder.id)
            } else {
                await netEaseStore.refreshHome(using: speaker)
            }
        case .library:
            if let folder = libraryPath.last {
                await commandRouter.refreshFolder(id: folder.id)
            } else {
                await netEaseStore.refreshLibrary(using: speaker)
            }
        case .explore:
            if let folder = explorePath.last {
                await commandRouter.refreshFolder(id: folder.id)
            } else {
                await netEaseStore.refreshExplore(using: speaker)
            }
        case .search:
            if let folder = searchPath.last {
                await commandRouter.refreshFolder(id: folder.id)
            } else if searchScope == .cloud, !submittedSearchQuery.isEmpty {
                await netEaseStore.performSearch(query: submittedSearchQuery, using: speaker)
            } else if searchScope == .library {
                await netEaseStore.refreshLibrary(using: speaker)
            }
        }
        #endif
    }

    private func refreshSection(_ section: SidebarSection, using speaker: SonosSpeaker) async {
        switch section {
        case .home:
            await netEaseStore.refreshHome(using: speaker)
        case .library:
            await netEaseStore.refreshLibrary(using: speaker)
        case .explore:
            await netEaseStore.refreshExplore(using: speaker)
        }
    }

    private func playItem(_ item: MusicServiceItem) {
        guard let speaker = store.selectedSpeaker else { return }
        Task {
            let started = await netEaseStore.playItem(
                item,
                favorites: store.favorites,
                on: speaker,
                onQueueUpdated: {
                    await store.refreshCurrentSpeaker(includeQueue: true)
                }
            )
            if started {
                if !item.isContainer {
                    store.registerFallbackArtwork(
                        title: item.title,
                        artist: item.artist,
                        artworkURL: item.artworkURL
                    )
                }
                await store.refreshCurrentSpeaker(includeQueue: true)
            }
        }
    }

    private func playItems(_ items: [MusicServiceItem], title: String) {
        guard let speaker = store.selectedSpeaker else { return }
        Task {
            let started = await netEaseStore.playItems(
                items,
                title: title,
                favorites: store.favorites,
                on: speaker,
                onQueueUpdated: {
                    await store.refreshCurrentSpeaker(includeQueue: true)
                }
            )
            if started {
                let artworkEntries = items
                    .filter { !$0.isContainer }
                    .map { (title: $0.title, artist: $0.artist, artworkURL: $0.artworkURL) }
                store.registerFallbackArtworks(artworkEntries)
                await store.refreshCurrentSpeaker(includeQueue: true)
            }
        }
    }

    private func enqueueItemInBackground(_ item: MusicServiceItem) {
        Task {
            await enqueueItem(item)
        }
    }

    private func unlikeLibraryItem(_ item: MusicServiceItem) {
        guard netEaseStore.webAccountStore.isSignedIn else {
            netEaseStore.webAccountStore.isShowingLoginSheet = true
            return
        }
        Task {
            do {
                try await netEaseStore.unlikeLibraryItem(item)
            } catch NetEaseWebClientError.sessionExpired {
                unlikeErrorNeedsWebLogin = true
                unlikeErrorMessage = NetEaseWebClientError.sessionExpired.localizedDescription
                isShowingUnlikeError = true
            } catch where error.isCancellation {
                return
            } catch {
                activeToastStore.showError(error.localizedDescription)
            }
        }
    }

    private enum PendingPlaylistDeletion {
        case item(MusicServiceItem)
        case pinnedFolder(MusicServiceBreadcrumb)

        var title: String {
            switch self {
            case .item(let item):
                item.title
            case .pinnedFolder(let folder):
                folder.title
            }
        }
    }

    private func requestDeletePlaylist(_ item: MusicServiceItem) {
        guard netEaseStore.deletableCreatedPlaylist(for: item) != nil else { return }
        pendingPlaylistDeletion = .item(item)
    }

    private func confirmDeletePlaylist(_ target: PendingPlaylistDeletion) {
        let title = target.title
        let toastID = activeToastStore.showLoading(String(localized: "正在删除「\(title)」…"))
        Task {
            do {
                switch target {
                case .item(let item):
                    try await netEaseStore.deleteCreatedPlaylist(item)
                case .pinnedFolder(let folder):
                    try await netEaseStore.deleteCreatedPlaylist(folder)
                }
                activeToastStore.finishLoadingSuccess(
                    id: toastID,
                    String(localized: "已删除「\(title)」")
                )
            } catch NetEaseWebClientError.sessionExpired {
                activeToastStore.dismiss(id: toastID)
                deletePlaylistErrorNeedsWebLogin = true
                deletePlaylistErrorMessage = NetEaseWebClientError.sessionExpired.localizedDescription
                isShowingDeletePlaylistError = true
            } catch where error.isCancellation {
                activeToastStore.dismiss(id: toastID)
            } catch {
                activeToastStore.finishLoadingError(id: toastID, error.localizedDescription)
            }
        }
    }

    @discardableResult
    private func enqueueItem(_ item: MusicServiceItem) async -> Bool {
        await enqueueItem(item, asNext: false)
    }

    @discardableResult
    private func playNextItem(_ item: MusicServiceItem) async -> Bool {
        await enqueueItem(item, asNext: true)
    }

    @discardableResult
    private func enqueueItem(_ item: MusicServiceItem, asNext: Bool) async -> Bool {
        guard let speaker = store.selectedSpeaker else { return false }
        let added = await netEaseStore.enqueueItem(
            item,
            favorites: store.favorites,
            asNext: asNext,
            currentTrackNumber: store.nowPlaying.trackNumber,
            queueTotalCount: max(store.queueTotalCount, store.queue.count),
            isShuffleEnabled: store.playMode.isShuffleEnabled,
            on: speaker
        )
        if added {
            if !item.isContainer {
                store.registerFallbackArtwork(
                    title: item.title,
                    artist: item.artist,
                    artworkURL: item.artworkURL
                )
            }
            activeToastStore.show(
                asNext
                    ? String(localized: "已将「\(item.title)」设为下一首播放")
                    : String(localized: "已将「\(item.title)」加入播放队列"),
                style: asNext ? .playNext : .enqueue
            )
            Task {
                await store.refreshCurrentSpeaker(includeQueue: true)
            }
        } else if let errorMessage = netEaseStore.errorMessage, !errorMessage.isEmpty {
            activeToastStore.showError(errorMessage)
        }
        return added
    }

    @discardableResult
    private func enqueueItems(_ items: [MusicServiceItem], title: String) async -> Bool {
        guard let speaker = store.selectedSpeaker else { return false }
        let added = await netEaseStore.enqueueItems(
            items,
            title: title,
            favorites: store.favorites,
            on: speaker
        )
        if added {
            let artworkEntries = items
                .filter { !$0.isContainer }
                .map { (title: $0.title, artist: $0.artist, artworkURL: $0.artworkURL) }
            store.registerFallbackArtworks(artworkEntries)
            activeToastStore.show(
                String(localized: "已将「\(title)」加入播放队列"),
                style: .enqueue
            )
            Task {
                await store.refreshCurrentSpeaker(includeQueue: true)
            }
        } else if let errorMessage = netEaseStore.errorMessage, !errorMessage.isEmpty {
            activeToastStore.showError(errorMessage)
        }
        return added
    }
}

#if !os(macOS)
struct IOSAccountToolbarButton: View {
    let netEaseStore: NetEaseMusicStore
    let action: () -> Void

    private var activeWebAccount: NetEaseWebCredentials? {
        netEaseStore.isAuthorized ? netEaseStore.webAccountStore.account : nil
    }

    private var accessibilityLabelText: String {
        if let nickname = activeWebAccount?.nickname, !nickname.isEmpty {
            return String(localized: "设置（\(nickname)）")
        }
        return String(localized: "设置")
    }

    var body: some View {
        let buttonSize: CGFloat = 44
        let symbolFontSize: CGFloat = 18
        let avatarPadding: CGFloat = 3
        let avatarSize = buttonSize - avatarPadding * 2
        let account = activeWebAccount

        Button(action: action) {
            Group {
                if let avatarURL = account?.avatarURL {
                    ArtworkView(
                        url: avatarURL,
                        cornerRadius: avatarSize / 2,
                        maxPixelSize: 128,
                        isCircular: true,
                        showsBorder: false,
                        placeholderSymbol: "person.fill"
                    )
                    .id(avatarURL)
                    .frame(width: avatarSize, height: avatarSize)
                    .padding(avatarPadding)
                } else {
                    Image(
                        systemName: account != nil
                            ? "person.crop.circle.badge.checkmark"
                            : "person.crop.circle"
                    )
                    .font(.system(size: symbolFontSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: buttonSize, height: buttonSize)
                }
            }
            .contentShape(.circle)
            .glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabelText)
    }
}
#endif

#if DEBUG
#Preview("主导航界面") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let store = PlayerStore()
    store.speakers = [speaker]
    store.selectedSpeakerID = speaker.id
    store.playbackState = .playing
    store.nowPlaying = NowPlayingTrack(
        trackNumber: 1,
        title: "夜晚城市漫步",
        artist: "苏晚晴",
        album: "霓虹信件",
        artworkURL: nil,
        durationSeconds: 228,
        resourceURI: ""
    )

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.pinnedPlaylists = [
        MusicServiceBreadcrumb(id: "preview-pin-1", title: "午后咖啡馆轻音乐", canPlay: true),
        MusicServiceBreadcrumb(id: "preview-pin-2", title: "深夜专注白噪音", canPlay: true)
    ]
    let featuredItems: [MusicServiceItem] = [
        MusicServiceItem(
            id: "preview-main-f1",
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
            id: "preview-main-f2",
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
            id: "preview-main-f3",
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
                id: "preview-main-daily",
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
                id: "preview-main-fm",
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
        FeaturedPlaylistSection(title: "松弛氛围与专注时刻", itemIDs: featuredItems.map(\.id))
    ]
    netEaseStore.libraryContent = MusicServiceLibraryContent(
        sections: [
            MusicServiceLibrarySection(
                id: "created",
                title: "我创建的歌单",
                kind: .createdPlaylists,
                items: featuredItems
            )
        ]
    )
    netEaseStore.exploreContent = MusicServiceExploreContent(
        sections: [
            MusicServiceExploreSection(
                id: "charts",
                title: "排行榜",
                kind: .charts,
                items: featuredItems
            )
        ]
    )

    return MainNavigationView(store: store, netEaseStore: netEaseStore)
    #if os(macOS)
        .frame(width: 1080, height: 720)
    #endif
}
#endif
