import Foundation
import Observation

@MainActor
@Observable
final class NetEaseMusicStore {
    private static let netEaseServiceID = "165"
    private static let webCollectedAlbumIDPrefix = "netease-web-album:"

    var isAuthorized = false
    var isAuthorizing = false
    var pendingAuthorizationURL: URL?
    var errorMessage: String?
    var sonosServiceAccountNickname: String?

    var streamQuality: NetEaseStreamQuality?
    var streamQualityActionTitle: String?
    var isLoadingStreamQuality = false
    var isSwitchingStreamQuality = false
    var streamQualityError: String?
    private var cachedQualityAction: MusicServiceRelatedAction?
    private var cachedQualityProbeItemID: String?

    var homeContent = MusicServiceHomeContent()
    var homeLoadPhase: ContentLoadPhase = .idle

    var libraryContent = MusicServiceLibraryContent()
    var libraryLoadPhase: ContentLoadPhase = .idle

    var exploreContent = MusicServiceExploreContent()
    var exploreLoadPhase: ContentLoadPhase = .idle

    var featuredSections: [FeaturedPlaylistSection] = []
    var promotedPersonalItemIDs: [String] = []
    var radarRecommendations: [MusicServiceItem] = []
    private(set) var featuredClassificationStatus: PlaylistClassificationStatus = .idle
    var isClassifyingFeaturedPlaylists = false

    var searchCategories: [MusicServiceSearchCategory] = []
    var searchResultsByCategory: [String: [MusicServiceItem]] = [:]
    var searchLoadPhase: ContentLoadPhase = .idle
    var activeSearchQuery = ""

    private let preferencesStore: NetEasePreferencesStore

    var pinnedPlaylists: [MusicServiceBreadcrumb] {
        get { preferencesStore.pinnedPlaylists }
        set { preferencesStore.pinnedPlaylists = newValue }
    }

    var hiddenExploreItems: [HiddenExploreEntry] {
        get { preferencesStore.hiddenExploreItems }
        set { preferencesStore.hiddenExploreItems = newValue }
    }

    var hiddenExploreSections: [HiddenExploreEntry] {
        get { preferencesStore.hiddenExploreSections }
        set { preferencesStore.hiddenExploreSections = newValue }
    }

    private(set) var cachedFolderItemsByID: [String: [MusicServiceItem]] = [:]
    private(set) var nonPlayableContainerIDs: Set<String> = []
    private(set) var favoriteStateByTrackID: [String: Bool] = [:]
    private var likedSongsPlaylistID: String?

    let webAccountStore: NetEaseWebAccountStore

    private static var fallbackSearchCategories: [MusicServiceSearchCategory] {
        [
            MusicServiceSearchCategory(id: "tracks", title: String(localized: "歌曲")),
            MusicServiceSearchCategory(id: "albums", title: String(localized: "专辑")),
            MusicServiceSearchCategory(id: "artists", title: String(localized: "艺人")),
            MusicServiceSearchCategory(id: "playlists", title: String(localized: "歌单"))
        ]
    }

    private let keychainStore = KeychainCredentialStore()
    private let musicServiceClient: SonosMusicServiceClient
    private let speakerController: SonosSpeakerController
    private let catalogBuilder: NetEaseCatalogBuilder
    private let playbackCoordinator: NetEasePlaybackCoordinator
    private let playlistClassifier = PlaylistClassifierService()

    private var cachedService: MusicServiceDescriptor?
    private var credentials: MusicServiceCredentials?
    private var authPollingTask: Task<Void, Never>?
    private var pendingAuthSession: MusicServiceAuthSession?
    private var pendingAuthSpeaker: SonosSpeaker?
    private var isCheckingAuthorizationNow = false
    private var activeSearchTask: Task<Void, Never>?
    private var searchGeneration: UInt64 = 0
    private var playlistClassificationTask: Task<Void, Never>?
    private var radarFetchTask: Task<Void, Never>?
    private var personalRecommendationEnrichTask: Task<Void, Never>?
    private var enrichedPersonalSubtitleIDs: Set<String> = []
    private var pendingSubtitleEnrichIDs: [String] = []
    private var inFlightSubtitleEnrichIDs: Set<String> = []
    private var cachedFolderAccessOrder: [String] = []
    private let maxCachedFolderEntries = 60
    private var homeRefreshTask: Task<Void, Never>?
    private var homeRefreshGeneration: UInt64 = 0
    private var libraryRefreshTask: Task<Void, Never>?
    private var libraryRefreshGeneration: UInt64 = 0
    private var exploreRefreshTask: Task<Void, Never>?
    private var exploreRefreshGeneration: UInt64 = 0
    private var cachedRootBrowse: (items: [MusicServiceItem], fetchedAt: Date)?
    private var likedSongsTrackIDs: Set<String> = []
    private var resolvedSonosAlbumIDByWebAlbumID: [String: String] = [:]

    var displayPersonalRecommendations: [MusicServiceItem] {
        var result = homeContent.personalRecommendations
        var seenIDs = Set(result.map(\.id))

        for item in radarRecommendations where seenIDs.insert(item.id).inserted {
            result.append(item)
        }

        if !promotedPersonalItemIDs.isEmpty {
            let featuredLookup = Dictionary(
                uniqueKeysWithValues: homeContent.featuredRecommendations.map { ($0.id, $0) }
            )
            for id in promotedPersonalItemIDs where seenIDs.insert(id).inserted {
                if let item = featuredLookup[id] {
                    result.append(item)
                }
            }
        }
        return result
    }

    func items(for section: FeaturedPlaylistSection) -> [MusicServiceItem] {
        let lookup = Dictionary(
            uniqueKeysWithValues: homeContent.featuredRecommendations.map { ($0.id, $0) }
        )
        return section.itemIDs.compactMap { lookup[$0] }
    }

    /// 合并 Sonos 官方音乐库分组与网易云直连账号的「我收藏的专辑」，按固定顺序展示。
    var displayLibrarySections: [MusicServiceLibrarySection] {
        guard !libraryContent.isEmpty || libraryLoadPhase.hasLoaded else {
            return []
        }
        var sections = libraryContent.sections
        let webAlbumItems = webAccountStore.collectedAlbums.map(Self.makeLibraryAlbumItem(from:))
        if !webAlbumItems.isEmpty {
            if let existingIndex = sections.firstIndex(where: { $0.kind == .collectedAlbums }) {
                for item in webAlbumItems {
                    if !sections[existingIndex].items.contains(where: { $0.id == item.id }) {
                        sections[existingIndex].items.append(item)
                    }
                }
            } else {
                sections.append(
                    MusicServiceLibrarySection(
                        id: "web-collected-albums",
                        title: MusicServiceLibrarySectionKind.collectedAlbums.displayTitle ?? String(localized: "我喜爱的专辑"),
                        kind: .collectedAlbums,
                        items: webAlbumItems
                    )
                )
            }
            sections.sort { $0.kind.sortOrder < $1.kind.sortOrder }
        }
        return sections
    }

    private static func makeLibraryAlbumItem(from album: NetEaseWebAlbum) -> MusicServiceItem {
        let subtitle: String
        if !album.artist.isEmpty {
            subtitle = album.artist
        } else if album.trackCount > 0 {
            subtitle = String(localized: "\(album.trackCount) 首歌曲")
        } else {
            subtitle = ""
        }
        return MusicServiceItem(
            id: "\(webCollectedAlbumIDPrefix)\(album.id)",
            title: album.name,
            subtitle: subtitle,
            artist: album.artist,
            album: album.name,
            artworkURL: album.artworkURL,
            itemType: "album",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    }

    init(webAccountStore: NetEaseWebAccountStore = NetEaseWebAccountStore()) {
        self.webAccountStore = webAccountStore
        let client = SonosMusicServiceClient()
        let speakerCtrl = SonosSpeakerController()
        self.musicServiceClient = client
        self.speakerController = speakerCtrl
        self.catalogBuilder = NetEaseCatalogBuilder(musicServiceClient: client)
        self.playbackCoordinator = NetEasePlaybackCoordinator(speakerController: speakerCtrl)
        let isXcodePreview = ProcessInfo.processInfo.isRunningForXcodePreviews
        self.preferencesStore = NetEasePreferencesStore(isPreview: isXcodePreview)
        if !isXcodePreview,
           let saved = keychainStore.loadCredentials(forServiceID: Self.netEaseServiceID) {
            self.credentials = saved
            self.isAuthorized = true
        }
    }

    func isKnownNonPlayableContainer(id: String) -> Bool {
        nonPlayableContainerIDs.contains(id)
    }

    func resolvedItem(_ item: MusicServiceItem) -> MusicServiceItem {
        guard !item.isProgrammedRadio, item.isContainer, item.canPlay, nonPlayableContainerIDs.contains(item.id) else {
            return item
        }
        return item.withCanPlay(false)
    }

    private func recordContainerPlayability(for containerID: String, children: [MusicServiceItem]) {
        let hasSubContainers = children.contains(where: \.isContainer)
        let hasPlayableTracks = children.contains { !$0.isContainer && $0.canPlay }
        if hasSubContainers && !hasPlayableTracks {
            markContainerNonPlayable(id: containerID)
        }
    }

    private func markContainerNonPlayable(id: String) {
        let inserted = nonPlayableContainerIDs.insert(id).inserted
        guard inserted else { return }

        homeContent.personalRecommendations = homeContent.personalRecommendations.map {
            $0.id == id ? $0.withCanPlay(false) : $0
        }
        radarRecommendations = radarRecommendations.map {
            $0.id == id ? $0.withCanPlay(false) : $0
        }
        homeContent.featuredRecommendations = homeContent.featuredRecommendations.map {
            $0.id == id ? $0.withCanPlay(false) : $0
        }
        libraryContent.sections = libraryContent.sections.map { section in
            var updated = section
            updated.items = section.items.map { $0.id == id ? $0.withCanPlay(false) : $0 }
            return updated
        }
        exploreContent.sections = exploreContent.sections.map { section in
            var updated = section
            updated.items = section.items.map { $0.id == id ? $0.withCanPlay(false) : $0 }
            return updated
        }
        searchResultsByCategory = searchResultsByCategory.mapValues { list in
            list.map { $0.id == id ? $0.withCanPlay(false) : $0 }
        }
        preferencesStore.markPinnedContainerNonPlayable(id: id)
    }

    func isPinned(_ item: MusicServiceItem) -> Bool {
        preferencesStore.isPinned(item)
    }

    func isPinned(_ breadcrumb: MusicServiceBreadcrumb) -> Bool {
        preferencesStore.isPinned(breadcrumb)
    }

    func togglePinned(_ item: MusicServiceItem) {
        preferencesStore.togglePinned(item)
    }

    func unpinPlaylist(id: String) {
        preferencesStore.unpinPlaylist(id: id)
    }

    private func syncPinnedPlaylists(with latestItems: [MusicServiceItem]) {
        preferencesStore.syncPinnedPlaylists(with: latestItems, resolveItem: resolvedItem)
    }

    static func matchesPinnedEntry(_ entry: MusicServiceBreadcrumb, item: MusicServiceItem) -> Bool {
        NetEasePreferencesStore.matchesPinnedEntry(entry, item: item)
    }

    static func matchesPinnedEntry(_ lhs: MusicServiceBreadcrumb, _ rhs: MusicServiceBreadcrumb) -> Bool {
        NetEasePreferencesStore.matchesPinnedEntry(lhs, rhs)
    }

    private static func extractCoreNumericID(from rawID: String) -> String? {
        NetEasePreferencesStore.extractCoreNumericID(from: rawID)
    }

    private static func isLikelyCoreNumericID(_ token: String) -> Bool {
        NetEasePreferencesStore.isLikelyCoreNumericID(token)
    }

    var hasHiddenExploreContent: Bool {
        preferencesStore.hasHiddenExploreContent
    }

    func isExploreItemHidden(id: String) -> Bool {
        preferencesStore.isExploreItemHidden(id: id)
    }

    func isExploreSectionHidden(id: String) -> Bool {
        preferencesStore.isExploreSectionHidden(id: id)
    }

    func hideExploreItem(_ item: MusicServiceItem, sectionTitle: String? = nil) {
        preferencesStore.hideExploreItem(item, sectionTitle: sectionTitle)
    }

    func unhideExploreItem(id: String) {
        preferencesStore.unhideExploreItem(id: id)
    }

    func hideExploreSection(id: String, title: String) {
        preferencesStore.hideExploreSection(id: id, title: title)
    }

    func unhideExploreSection(id: String) {
        preferencesStore.unhideExploreSection(id: id)
    }

    func restoreAllHiddenExploreContent() {
        preferencesStore.restoreAllHiddenExploreContent()
    }

    func loadHomeIfNeeded(using speaker: SonosSpeaker) async {
        guard isAuthorized else { return }
        if !homeLoadPhase.hasLoaded && homeContent.isEmpty {
            await refreshHome(using: speaker)
        } else if !homeContent.isEmpty {
            retryFeaturedClassificationIfNeeded()
        }
    }

    func retryFeaturedClassificationIfNeeded() {
        guard isAuthorized,
              !isClassifyingFeaturedPlaylists,
              featuredSections.isEmpty,
              homeContent.featuredRecommendations.count >= 4 else {
            return
        }

        switch featuredClassificationStatus {
        case .unavailable(.modelNotReady), .unavailable(.appleIntelligenceNotEnabled), .failed:
            startClassifyingFeaturedPlaylists(homeContent.featuredRecommendations)
        case .idle, .classified, .unavailable(.deviceNotEligible):
            break
        @unknown default:
            break
        }
    }

    func loadLibraryIfNeeded(using speaker: SonosSpeaker) async {
        guard isAuthorized else { return }
        if !libraryLoadPhase.hasLoaded && libraryContent.isEmpty {
            await refreshLibrary(using: speaker)
        } else if webAccountStore.isSignedIn {
            async let albumsLoad: Void = webAccountStore.loadCollectedAlbumsIfNeeded(forceRefresh: false)
            async let playlistsLoad: Void = webAccountStore.loadCreatedPlaylistsIfNeeded(forceRefresh: false)
            _ = await (albumsLoad, playlistsLoad)
        }
    }

    func loadExploreIfNeeded(using speaker: SonosSpeaker) async {
        guard isAuthorized, !exploreLoadPhase.hasLoaded, exploreContent.isEmpty else { return }
        await refreshExplore(using: speaker)
    }

    func refreshExplore(using speaker: SonosSpeaker) async {
        if let existingTask = exploreRefreshTask {
            await existingTask.value
            return
        }
        guard let currentCredentials = credentials else {
            isAuthorized = false
            return
        }

        exploreRefreshGeneration &+= 1
        let generation = exploreRefreshGeneration
        let previousPhase = exploreLoadPhase
        exploreLoadPhase = .loading

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.exploreRefreshGeneration == generation {
                    self.exploreRefreshTask = nil
                    if self.exploreLoadPhase == .loading {
                        self.exploreLoadPhase = previousPhase
                    }
                }
            }

            do {
                let service = try await self.resolveServiceDescriptor(using: speaker)
                let rootItems = try await self.browseRootItems(
                    service: service,
                    credentials: currentCredentials
                )
                guard !Task.isCancelled, self.exploreRefreshGeneration == generation else { return }

                let resolvedExplore = try await self.buildExploreContent(
                    from: rootItems,
                    service: service
                )
                guard !Task.isCancelled, self.exploreRefreshGeneration == generation else { return }
                self.exploreContent = resolvedExplore
                self.exploreLoadPhase = .loaded
                self.syncPinnedPlaylists(with: resolvedExplore.sections.flatMap(\.items))
            } catch MusicServiceClientError.authenticationRequired {
                self.disconnect()
                self.exploreLoadPhase = .failed(MusicServiceClientError.authenticationRequired.localizedDescription)
            } catch where error.isCancellation && Task.isCancelled {
                return
            } catch {
                guard !Task.isCancelled, self.exploreRefreshGeneration == generation else { return }
                self.exploreLoadPhase = .failed(error.localizedDescription)
            }
        }

        exploreRefreshTask = task
        await task.value
    }

    func refreshLibrary(using speaker: SonosSpeaker) async {
        if let existingTask = libraryRefreshTask {
            await existingTask.value
            return
        }
        guard let currentCredentials = credentials else {
            isAuthorized = false
            return
        }

        libraryRefreshGeneration &+= 1
        let generation = libraryRefreshGeneration
        let previousPhase = libraryLoadPhase
        libraryLoadPhase = .loading

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.libraryRefreshGeneration == generation {
                    self.libraryRefreshTask = nil
                    if self.libraryLoadPhase == .loading {
                        self.libraryLoadPhase = previousPhase
                    }
                }
            }

            do {
                async let webAlbumsRefresh: Void = self.webAccountStore.loadCollectedAlbumsIfNeeded(forceRefresh: true)
                async let webPlaylistsRefresh: Void = self.webAccountStore.loadCreatedPlaylistsIfNeeded(forceRefresh: true)
                let service = try await self.resolveServiceDescriptor(using: speaker)
                let rootItems = try await self.browseRootItems(
                    service: service,
                    credentials: currentCredentials
                )
                guard !Task.isCancelled, self.libraryRefreshGeneration == generation else { return }

                let resolvedLibrary = try await self.buildLibraryContent(
                    from: rootItems,
                    service: service
                )
                _ = await (webAlbumsRefresh, webPlaylistsRefresh)
                guard !Task.isCancelled, self.libraryRefreshGeneration == generation else { return }
                self.libraryContent = resolvedLibrary
                self.libraryLoadPhase = .loaded
                self.syncPinnedPlaylists(with: self.displayLibrarySections.flatMap(\.items))
            } catch MusicServiceClientError.authenticationRequired {
                self.disconnect()
                self.libraryLoadPhase = .failed(MusicServiceClientError.authenticationRequired.localizedDescription)
            } catch where error.isCancellation && Task.isCancelled {
                return
            } catch {
                guard !Task.isCancelled, self.libraryRefreshGeneration == generation else { return }
                self.libraryLoadPhase = .failed(error.localizedDescription)
            }
        }

        libraryRefreshTask = task
        await task.value
    }

    private func browseRootItems(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials
    ) async throws -> [MusicServiceItem] {
        if let cached = cachedRootBrowse,
           Date().timeIntervalSince(cached.fetchedAt) < 15 {
            return cached.items
        }
        let rootResult = try await musicServiceClient.browseMetadata(
            service: service,
            credentials: credentials,
            containerID: "root"
        )
        applyRefreshedCredentials(rootResult.refreshedCredentials)
        cachedRootBrowse = (rootResult.items, Date())
        return rootResult.items
    }

    func refreshHome(using speaker: SonosSpeaker) async {
        if let existingTask = homeRefreshTask {
            await existingTask.value
            return
        }
        guard let currentCredentials = credentials else {
            isAuthorized = false
            return
        }

        homeRefreshGeneration &+= 1
        let generation = homeRefreshGeneration
        let previousPhase = homeLoadPhase
        homeLoadPhase = .loading

        // 与网络请求并行预热端侧模型，缩短后续分类等待时间
        Task { [playlistClassifier] in
            await playlistClassifier.prewarmIfAvailable()
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.homeRefreshGeneration == generation {
                    self.homeRefreshTask = nil
                    if self.homeLoadPhase == .loading {
                        self.homeLoadPhase = previousPhase
                    }
                }
            }

            do {
                let service = try await self.resolveServiceDescriptor(using: speaker)
                let rootItems = try await self.browseRootItems(
                    service: service,
                    credentials: currentCredentials
                )
                guard !Task.isCancelled, self.homeRefreshGeneration == generation else { return }

                let resolvedHome = try await self.buildHomeContent(
                    from: rootItems,
                    service: service,
                    speaker: speaker
                )
                guard !Task.isCancelled, self.homeRefreshGeneration == generation else { return }
                self.homeContent = resolvedHome
                self.homeLoadPhase = .loaded
                self.personalRecommendationEnrichTask?.cancel()
                self.personalRecommendationEnrichTask = nil
                self.pendingSubtitleEnrichIDs = []
                self.inFlightSubtitleEnrichIDs = []
                self.enrichedPersonalSubtitleIDs = []
                self.syncPinnedPlaylists(
                    with: resolvedHome.personalRecommendations + resolvedHome.featuredRecommendations
                )
                self.startClassifyingFeaturedPlaylists(resolvedHome.featuredRecommendations)
                self.startEnrichingPersonalRecommendationSubtitles(service: service)

                if self.searchCategories.isEmpty {
                    await self.loadSearchCategories(service: service)
                }
                self.startFetchingOfficialRadarPlaylists(service: service)
            } catch MusicServiceClientError.authenticationRequired {
                self.disconnect()
                self.homeLoadPhase = .failed(MusicServiceClientError.authenticationRequired.localizedDescription)
            } catch where error.isCancellation && Task.isCancelled {
                return
            } catch {
                guard !Task.isCancelled, self.homeRefreshGeneration == generation else { return }
                self.homeLoadPhase = .failed(error.localizedDescription)
            }
        }

        homeRefreshTask = task
        await task.value
    }

    func performSearch(query: String, using speaker: SonosSpeaker) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchTask?.cancel()

        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }
        guard isAuthorized, credentials != nil else { return }

        searchGeneration &+= 1
        let generation = searchGeneration
        let isNewQuery = activeSearchQuery != trimmed
        let previousPhase = isNewQuery ? .idle : searchLoadPhase
        if isNewQuery {
            searchResultsByCategory = [:]
        }
        activeSearchQuery = trimmed
        searchLoadPhase = .loading

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.searchGeneration == generation {
                    self.activeSearchTask = nil
                    if self.searchLoadPhase == .loading {
                        self.searchLoadPhase = previousPhase
                    }
                }
            }

            do {
                let service = try await self.resolveServiceDescriptor(using: speaker)
                if self.searchCategories.isEmpty {
                    await self.loadSearchCategories(service: service)
                }
                guard !Task.isCancelled, self.searchGeneration == generation else { return }

                let categoriesToQuery = self.searchCategories.isEmpty
                    ? Self.fallbackSearchCategories
                    : self.searchCategories

                guard let currentCredentials = self.credentials else {
                    self.isAuthorized = false
                    return
                }

                var aggregated: [String: [MusicServiceItem]] = [:]
                var succeededCount = 0
                var firstError: Error?

                await withTaskGroup(
                    of: (categoryID: String, result: Result<MusicServiceBrowseResult, Error>).self
                ) { group in
                    for category in categoriesToQuery {
                        group.addTask { [musicServiceClient] in
                            do {
                                let response = try await musicServiceClient.search(
                                    service: service,
                                    credentials: currentCredentials,
                                    categoryID: category.id,
                                    term: trimmed
                                )
                                return (category.id, .success(response))
                            } catch {
                                return (category.id, .failure(error))
                            }
                        }
                    }

                    var authFailed = false

                    for await outcome in group {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        switch outcome.result {
                        case .success(let response):
                            succeededCount += 1
                            self.applyRefreshedCredentials(response.refreshedCredentials)
                            aggregated[outcome.categoryID] = response.items
                        case .failure(let error):
                            if case MusicServiceClientError.authenticationRequired = error {
                                authFailed = true
                                group.cancelAll()
                                self.disconnect()
                                self.searchLoadPhase = .failed(MusicServiceClientError.authenticationRequired.localizedDescription)
                                break
                            }
                            if !error.isCancellation, firstError == nil {
                                firstError = error
                            }
                        }
                        if authFailed {
                            break
                        }
                    }

                    if authFailed {
                        return
                    }
                }

                guard !Task.isCancelled, self.searchGeneration == generation, isAuthorized else { return }

                if self.searchCategories.isEmpty {
                    self.searchCategories = categoriesToQuery.filter { aggregated[$0.id] != nil }
                }

                self.searchResultsByCategory = aggregated
                if succeededCount == 0, let firstError {
                    self.searchLoadPhase = .failed(firstError.localizedDescription)
                } else {
                    self.searchLoadPhase = .loaded
                }
            } catch MusicServiceClientError.authenticationRequired {
                self.disconnect()
                self.searchLoadPhase = .failed(MusicServiceClientError.authenticationRequired.localizedDescription)
            } catch where error.isCancellation && Task.isCancelled {
                return
            } catch {
                guard !Task.isCancelled, self.searchGeneration == generation else { return }
                self.searchLoadPhase = .failed(error.localizedDescription)
            }
        }

        activeSearchTask = task
        await task.value
    }

    func clearSearch() {
        searchGeneration &+= 1
        activeSearchTask?.cancel()
        activeSearchTask = nil
        activeSearchQuery = ""
        searchResultsByCategory = [:]
        searchLoadPhase = .idle
    }

    func cachedItems(forFolderID id: String) -> [MusicServiceItem] {
        cachedFolderItemsByID[id] ?? []
    }

    func isLikedSongsPlaylist(_ folder: MusicServiceBreadcrumb) -> Bool {
        if let likedSongsPlaylistID, folder.id == likedSongsPlaylistID {
            return true
        }
        return Self.matchesLikedSongsPlaylistTitle(folder.title)
    }

    /// 从 Sonos 播放资源地址中提取网易云官方曲目编号（用于喜爱状态查询与提交）。
    static func smapiTrackID(fromResourceURI resourceURI: String) -> String? {
        let trimmed = resourceURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let queryItems = URLComponents(string: trimmed)?.queryItems
        guard queryItems?.contains(where: { $0.name == "sid" && $0.value == netEaseServiceID }) == true else {
            return nil
        }
        let withoutQuery = trimmed
            .split(maxSplits: 1, whereSeparator: { $0 == "?" || $0 == "#" })
            .first
            .map(String.init) ?? trimmed
        guard let schemeSeparator = withoutQuery.firstIndex(of: ":") else { return nil }
        var rawTrackID = String(withoutQuery[withoutQuery.index(after: schemeSeparator)...])
        for ext in [".mp3", ".flac", ".m4a", ".aac"] {
            if rawTrackID.lowercased().hasSuffix(ext) {
                rawTrackID = String(rawTrackID.dropLast(ext.count))
                break
            }
        }
        let decoded = (rawTrackID.removingPercentEncoding ?? rawTrackID)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    func isTrackLiked(_ track: MusicServiceItem, inFolder folder: MusicServiceBreadcrumb? = nil) -> Bool {
        if let explicit = favoriteStateByTrackID[track.id] {
            return explicit
        }
        if let metadataFavorite = track.isFavorite {
            return metadataFavorite
        }
        if likedSongsTrackIDs.contains(track.id) {
            return true
        }
        if let folder, isLikedSongsPlaylist(folder) {
            return true
        }
        return false
    }

    func setTrackLiked(
        _ liked: Bool,
        track: MusicServiceItem,
        using speaker: SonosSpeaker
    ) async throws {
        guard let currentCredentials = credentials else {
            throw MusicServiceClientError.authenticationRequired
        }
        let service = try await resolveServiceDescriptor(using: speaker)
        // 网易云音乐在 Sonos 官方呈现映射中定义：2 = 喜欢（RATE_LOVE），3 = 取消喜欢（RATE_UNLOVE）。
        let rating = liked ? 2 : 3
        do {
            let result = try await musicServiceClient.rateItem(
                service: service,
                credentials: currentCredentials,
                itemID: track.id,
                rating: rating
            )
            applyRefreshedCredentials(result.refreshedCredentials)
            favoriteStateByTrackID[track.id] = liked
            invalidateLikedSongsPlaylistCache()
        } catch MusicServiceClientError.authenticationRequired {
            disconnect()
            throw MusicServiceClientError.authenticationRequired
        }
    }

    /// 判断某个媒体容器（歌单、专辑、艺人、播客）是否属于音乐库中「我喜爱的」分组，并返回对应分组类型。
    func collectedSectionKind(for item: MusicServiceItem) -> MusicServiceLibrarySectionKind? {
        let targetCoreID = Self.extractCoreNumericID(from: item.id)
        for section in displayLibrarySections {
            switch section.kind {
            case .collectedPlaylists, .collectedAlbums, .collectedArtists, .collectedPodcasts:
                let matched = section.items.contains { candidate in
                    if candidate.id == item.id {
                        return true
                    }
                    if let targetCoreID,
                       let candidateCoreID = Self.extractCoreNumericID(from: candidate.id) {
                        return targetCoreID == candidateCoreID
                    }
                    return false
                }
                if matched {
                    return section.kind
                }
            default:
                continue
            }
        }
        return nil
    }

    /// 取消喜爱音乐库中的歌单、专辑、艺人或播客，并同步更新本地列表状态。
    func unlikeLibraryItem(
        _ item: MusicServiceItem,
        sectionKind: MusicServiceLibrarySectionKind? = nil
    ) async throws {
        let resolvedKind = sectionKind ?? collectedSectionKind(for: item)
        let webKind: NetEaseWebCollectionKind
        switch resolvedKind {
        case .collectedPlaylists:
            webKind = .playlist
        case .collectedAlbums:
            webKind = .album
        case .collectedArtists:
            webKind = .artist
        case .collectedPodcasts:
            webKind = .podcast
        default:
            throw NetEaseWebClientError.serverError(
                code: -1,
                message: String(localized: "该项目暂不支持取消喜爱。")
            )
        }

        let numericID: String?
        if item.id.hasPrefix(Self.webCollectedAlbumIDPrefix) {
            numericID = String(item.id.dropFirst(Self.webCollectedAlbumIDPrefix.count))
        } else {
            numericID = Self.extractCoreNumericID(from: item.id)
        }
        guard let numericID, !numericID.isEmpty else {
            throw NetEaseWebClientError.serverError(
                code: -1,
                message: String(localized: "无法解析该项目的网易云编号，暂时无法取消喜爱。")
            )
        }

        try await webAccountStore.unsubscribe(kind: webKind, id: numericID)

        let updatedSections: [MusicServiceLibrarySection] = libraryContent.sections.compactMap { section in
            guard section.kind == resolvedKind else { return section }
            let remaining = section.items.filter { candidate in
                if candidate.id == item.id {
                    return false
                }
                if let candidateCoreID = Self.extractCoreNumericID(from: candidate.id),
                   candidateCoreID == numericID {
                    return false
                }
                return true
            }
            guard !remaining.isEmpty else { return nil }
            return MusicServiceLibrarySection(
                id: section.id,
                title: section.title,
                kind: section.kind,
                items: remaining
            )
        }
        libraryContent = MusicServiceLibraryContent(sections: updatedSections)
    }

    /// 判断媒体容器是否属于当前直连账号可删除的普通自建歌单（排除未登录、他人歌单与「我喜欢的音乐」）。
    func deletableCreatedPlaylist(for item: MusicServiceItem) -> NetEaseWebPlaylist? {
        guard item.isContainer else { return nil }
        return matchingDeletableCreatedPlaylist(
            id: item.id,
            title: item.title,
            itemType: item.itemType,
            isPersonalFM: item.isPersonalFM,
            isArtistStyle: item.isArtist
        )
    }

    /// 判断侧边栏固定项或目录节点是否属于当前直连账号可删除的普通自建歌单。
    func deletableCreatedPlaylist(for folder: MusicServiceBreadcrumb) -> NetEaseWebPlaylist? {
        matchingDeletableCreatedPlaylist(
            id: folder.id,
            title: folder.title,
            itemType: folder.itemType,
            isPersonalFM: folder.isPersonalFM,
            isArtistStyle: folder.isArtistStyle
        )
    }

    /// 通过网易云官方直连通道删除用户自建歌单，并同步清理音乐库、缓存与侧边栏固定项。
    func deleteCreatedPlaylist(_ item: MusicServiceItem) async throws {
        guard let playlist = deletableCreatedPlaylist(for: item) else {
            throw NetEaseWebClientError.serverError(
                code: -1,
                message: String(localized: "该歌单不支持删除。")
            )
        }
        try await performDeleteCreatedPlaylist(itemID: item.id, playlist: playlist)
    }

    /// 通过网易云官方直连通道删除已固定的自建歌单，并同步清理音乐库、缓存与侧边栏固定项。
    func deleteCreatedPlaylist(_ folder: MusicServiceBreadcrumb) async throws {
        guard let playlist = deletableCreatedPlaylist(for: folder) else {
            throw NetEaseWebClientError.serverError(
                code: -1,
                message: String(localized: "该歌单不支持删除。")
            )
        }
        try await performDeleteCreatedPlaylist(itemID: folder.id, playlist: playlist)
    }

    private func matchingDeletableCreatedPlaylist(
        id: String,
        title: String,
        itemType: String,
        isPersonalFM: Bool,
        isArtistStyle: Bool
    ) -> NetEaseWebPlaylist? {
        guard webAccountStore.isSignedIn else { return nil }
        guard id != "root", !isPersonalFM, !isArtistStyle else { return nil }

        let normalizedType = itemType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let upperID = id.uppercased()
        if normalizedType == "album" || normalizedType == "artist"
            || upperID.hasPrefix("ALBUM:") || upperID.hasPrefix("ARTIST:") {
            return nil
        }

        let createdLibraryItems = libraryContent.sections
            .first(where: { $0.kind == .createdPlaylists })?.items ?? []
        let collectedLibraryItems = libraryContent.sections
            .first(where: { $0.kind == .collectedPlaylists })?.items ?? []
        let targetCoreID = Self.extractCoreNumericID(from: id)

        let matchesItem: (MusicServiceItem) -> Bool = { candidate in
            if candidate.id == id {
                return true
            }
            if let targetCoreID,
               let candidateCoreID = Self.extractCoreNumericID(from: candidate.id) {
                return targetCoreID == candidateCoreID
            }
            return false
        }

        let isExplicitlyCreated = createdLibraryItems.contains(where: matchesItem)
        let isExplicitlyCollected = collectedLibraryItems.contains(where: matchesItem)
        if isExplicitlyCollected && !isExplicitlyCreated {
            return nil
        }

        let breadcrumb = MusicServiceBreadcrumb(
            id: id,
            title: title,
            subtitle: "",
            artworkURL: nil,
            itemType: itemType,
            canPlay: true
        )
        if isLikedSongsPlaylist(breadcrumb) {
            return nil
        }

        let playlists = webAccountStore.createdPlaylists
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let targetCoreID,
           let matchedByID = playlists.first(where: { $0.id == targetCoreID }) {
            return matchedByID.isLikedSongs ? nil : matchedByID
        }
        if isExplicitlyCreated, !normalizedTitle.isEmpty,
           let matchedByTitle = playlists.first(where: {
               $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTitle
           }) {
            return matchedByTitle.isLikedSongs ? nil : matchedByTitle
        }
        return nil
    }

    private func performDeleteCreatedPlaylist(
        itemID: String,
        playlist: NetEaseWebPlaylist
    ) async throws {
        guard !playlist.isLikedSongs else {
            throw NetEaseWebClientError.serverError(
                code: -1,
                message: String(localized: "“我喜欢的音乐”不支持删除。")
            )
        }

        try await webAccountStore.deletePlaylist(id: playlist.id)

        let normalizedName = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let updatedSections: [MusicServiceLibrarySection] = libraryContent.sections.compactMap { section in
            guard section.kind == .createdPlaylists else { return section }
            let remaining = section.items.filter { candidate in
                if candidate.id == itemID {
                    return false
                }
                if let candidateCoreID = Self.extractCoreNumericID(from: candidate.id),
                   candidateCoreID == playlist.id {
                    return false
                }
                return true
            }
            guard !remaining.isEmpty else { return nil }
            return MusicServiceLibrarySection(
                id: section.id,
                title: section.title,
                kind: section.kind,
                items: remaining
            )
        }
        libraryContent = MusicServiceLibraryContent(sections: updatedSections)

        cachedFolderItemsByID.removeValue(forKey: itemID)
        invalidateCachedPlaylist(matching: playlist)
        preferencesStore.removePinnedPlaylistMatching(
            itemID: itemID,
            webPlaylistID: playlist.id,
            normalizedName: normalizedName
        )
    }

    /// 判断当前浏览目录是否对应直连账号的某一个自建歌单（排除专辑、艺人、私人电台与他人收藏歌单）。
    func matchingWebCreatedPlaylist(for folder: MusicServiceBreadcrumb) -> NetEaseWebPlaylist? {
        guard webAccountStore.isSignedIn else { return nil }
        guard folder.id != "root", !folder.isPersonalFM, !folder.isArtistStyle else { return nil }

        let normalizedType = folder.itemType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let upperID = folder.id.uppercased()
        if normalizedType == "album" || normalizedType == "artist"
            || upperID.hasPrefix("ALBUM:") || upperID.hasPrefix("ARTIST:") {
            return nil
        }

        let createdLibraryItems = libraryContent.sections
            .first(where: { $0.kind == .createdPlaylists })?.items ?? []
        let collectedLibraryItems = libraryContent.sections
            .first(where: { $0.kind == .collectedPlaylists })?.items ?? []
        let isExplicitlyCreated = createdLibraryItems.contains(where: { $0.id == folder.id })
        let isExplicitlyCollected = collectedLibraryItems.contains(where: { $0.id == folder.id })
        if isExplicitlyCollected && !isExplicitlyCreated {
            return nil
        }

        let playlists = webAccountStore.createdPlaylists
        let currentCoreID = Self.extractCoreNumericID(from: folder.id)
        let currentNormalizedTitle = folder.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isCurrentLikedSongs = isLikedSongsPlaylist(folder)

        if let currentCoreID,
           let matchedByID = playlists.first(where: { $0.id == currentCoreID }) {
            return matchedByID
        }
        if isCurrentLikedSongs,
           let likedPlaylist = playlists.first(where: \.isLikedSongs) {
            return likedPlaylist
        }
        if !currentNormalizedTitle.isEmpty,
           let matchedByTitle = playlists.first(where: {
               $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == currentNormalizedTitle
           }) {
            return matchedByTitle
        }
        return nil
    }

    /// 返回当前直连账号可供添加的自建歌单列表（自动排除当前正在浏览的同一歌单）。
    func webTargetPlaylists(excludingFolder folder: MusicServiceBreadcrumb? = nil) -> [NetEaseWebPlaylist] {
        let playlists = webAccountStore.createdPlaylists
        guard let folder else { return playlists }
        guard let currentPlaylist = matchingWebCreatedPlaylist(for: folder) else {
            return playlists
        }
        return playlists.filter { $0.id != currentPlaylist.id }
    }

    /// 通过网易云官方直连通道将歌曲添加到用户自建歌单，并自动失效对应歌单的本地缓存。
    func addTrack(
        _ track: MusicServiceItem,
        toWebPlaylist playlist: NetEaseWebPlaylist
    ) async throws {
        let directNumericID = Self.extractTrackNumericID(from: track.id)
        try await webAccountStore.addTrack(
            sonosTrackID: track.id,
            directNumericTrackID: directNumericID,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: track.durationSeconds,
            toPlaylist: playlist
        )

        invalidateCachedPlaylist(matching: playlist)
        if playlist.isLikedSongs {
            favoriteStateByTrackID[track.id] = true
            likedSongsTrackIDs.insert(track.id)
            invalidateLikedSongsPlaylistCache()
        }
    }

    /// 通过网易云官方直连通道将歌曲从指定自建歌单中移除，并同步清理本地缓存。
    func removeTrack(
        _ track: MusicServiceItem,
        fromWebPlaylist playlist: NetEaseWebPlaylist,
        inFolder folder: MusicServiceBreadcrumb
    ) async throws {
        let directNumericID = Self.extractTrackNumericID(from: track.id)
        try await webAccountStore.removeTrack(
            sonosTrackID: track.id,
            directNumericTrackID: directNumericID,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: track.durationSeconds,
            fromPlaylist: playlist
        )

        if var cached = cachedFolderItemsByID[folder.id] {
            cached.removeAll { $0.id == track.id }
            cachedFolderItemsByID[folder.id] = cached
        }
        invalidateCachedPlaylist(matching: playlist)
        if playlist.isLikedSongs {
            favoriteStateByTrackID[track.id] = false
            likedSongsTrackIDs.remove(track.id)
            invalidateLikedSongsPlaylistCache()
        }
    }

    private func invalidateCachedPlaylist(matching playlist: NetEaseWebPlaylist) {
        let normalizedName = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. 按缓存目录键中的核心数字编号匹配清除
        let matchingCachedKeys = cachedFolderItemsByID.keys.filter { key in
            key == playlist.id || Self.extractCoreNumericID(from: key) == playlist.id
        }
        for key in matchingCachedKeys {
            cachedFolderItemsByID.removeValue(forKey: key)
        }

        // 2. 结合资料库自建歌单标题匹配清除（兜底 Sonos 容器编号格式不同的情况）
        if let createdItems = libraryContent.sections.first(where: { $0.kind == .createdPlaylists })?.items {
            for item in createdItems {
                let itemName = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if Self.extractCoreNumericID(from: item.id) == playlist.id || itemName == normalizedName {
                    cachedFolderItemsByID.removeValue(forKey: item.id)
                }
            }
        }
    }

    private static func extractTrackNumericID(from rawID: String) -> String? {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withoutQuery = trimmed
            .split(whereSeparator: { $0 == "?" || $0 == "#" })
            .first
            .map(String.init) ?? trimmed
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery

        if decoded.allSatisfy(\.isNumber) {
            return decoded
        }

        let tokens = decoded
            .split(whereSeparator: { $0 == ":" || $0 == "/" || $0 == "_" || $0 == "-" || $0 == "|" || $0 == "." })
            .map(String.init)
            .filter { !$0.isEmpty }

        let trackKeywords: Set<String> = ["track", "song", "music", "audio", "t"]
        for index in tokens.indices where trackKeywords.contains(tokens[index].lowercased()) {
            if index + 1 < tokens.count {
                let candidate = tokens[index + 1]
                if candidate.count >= 4, candidate.allSatisfy(\.isNumber) {
                    return candidate
                }
            }
        }

        if let coreID = extractCoreNumericID(from: decoded) {
            return coreID
        }

        return tokens.first(where: isLikelyCoreNumericID)
    }

    private var resolvedLikedSongsPlaylistID: String? {
        if let likedSongsPlaylistID {
            return likedSongsPlaylistID
        }
        return libraryContent.sections
            .first(where: { $0.kind == .createdPlaylists })?
            .items
            .first(where: { Self.matchesLikedSongsPlaylistTitle($0.title) })?
            .id
    }

    private func invalidateLikedSongsPlaylistCache() {
        if let playlistID = resolvedLikedSongsPlaylistID {
            cachedFolderItemsByID.removeValue(forKey: playlistID)
        }
    }

    private func recordFavoriteMetadata(from items: [MusicServiceItem], folderID: String) {
        if let playlistID = resolvedLikedSongsPlaylistID, playlistID == folderID {
            likedSongsPlaylistID = folderID
            likedSongsTrackIDs = Set(items.lazy.filter { !$0.isContainer }.map(\.id))
        }
        var updatedStates = favoriteStateByTrackID
        var didChange = false
        for item in items where !item.isContainer {
            if let isFavorite = item.isFavorite, updatedStates[item.id] != isFavorite {
                updatedStates[item.id] = isFavorite
                didChange = true
            }
        }
        if didChange {
            favoriteStateByTrackID = updatedStates
        }
    }

    private static func matchesLikedSongsPlaylistTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.contains("喜欢的音乐")
            || normalized.contains("喜爱的歌曲")
            || normalized == "我喜欢"
            || normalized == "my favorite music"
            || normalized == "favorite songs"
            || normalized == "i like"
    }

    func searchLibrarySections(matching query: String) -> [MusicServiceLibrarySection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return displayLibrarySections.compactMap { section in
            let matched = section.items.filter { item in
                item.title.localizedStandardContains(trimmed)
                    || item.subtitle.localizedStandardContains(trimmed)
                    || item.artist.localizedStandardContains(trimmed)
                    || item.album.localizedStandardContains(trimmed)
            }
            guard !matched.isEmpty else { return nil }
            return MusicServiceLibrarySection(
                id: section.id,
                title: section.title,
                kind: section.kind,
                items: matched
            )
        }
    }

    private var libraryTrackSourceFolderIDs: [String] {
        var seen: Set<String> = []
        var ids: [String] = []
        for section in libraryContent.sections
        where section.kind == .createdPlaylists || section.kind == .collectedPlaylists {
            for item in section.items where seen.insert(item.id).inserted {
                ids.append(item.id)
            }
        }
        return ids
    }

    func searchLibraryCachedTracks(matching query: String) -> [MusicServiceItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var seenIDs: Set<String> = []
        var matches: [MusicServiceItem] = []

        for folderID in libraryTrackSourceFolderIDs {
            guard let items = cachedFolderItemsByID[folderID] else { continue }
            for item in items where !item.isContainer {
                guard seenIDs.insert(item.id).inserted else { continue }
                if item.title.localizedStandardContains(trimmed)
                    || item.artist.localizedStandardContains(trimmed)
                    || item.album.localizedStandardContains(trimmed)
                    || item.subtitle.localizedStandardContains(trimmed) {
                    matches.append(item)
                }
            }
        }
        return matches
    }

    func searchLibraryCachedAlbums(matching query: String) -> [MusicServiceItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var seenIDs: Set<String> = []
        var matches: [MusicServiceItem] = []

        for folderID in libraryTrackSourceFolderIDs {
            guard let items = cachedFolderItemsByID[folderID] else { continue }
            for item in items {
                if item.isContainer, item.itemType.lowercased() == "album" {
                    guard seenIDs.insert(item.id).inserted else { continue }
                    if item.title.localizedStandardContains(trimmed)
                        || item.artist.localizedStandardContains(trimmed)
                        || item.subtitle.localizedStandardContains(trimmed) {
                        matches.append(item)
                    }
                } else if !item.isContainer,
                          let albumItem = directDestinationItem(for: item, target: .album) {
                    guard seenIDs.insert(albumItem.id).inserted else { continue }
                    if albumItem.title.localizedStandardContains(trimmed)
                        || albumItem.artist.localizedStandardContains(trimmed) {
                        matches.append(albumItem)
                    }
                }
            }
        }
        return matches
    }

    func fetchFolderItems(id: String, using speaker: SonosSpeaker) async throws -> [MusicServiceItem] {
        guard let currentCredentials = credentials else {
            isAuthorized = false
            throw MusicServiceClientError.authenticationRequired
        }

        do {
            let service = try await resolveServiceDescriptor(using: speaker)
            if id.hasPrefix(Self.webCollectedAlbumIDPrefix) {
                let (resolvedContainerID, prefetchedItems) = try await resolveSonosAlbumContainerID(
                    forWebAlbumID: id,
                    fallbackItem: nil,
                    service: service,
                    using: speaker
                )
                let rawItems: [MusicServiceItem]
                if let prefetchedItems {
                    rawItems = prefetchedItems
                } else {
                    let result = try await musicServiceClient.browseMetadata(
                        service: service,
                        credentials: credentials ?? currentCredentials,
                        containerID: resolvedContainerID
                    )
                    applyRefreshedCredentials(result.refreshedCredentials)
                    rawItems = result.items
                }
                recordContainerPlayability(for: id, children: rawItems)
                let resolved = rawItems.map(resolvedItem)
                cacheFolderItems(resolved, forKey: id)
                cacheFolderItems(resolved, forKey: resolvedContainerID)
                recordFavoriteMetadata(from: resolved, folderID: id)
                syncPinnedPlaylists(with: resolved)
                return resolved
            }

            let result = try await musicServiceClient.browseMetadata(
                service: service,
                credentials: currentCredentials,
                containerID: id
            )
            applyRefreshedCredentials(result.refreshedCredentials)
            recordContainerPlayability(for: id, children: result.items)
            let resolved = result.items.map(resolvedItem)
            cacheFolderItems(resolved, forKey: id)
            recordFavoriteMetadata(from: resolved, folderID: id)
            syncPinnedPlaylists(with: resolved)
            if let personalItem = displayPersonalRecommendations.first(where: { $0.id == id }),
               Self.needsArtistSummarySubtitle(personalItem) {
                enrichedPersonalSubtitleIDs.insert(id)
                if let summary = Self.recommendationArtistSummary(from: resolved) {
                    updatePersonalRecommendationSubtitle(id: id, subtitle: summary)
                }
            }
            return resolved
        } catch MusicServiceClientError.authenticationRequired {
            disconnect()
            throw MusicServiceClientError.authenticationRequired
        }
    }

    /// 将直连通道收藏专辑编号解析为 Sonos 官方音乐服务可浏览、可播放的专辑容器编号。
    /// 优先尝试直接拼接明文编号；若 Sonos 通道不接受，则回退按专辑名与艺人名在专辑分类中精准匹配。
    private func resolveSonosAlbumContainerID(
        forWebAlbumID webAlbumID: String,
        fallbackItem: MusicServiceItem?,
        service: MusicServiceDescriptor,
        using speaker: SonosSpeaker
    ) async throws -> (containerID: String, prefetchedItems: [MusicServiceItem]?) {
        if let cachedID = resolvedSonosAlbumIDByWebAlbumID[webAlbumID] {
            return (cachedID, nil)
        }

        let numericID = String(webAlbumID.dropFirst(Self.webCollectedAlbumIDPrefix.count))
        if let currentCredentials = credentials, !numericID.isEmpty {
            let directCandidateID = "ALBUM:\(numericID)"
            if let probeResult = try? await musicServiceClient.browseMetadata(
                service: service,
                credentials: currentCredentials,
                containerID: directCandidateID
            ), !probeResult.items.isEmpty {
                applyRefreshedCredentials(probeResult.refreshedCredentials)
                resolvedSonosAlbumIDByWebAlbumID[webAlbumID] = directCandidateID
                return (directCandidateID, probeResult.items)
            }
        }

        let sourceItem = fallbackItem
            ?? webAccountStore.collectedAlbums
                .first(where: { "\(Self.webCollectedAlbumIDPrefix)\($0.id)" == webAlbumID })
                .map(Self.makeLibraryAlbumItem(from:))
            ?? pinnedPlaylists
                .first(where: { $0.id == webAlbumID })?
                .asMusicServiceItem

        guard let sourceItem else {
            throw MusicServiceClientError.serverFault(String(localized: "未找到对应的专辑信息"))
        }

        let searchSeed = MusicServiceItem(
            id: "",
            title: sourceItem.title,
            subtitle: sourceItem.subtitle,
            artist: sourceItem.artist,
            album: sourceItem.album.isEmpty ? sourceItem.title : sourceItem.album,
            artworkURL: sourceItem.artworkURL,
            itemType: "track",
            isContainer: false,
            canPlay: false,
            canEnumerate: false,
            durationSeconds: 0,
            mimeType: ""
        )

        if let matched = try await resolveDestinationItem(for: searchSeed, target: .album, using: speaker),
           !matched.id.isEmpty {
            resolvedSonosAlbumIDByWebAlbumID[webAlbumID] = matched.id
            return (matched.id, nil)
        }

        throw MusicServiceClientError.serverFault(String(localized: "未能在 Sonos 曲库中匹配到这张专辑"))
    }

    private func resolvePlayableItemIfNeeded(
        _ item: MusicServiceItem,
        service: MusicServiceDescriptor,
        using speaker: SonosSpeaker
    ) async throws -> MusicServiceItem {
        guard item.id.hasPrefix(Self.webCollectedAlbumIDPrefix) else {
            return item
        }
        let (resolvedID, prefetchedItems) = try await resolveSonosAlbumContainerID(
            forWebAlbumID: item.id,
            fallbackItem: item,
            service: service,
            using: speaker
        )
        if let prefetchedItems {
            let resolvedChildren = prefetchedItems.map(resolvedItem)
            cacheFolderItems(resolvedChildren, forKey: item.id)
            cacheFolderItems(resolvedChildren, forKey: resolvedID)
        }
        return MusicServiceItem(
            id: resolvedID,
            title: item.title,
            subtitle: item.subtitle,
            artist: item.artist,
            album: item.album,
            artistID: item.artistID,
            albumID: resolvedID,
            artworkURL: item.artworkURL,
            itemType: "album",
            isContainer: true,
            canPlay: item.canPlay,
            canEnumerate: item.canEnumerate,
            durationSeconds: item.durationSeconds,
            mimeType: item.mimeType,
            isFavorite: item.isFavorite
        )
    }

    /// 方案 A：若单曲元数据已包含专辑或艺术家编号，直接构造可浏览目录对象，无需额外网络请求。
    func directDestinationItem(
        for track: MusicServiceItem,
        target: MusicServiceLinkTarget
    ) -> MusicServiceItem? {
        switch target {
        case .album:
            guard let albumID = track.albumID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !albumID.isEmpty else {
                return nil
            }
            let title = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
            return MusicServiceItem(
                id: albumID,
                title: title.isEmpty ? track.title : title,
                subtitle: track.artist,
                artist: track.artist,
                album: title,
                artistID: track.artistID,
                albumID: albumID,
                artworkURL: track.artworkURL,
                itemType: "album",
                isContainer: true,
                canPlay: true,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            )
        case .artist(let selectedName):
            // 多艺人合唱时，单个 artistID 无法对应每位艺人，仅在单艺人场景下直接使用自带编号
            guard track.artistNames.count <= 1,
                  let artistID = track.artistID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !artistID.isEmpty else {
                return nil
            }
            let title = selectedName.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackTitle = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = !title.isEmpty ? title : (!fallbackTitle.isEmpty ? fallbackTitle : track.title)
            return MusicServiceItem(
                id: artistID,
                title: resolvedTitle,
                subtitle: "",
                artist: resolvedTitle,
                album: "",
                artistID: artistID,
                albumID: nil,
                artworkURL: nil,
                itemType: "artist",
                isContainer: true,
                canPlay: false,
                canEnumerate: true,
                durationSeconds: 0,
                mimeType: ""
            )
        }
    }

    /// 方案 A 为主、方案 B 为兜底：优先使用单曲自带编号；缺失时先查扩展元数据，再按名称在对应分类中搜索匹配。
    func resolveDestinationItem(
        for track: MusicServiceItem,
        target: MusicServiceLinkTarget,
        using speaker: SonosSpeaker
    ) async throws -> MusicServiceItem? {
        if let direct = directDestinationItem(for: track, target: target) {
            return direct
        }

        guard let currentCredentials = credentials else {
            isAuthorized = false
            throw MusicServiceClientError.authenticationRequired
        }

        do {
            let service = try await resolveServiceDescriptor(using: speaker)

            // 兜底 1：单艺人或专辑场景下先查询单曲扩展元数据，部分服务商仅在此接口返回精确编号
            let shouldTryExtendedMetadata: Bool = switch target {
            case .album: true
            case .artist: track.artistNames.count <= 1
            }

            if !track.id.isEmpty,
               shouldTryExtendedMetadata,
               let extended = try? await musicServiceClient.fetchExtendedMetadata(
                service: service,
                credentials: currentCredentials,
                itemID: track.id
            ) {
                applyRefreshedCredentials(extended.refreshedCredentials)
                if let enriched = extended.items.first,
                   let resolved = directDestinationItem(for: enriched, target: target) {
                    return resolved
                }
            }

            // 兜底 2：按名称在专辑或艺人分类中搜索最匹配项
            let queryName: String = switch target {
            case .album:
                track.album.trimmingCharacters(in: .whitespacesAndNewlines)
            case .artist(let selectedName):
                selectedName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !queryName.isEmpty else { return nil }

            if searchCategories.isEmpty {
                await loadSearchCategories(service: service)
            }

            let categoryID = searchCategoryID(for: target)
            let activeCredentials = credentials ?? currentCredentials

            do {
                let result = try await musicServiceClient.search(
                    service: service,
                    credentials: credentials ?? activeCredentials,
                    categoryID: categoryID,
                    term: queryName,
                    index: 0,
                    count: 20
                )
                applyRefreshedCredentials(result.refreshedCredentials)

                if let matched = bestMatchingContainer(
                    in: result.items,
                    query: queryName,
                    track: track,
                    target: target
                ) {
                    return normalizedDestinationItem(matched, target: target)
                }
                return nil
            } catch MusicServiceClientError.authenticationRequired {
                throw MusicServiceClientError.authenticationRequired
            } catch MusicServiceClientError.serverFault(let message) where isEmptySearchResultServerFault(message) {
                // 网易云服务端在搜索无结果时会抛出 PHP count(null) 异常，视为无结果
                return nil
            }
        } catch MusicServiceClientError.authenticationRequired {
            disconnect()
            throw MusicServiceClientError.authenticationRequired
        }
    }

    private func searchCategoryID(for target: MusicServiceLinkTarget) -> String {
        let keywords: [String]
        let fallbackID: String
        switch target {
        case .album:
            keywords = ["album", "专辑"]
            fallbackID = "albums"
        case .artist:
            keywords = ["artist", "艺人", "歌手", "艺术家"]
            fallbackID = "artists"
        }

        if let matched = searchCategories.first(where: { category in
            let combined = "\(category.id.lowercased()) \(category.title.lowercased())"
            return keywords.contains { combined.contains($0) }
        }) {
            return matched.id
        }
        return fallbackID
    }

    private func isEmptySearchResultServerFault(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        return lowercased.contains("count()") && lowercased.contains("null given")
    }

    private func bestMatchingContainer(
        in items: [MusicServiceItem],
        query: String,
        track: MusicServiceItem,
        target: MusicServiceLinkTarget
    ) -> MusicServiceItem? {
        let candidates = items.filter(\.isBrowsable)
        guard !candidates.isEmpty else { return nil }

        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedArtists = track.artistNames.map { $0.lowercased() }

        let exactMatches = candidates.filter {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedQuery
        }
        if !exactMatches.isEmpty {
            if case .album = target, !normalizedArtists.isEmpty,
               let artistAligned = exactMatches.first(where: { candidate in
                   let candidateArtist = "\(candidate.artist.lowercased()) \(candidate.subtitle.lowercased())"
                   return normalizedArtists.contains { candidateArtist.contains($0) }
               }) {
                return artistAligned
            }
            return exactMatches.first
        }

        if let partialMatch = candidates.first(where: {
            let candidateTitle = $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return candidateTitle.contains(normalizedQuery) || normalizedQuery.contains(candidateTitle)
        }) {
            return partialMatch
        }

        return candidates.first
    }

    private func normalizedDestinationItem(
        _ item: MusicServiceItem,
        target: MusicServiceLinkTarget
    ) -> MusicServiceItem {
        guard case .artist = target, !item.isArtist else { return item }
        return MusicServiceItem(
            id: item.id,
            title: item.title,
            subtitle: item.subtitle,
            artist: item.artist,
            album: item.album,
            artistID: item.artistID,
            albumID: item.albumID,
            artworkURL: item.artworkURL,
            itemType: "artist",
            isContainer: item.isContainer,
            canPlay: item.canPlay,
            canEnumerate: item.canEnumerate,
            durationSeconds: item.durationSeconds,
            mimeType: item.mimeType
        )
    }

    func startAuthorization(
        using speaker: SonosSpeaker,
        onOpenURL: @escaping @MainActor (URL) -> Void
    ) async {
        cancelAuthorization()
        isAuthorizing = true
        errorMessage = nil
        pendingAuthorizationURL = nil

        do {
            let service = try await resolveServiceDescriptor(using: speaker)
            let householdID = try await speakerController.fetchHouseholdID(for: speaker)
            let session = try await musicServiceClient.beginAuthorization(
                service: service,
                householdID: householdID
            )

            pendingAuthorizationURL = session.registrationURL
            pendingAuthSession = session
            pendingAuthSpeaker = speaker
            onOpenURL(session.registrationURL)
            beginPollingAuthorization(session: session, speaker: speaker)
        } catch {
            isAuthorizing = false
            errorMessage = error.localizedDescription
        }
    }

    func cancelAuthorization() {
        authPollingTask?.cancel()
        authPollingTask = nil
        pendingAuthSession = nil
        pendingAuthSpeaker = nil
        isCheckingAuthorizationNow = false
        isAuthorizing = false
        pendingAuthorizationURL = nil
    }

    func pollAuthorizationImmediatelyIfNeeded() async {
        guard isAuthorizing,
              let session = pendingAuthSession,
              let speaker = pendingAuthSpeaker else {
            return
        }
        let finished = await checkAuthorizationOnce(session: session, speaker: speaker)
        if finished {
            authPollingTask?.cancel()
            authPollingTask = nil
        }
    }

    func disconnect() {
        cancelAuthorization()
        clearSearch()
        homeRefreshGeneration &+= 1
        homeRefreshTask?.cancel()
        homeRefreshTask = nil
        libraryRefreshGeneration &+= 1
        libraryRefreshTask?.cancel()
        libraryRefreshTask = nil
        exploreRefreshGeneration &+= 1
        exploreRefreshTask?.cancel()
        exploreRefreshTask = nil
        cachedRootBrowse = nil
        likedSongsTrackIDs = []
        playlistClassificationTask?.cancel()
        playlistClassificationTask = nil
        radarFetchTask?.cancel()
        radarFetchTask = nil
        personalRecommendationEnrichTask?.cancel()
        personalRecommendationEnrichTask = nil
        cancelBackgroundQueueAppend()
        pendingSubtitleEnrichIDs = []
        inFlightSubtitleEnrichIDs = []
        enrichedPersonalSubtitleIDs = []
        cachedFolderAccessOrder = []
        Task { [musicServiceClient] in
            await musicServiceClient.clearCachedCredentials(forServiceID: Self.netEaseServiceID)
        }
        isClassifyingFeaturedPlaylists = false
        featuredSections = []
        promotedPersonalItemIDs = []
        radarRecommendations = []
        featuredClassificationStatus = .idle
        var deleteErrorMessage: String?
        do {
            try keychainStore.deleteCredentials(forServiceID: Self.netEaseServiceID)
        } catch {
            deleteErrorMessage = error.localizedDescription
        }
        credentials = nil
        isAuthorized = false
        homeContent = MusicServiceHomeContent()
        homeLoadPhase = .idle
        libraryContent = MusicServiceLibraryContent()
        libraryLoadPhase = .idle
        exploreContent = MusicServiceExploreContent()
        exploreLoadPhase = .idle
        searchCategories = []
        cachedFolderItemsByID = [:]
        resolvedSonosAlbumIDByWebAlbumID = [:]
        nonPlayableContainerIDs = []
        favoriteStateByTrackID = [:]
        likedSongsPlaylistID = nil
        streamQuality = nil
        streamQualityActionTitle = nil
        isLoadingStreamQuality = false
        isSwitchingStreamQuality = false
        streamQualityError = nil
        cachedQualityAction = nil
        cachedQualityProbeItemID = nil
        sonosServiceAccountNickname = nil
        errorMessage = deleteErrorMessage
    }

    func loadSonosServiceAccountNickname(using speaker: SonosSpeaker) async {
        guard isAuthorized else {
            sonosServiceAccountNickname = nil
            return
        }
        let serviceTypeCode: Int
        if let service = try? await resolveServiceDescriptor(using: speaker) {
            serviceTypeCode = service.sonosServiceTypeCode
        } else {
            serviceTypeCode = (Int(Self.netEaseServiceID) ?? 165) * 256 + 7
        }
        let fetched = await speakerController.fetchMusicServiceAccountNickname(
            serviceTypeCode: serviceTypeCode,
            for: speaker
        )
        if let fetched, !fetched.isEmpty {
            sonosServiceAccountNickname = fetched
        }
    }

    // MARK: - 网易云 Sonos 流媒体音质切换

    func loadStreamQuality(using speaker: SonosSpeaker, nowPlayingResourceURI: String? = nil) async {
        guard isAuthorized, let currentCredentials = credentials else {
            streamQuality = nil
            streamQualityActionTitle = nil
            cachedQualityAction = nil
            streamQualityError = nil
            return
        }

        isLoadingStreamQuality = true
        streamQualityError = nil
        defer { isLoadingStreamQuality = false }

        do {
            let service = try await resolveServiceDescriptor(using: speaker)
            guard let probeItemID = try await resolveQualityProbeTrackID(
                service: service,
                credentials: credentials ?? currentCredentials,
                nowPlayingResourceURI: nowPlayingResourceURI
            ) else {
                streamQualityError = String(localized: "暂未找到可用于查询音质的网易云曲目，请先浏览或播放任意网易云歌曲后再试。")
                return
            }

            let extended = try await musicServiceClient.fetchExtendedMetadata(
                service: service,
                credentials: credentials ?? currentCredentials,
                itemID: probeItemID
            )
            applyRefreshedCredentials(extended.refreshedCredentials)

            guard let action = extended.relatedActions.first(where: \.isQualitySwitchAction) else {
                cachedQualityAction = nil
                streamQuality = nil
                streamQualityActionTitle = nil
                streamQualityError = String(localized: "当前网易云服务未返回音质切换选项。")
                return
            }

            cachedQualityProbeItemID = probeItemID
            cachedQualityAction = action
            streamQualityActionTitle = action.title
            streamQuality = NetEaseStreamQuality.infer(from: action)
        } catch MusicServiceClientError.authenticationRequired {
            disconnect()
            streamQualityError = MusicServiceClientError.authenticationRequired.localizedDescription
        } catch {
            if !error.isCancellation {
                streamQualityError = error.localizedDescription
            }
        }
    }

    func switchStreamQuality(
        to targetQuality: NetEaseStreamQuality? = nil,
        using speaker: SonosSpeaker,
        nowPlayingResourceURI: String? = nil
    ) async {
        if let targetQuality, let current = streamQuality, current == targetQuality {
            return
        }
        guard isAuthorized, let currentCredentials = credentials else { return }

        isSwitchingStreamQuality = true
        streamQualityError = nil
        defer { isSwitchingStreamQuality = false }

        do {
            let service = try await resolveServiceDescriptor(using: speaker)
            if cachedQualityAction == nil {
                await loadStreamQuality(using: speaker, nowPlayingResourceURI: nowPlayingResourceURI)
            }
            guard let action = cachedQualityAction else {
                if streamQualityError == nil {
                    streamQualityError = String(localized: "当前无法获取网易云音质切换指令。")
                }
                return
            }

            let refreshed = try await musicServiceClient.executeRelatedAction(
                action,
                service: service,
                credentials: credentials ?? currentCredentials
            )
            applyRefreshedCredentials(refreshed)

            // 切换后立即重新拉取扩展信息，确认服务端返回的最新音质状态与下一次切换链接。
            await loadStreamQuality(using: speaker, nowPlayingResourceURI: nowPlayingResourceURI)
        } catch MusicServiceClientError.authenticationRequired {
            disconnect()
            streamQualityError = MusicServiceClientError.authenticationRequired.localizedDescription
        } catch {
            if !error.isCancellation {
                streamQualityError = error.localizedDescription
            }
        }
    }

    private func resolveQualityProbeTrackID(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        nowPlayingResourceURI: String?
    ) async throws -> String? {
        if let uri = nowPlayingResourceURI,
           let liveID = Self.smapiTrackID(fromResourceURI: uri),
           !liveID.isEmpty {
            return liveID
        }
        if let cached = cachedQualityProbeItemID, !cached.isEmpty {
            return cached
        }
        for items in cachedFolderItemsByID.values {
            if let track = items.first(where: { !$0.isContainer && !$0.id.isEmpty }) {
                return track.id
            }
        }
        for items in searchResultsByCategory.values {
            if let track = items.first(where: { !$0.isContainer && !$0.id.isEmpty }) {
                return track.id
            }
        }
        // 若尚未浏览过任何曲目，自动从曲库首个歌单拉取一首曲目编号作为探测项。
        if let firstContainer = libraryContent.sections
            .flatMap(\.items)
            .first(where: { $0.isBrowsable && !$0.id.hasPrefix(Self.webCollectedAlbumIDPrefix) }) {
            let browse = try await musicServiceClient.browseMetadata(
                service: service,
                credentials: credentials,
                containerID: firstContainer.id,
                index: 0,
                count: 10
            )
            applyRefreshedCredentials(browse.refreshedCredentials)
            if let track = browse.items.first(where: { !$0.isContainer && !$0.id.isEmpty }) {
                return track.id
            }
        }
        // 兜底：若曲库为空，拉取首页推荐容器中的首曲。
        if let homeContainer = homeContent.featuredRecommendations.first(where: \.isBrowsable)
            ?? homeContent.personalRecommendations.first(where: \.isBrowsable) {
            let browse = try await musicServiceClient.browseMetadata(
                service: service,
                credentials: credentials,
                containerID: homeContainer.id,
                index: 0,
                count: 10
            )
            applyRefreshedCredentials(browse.refreshedCredentials)
            if let track = browse.items.first(where: { !$0.isContainer && !$0.id.isEmpty }) {
                return track.id
            }
        }
        return nil
    }

    private func cancelBackgroundQueueAppend() {
        playbackCoordinator.cancelBackgroundQueueAppend()
    }

    func playItem(
        _ item: MusicServiceItem,
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker,
        onQueueUpdated: (@MainActor () async -> Void)? = nil
    ) async -> Bool {
        errorMessage = nil
        let result = await playbackCoordinator.playItem(
            item,
            favorites: favorites,
            on: speaker,
            resolveService: { [self] in
                try await self.resolveServiceDescriptor(using: speaker)
            },
            resolvePlayableItem: { [self] item, service in
                try await self.resolvePlayableItemIfNeeded(item, service: service, using: speaker)
            },
            resolveContainerTracks: { [self] container in
                await self.resolvePlayableTracks(forContainer: container, using: speaker)
            },
            onQueueUpdated: onQueueUpdated
        )
        switch result {
        case .success(let started):
            return started
        case .failure(let error):
            errorMessage = String(localized: "播放「\(item.title)」失败：\(error.localizedDescription)")
            return false
        }
    }

    func playItems(
        _ items: [MusicServiceItem],
        title: String,
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker,
        onQueueUpdated: (@MainActor () async -> Void)? = nil
    ) async -> Bool {
        errorMessage = nil
        let result = await playbackCoordinator.playItems(
            items,
            favorites: favorites,
            on: speaker,
            resolveService: { [self] in
                try await self.resolveServiceDescriptor(using: speaker)
            },
            onQueueUpdated: onQueueUpdated
        )
        switch result {
        case .success(let started):
            return started
        case .failure(let error):
            errorMessage = String(localized: "播放「\(title)」失败：\(error.localizedDescription)")
            return false
        }
    }

    func enqueueItem(
        _ item: MusicServiceItem,
        favorites: [SonosFavorite],
        asNext: Bool = false,
        currentTrackNumber: Int = 0,
        queueTotalCount: Int = 0,
        isShuffleEnabled: Bool = false,
        on speaker: SonosSpeaker
    ) async -> Bool {
        errorMessage = nil
        let result = await playbackCoordinator.enqueueItem(
            item,
            favorites: favorites,
            asNext: asNext,
            currentTrackNumber: currentTrackNumber,
            queueTotalCount: queueTotalCount,
            isShuffleEnabled: isShuffleEnabled,
            on: speaker,
            resolveService: { [self] in
                try await self.resolveServiceDescriptor(using: speaker)
            },
            resolvePlayableItem: { [self] item, service in
                try await self.resolvePlayableItemIfNeeded(item, service: service, using: speaker)
            },
            resolveContainerTracks: { [self] container in
                await self.resolvePlayableTracks(forContainer: container, using: speaker)
            }
        )
        switch result {
        case .success(let added):
            return added
        case .failure(let error):
            if asNext {
                errorMessage = String(localized: "将「\(item.title)」设为下一首播放失败：\(error.localizedDescription)")
            } else {
                errorMessage = String(localized: "将「\(item.title)」加入队列失败：\(error.localizedDescription)")
            }
            return false
        }
    }

    private func resolvePlayableTracks(
        forContainer item: MusicServiceItem,
        using speaker: SonosSpeaker
    ) async -> [MusicServiceItem] {
        let cached = cachedItems(forFolderID: item.id).filter { !$0.isContainer && $0.canPlay }
        if !cached.isEmpty {
            return cached
        }
        guard let fetched = try? await fetchFolderItems(id: item.id, using: speaker) else {
            return []
        }
        return fetched.filter { !$0.isContainer && $0.canPlay }
    }

    func enqueueItems(
        _ items: [MusicServiceItem],
        title: String,
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker
    ) async -> Bool {
        errorMessage = nil
        let result = await playbackCoordinator.enqueueItems(
            items,
            favorites: favorites,
            on: speaker,
            resolveService: { [self] in
                try await self.resolveServiceDescriptor(using: speaker)
            }
        )
        switch result {
        case .success(let added):
            return added
        case .failure(let error):
            errorMessage = String(localized: "将「\(title)」加入队列失败：\(error.localizedDescription)")
            return false
        }
    }

    private func beginPollingAuthorization(
        session: MusicServiceAuthSession,
        speaker: SonosSpeaker
    ) {
        authPollingTask?.cancel()
        authPollingTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.authPollingTask = nil
                }
            }
            let maxAttempts = 90
            for _ in 0..<maxAttempts {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }

                let finished = await self.checkAuthorizationOnce(session: session, speaker: speaker)
                if finished {
                    return
                }
            }

            self.pendingAuthSession = nil
            self.pendingAuthSpeaker = nil
            self.isAuthorizing = false
            self.pendingAuthorizationURL = nil
            self.errorMessage = String(localized: "等待授权超时，请重新发起关联。")
        }
    }

    private func checkAuthorizationOnce(
        session: MusicServiceAuthSession,
        speaker: SonosSpeaker
    ) async -> Bool {
        guard isAuthorizing else { return true }
        guard !isCheckingAuthorizationNow else { return false }
        isCheckingAuthorizationNow = true
        defer { isCheckingAuthorizationNow = false }

        do {
            let result = try await musicServiceClient.pollAuthorizationToken(session: session)
            guard isAuthorizing else { return true }
            switch result {
            case .pending:
                return false
            case .expired:
                pendingAuthSession = nil
                pendingAuthSpeaker = nil
                isAuthorizing = false
                pendingAuthorizationURL = nil
                errorMessage = MusicServiceClientError.authorizationExpired.localizedDescription
                return true
            case .authorized(let newCredentials):
                try keychainStore.saveCredentials(newCredentials)
                await musicServiceClient.seedCredentials(newCredentials)
                credentials = newCredentials
                pendingAuthSession = nil
                pendingAuthSpeaker = nil
                isAuthorized = true
                isAuthorizing = false
                pendingAuthorizationURL = nil
                errorMessage = nil
                await refreshHome(using: speaker)
                return true
            }
        } catch is CancellationError {
            return true
        } catch let urlError as URLError {
            if urlError.code == .cancelled || Task.isCancelled {
                return true
            }
            return false
        } catch {
            guard !Task.isCancelled else { return true }
            pendingAuthSession = nil
            pendingAuthSpeaker = nil
            isAuthorizing = false
            pendingAuthorizationURL = nil
            errorMessage = error.localizedDescription
            return true
        }
    }

    private func startClassifyingFeaturedPlaylists(_ items: [MusicServiceItem]) {
        playlistClassificationTask?.cancel()
        playlistClassificationTask = nil

        guard items.count >= 4 else {
            featuredSections = []
            promotedPersonalItemIDs = []
            featuredClassificationStatus = .idle
            isClassifyingFeaturedPlaylists = false
            return
        }

        isClassifyingFeaturedPlaylists = true

        playlistClassificationTask = Task { [weak self] in
            guard let self else { return }
            let status = await self.playlistClassifier.classify(items: items) { [weak self] result in
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.promotedPersonalItemIDs = result.promotedPersonalItemIDs
                    self.featuredSections = result.sections
                    if let service = self.cachedService {
                        self.startEnrichingPersonalRecommendationSubtitles(service: service)
                    }
                }
            }
            if !Task.isCancelled {
                self.featuredClassificationStatus = status
                self.isClassifyingFeaturedPlaylists = false
            }
        }
    }

    private static let knownOfficialRadarIDs: [String] = [
        "3136952023", // 私人雷达
        "5442152550", // 会员雷达（黑胶专属）
        "5320167908", // 时光雷达
        "5362359247", // 乐迷雷达
        "5300458264", // 新歌雷达
        "5327906368", // 宝藏雷达
        "2829883282", // 华语私人雷达
        "2829816518", // 欧美私人雷达
        "2829896389", // 日系私人雷达
        "2829920189", // 韩系私人雷达
        "8819359201"  // 神秘雷达
    ]

    private func playlistSearchCategoryID() -> String {
        let keywords = ["playlist", "歌单"]
        if let matched = searchCategories.first(where: { category in
            let combined = "\(category.id.lowercased()) \(category.title.lowercased())"
            return keywords.contains { combined.contains($0) }
        }) {
            return matched.id
        }
        return "playlists"
    }

    private static func knownOfficialRadarRank(for itemID: String) -> Int? {
        let digitTokens = itemID.split { !$0.isNumber }.map(String.init)
        for token in digitTokens {
            if let rank = knownOfficialRadarIDs.firstIndex(of: token) {
                return rank
            }
        }
        return nil
    }

    private func startFetchingOfficialRadarPlaylists(service: MusicServiceDescriptor) {
        radarFetchTask?.cancel()
        radarFetchTask = nil

        guard let currentCredentials = credentials else { return }
        let categoryID = playlistSearchCategoryID()

        radarFetchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.radarFetchTask = nil
                }
            }

            do {
                let result = try await self.musicServiceClient.search(
                    service: service,
                    credentials: currentCredentials,
                    categoryID: categoryID,
                    term: "雷达",
                    index: 0,
                    count: 30
                )
                guard !Task.isCancelled else { return }
                self.applyRefreshedCredentials(result.refreshedCredentials)

                let candidates = result.items
                    .filter(\.isBrowsable)
                    .map(self.resolvedItem)
                guard !candidates.isEmpty else { return }

                var knownRadars: [(rank: Int, item: MusicServiceItem)] = []
                var remainingCandidates: [MusicServiceItem] = []
                var seenIDs = Set<String>()

                for item in candidates where seenIDs.insert(item.id).inserted {
                    if let rank = Self.knownOfficialRadarRank(for: item.id) {
                        knownRadars.append((rank: rank, item: item))
                    } else {
                        remainingCandidates.append(item)
                    }
                }

                let orderedKnown = knownRadars
                    .sorted { $0.rank < $1.rank }
                    .map(\.item)

                if !orderedKnown.isEmpty {
                    self.radarRecommendations = orderedKnown
                    self.syncPinnedPlaylists(with: orderedKnown)
                    self.startEnrichingPersonalRecommendationSubtitles(service: service)
                }

                guard !remainingCandidates.isEmpty else { return }
                let modelMatchedIDs = await self.playlistClassifier.filterOfficialRadarPlaylists(
                    items: remainingCandidates
                )
                guard !Task.isCancelled else { return }

                let modelMatchedSet = Set(modelMatchedIDs)
                let extraRadars = remainingCandidates.filter { modelMatchedSet.contains($0.id) }
                let combined = orderedKnown + extraRadars
                if combined != self.radarRecommendations {
                    self.radarRecommendations = combined
                    self.syncPinnedPlaylists(with: combined)
                    self.startEnrichingPersonalRecommendationSubtitles(service: service)
                }
            } catch is CancellationError {
                return
            } catch {
                // 后台补充雷达歌单失败时静默忽略，不影响首页正常展示
            }
        }
    }

    private static func needsArtistSummarySubtitle(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable, !item.isPersonalFM else { return false }
        return item.isDailyRecommendation
            || item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func cacheFolderItems(_ items: [MusicServiceItem], forKey key: String) {
        cachedFolderItemsByID[key] = items
        if let existingIndex = cachedFolderAccessOrder.firstIndex(of: key) {
            cachedFolderAccessOrder.remove(at: existingIndex)
        }
        cachedFolderAccessOrder.append(key)

        let protectedID = resolvedLikedSongsPlaylistID
        while cachedFolderItemsByID.count > maxCachedFolderEntries,
              let evictIndex = cachedFolderAccessOrder.firstIndex(where: { $0 != protectedID }) {
            let evictedKey = cachedFolderAccessOrder.remove(at: evictIndex)
            cachedFolderItemsByID.removeValue(forKey: evictedKey)
        }
    }

    private func startEnrichingPersonalRecommendationSubtitles(
        service: MusicServiceDescriptor
    ) {
        let candidates = displayPersonalRecommendations.filter { item in
            Self.needsArtistSummarySubtitle(item)
                && !enrichedPersonalSubtitleIDs.contains(item.id)
                && !inFlightSubtitleEnrichIDs.contains(item.id)
                && !pendingSubtitleEnrichIDs.contains(item.id)
        }
        for item in candidates {
            pendingSubtitleEnrichIDs.append(item.id)
        }
        guard !pendingSubtitleEnrichIDs.isEmpty else { return }
        // 若已有补全任务在运行，直接复用其消费循环，避免一次刷新内反复打断重启
        guard personalRecommendationEnrichTask == nil else { return }

        let maxConcurrentEnrichments = 3
        personalRecommendationEnrichTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.inFlightSubtitleEnrichIDs = []
                if !Task.isCancelled {
                    self.personalRecommendationEnrichTask = nil
                }
            }

            while !Task.isCancelled {
                guard let currentCredentials = self.credentials else { return }
                var batchIDs: [String] = []
                while batchIDs.count < maxConcurrentEnrichments, !self.pendingSubtitleEnrichIDs.isEmpty {
                    let nextID = self.pendingSubtitleEnrichIDs.removeFirst()
                    guard !self.enrichedPersonalSubtitleIDs.contains(nextID),
                          !self.inFlightSubtitleEnrichIDs.contains(nextID) else {
                        continue
                    }
                    self.inFlightSubtitleEnrichIDs.insert(nextID)
                    batchIDs.append(nextID)
                }
                guard !batchIDs.isEmpty else { break }

                let client = self.musicServiceClient
                await withTaskGroup(of: (id: String, result: Result<MusicServiceBrowseResult, Error>).self) { group in
                    for itemID in batchIDs {
                        group.addTask {
                            do {
                                let result = try await client.browseMetadata(
                                    service: service,
                                    credentials: currentCredentials,
                                    containerID: itemID
                                )
                                return (itemID, .success(result))
                            } catch {
                                return (itemID, .failure(error))
                            }
                        }
                    }

                    for await outcome in group {
                        self.inFlightSubtitleEnrichIDs.remove(outcome.id)
                        guard !Task.isCancelled else { continue }
                        switch outcome.result {
                        case .success(let result):
                            self.applyRefreshedCredentials(result.refreshedCredentials)
                            self.recordContainerPlayability(for: outcome.id, children: result.items)
                            let resolved = result.items.map(self.resolvedItem)
                            self.cacheFolderItems(resolved, forKey: outcome.id)
                            self.enrichedPersonalSubtitleIDs.insert(outcome.id)
                            if let summary = Self.recommendationArtistSummary(from: resolved) {
                                self.updatePersonalRecommendationSubtitle(id: outcome.id, subtitle: summary)
                            }
                        case .failure(MusicServiceClientError.authenticationRequired):
                            group.cancelAll()
                            self.disconnect()
                            return
                        case .failure:
                            continue
                        }
                    }
                }
            }
        }
    }

    private func updatePersonalRecommendationSubtitle(id: String, subtitle: String) {
        var updatedItem: MusicServiceItem?

        if let index = homeContent.personalRecommendations.firstIndex(where: { $0.id == id }) {
            let updated = homeContent.personalRecommendations[index].withSubtitle(subtitle)
            homeContent.personalRecommendations[index] = updated
            updatedItem = updated
        }

        if let index = radarRecommendations.firstIndex(where: { $0.id == id }) {
            let updated = radarRecommendations[index].withSubtitle(subtitle)
            radarRecommendations[index] = updated
            updatedItem = updated
        }

        if let index = homeContent.featuredRecommendations.firstIndex(where: { $0.id == id }) {
            let updated = homeContent.featuredRecommendations[index].withSubtitle(subtitle)
            homeContent.featuredRecommendations[index] = updated
            updatedItem = updated
        }

        if let updatedItem {
            syncPinnedPlaylists(with: [updatedItem])
        }
    }

    static func recommendationArtistSummary(
        from items: [MusicServiceItem],
        limit: Int = 5
    ) -> String? {
        guard limit > 0 else { return nil }
        var uniqueArtists: [String] = []
        var seenArtists: Set<String> = []
        var hasMoreArtists = false

        for item in items where !item.isContainer {
            for artistName in item.artistNames {
                guard seenArtists.insert(artistName).inserted else { continue }
                if uniqueArtists.count < limit {
                    uniqueArtists.append(artistName)
                } else {
                    hasMoreArtists = true
                    break
                }
            }
            if hasMoreArtists {
                break
            }
        }

        guard !uniqueArtists.isEmpty else { return nil }
        let joined = uniqueArtists.joined(separator: "、")
        return hasMoreArtists ? String(localized: "\(joined) 以及其他") : joined
    }

    private func applyRefreshedCredentials(_ refreshed: MusicServiceCredentials?) {
        guard let refreshed else { return }
        if credentials != refreshed {
            credentials = refreshed
        }
    }

    private func loadSearchCategories(service: MusicServiceDescriptor) async {
        guard let currentCredentials = credentials else { return }
        do {
            let result = try await musicServiceClient.fetchSearchCategories(
                service: service,
                credentials: currentCredentials
            )
            applyRefreshedCredentials(result.refreshedCredentials)
            let sanitized = Self.sanitizedSearchCategories(result.categories)
            if !sanitized.isEmpty {
                searchCategories = sanitized
            }
        } catch {
            // 某些音乐服务可能不暴露 search 元数据容器，搜索时自动回退
        }
    }

    private static func sanitizedSearchCategories(
        _ categories: [MusicServiceSearchCategory]
    ) -> [MusicServiceSearchCategory] {
        var seenIDs: Set<String> = []
        let deduplicated = categories.filter { category in
            let normalizedID = category.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalizedID.isEmpty else { return false }
            return seenIDs.insert(normalizedID).inserted
        }

        let withoutAggregateAll = deduplicated.filter { category in
            let normalizedID = category.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalizedTitle = category.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalizedID != "all" && normalizedTitle != "all" && normalizedTitle != "全部"
        }

        return withoutAggregateAll.isEmpty ? deduplicated : withoutAggregateAll
    }

    private func buildHomeContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor,
        speaker: SonosSpeaker
    ) async throws -> MusicServiceHomeContent {
        try await catalogBuilder.buildHomeContent(
            from: rootItems,
            service: service,
            initialCredentials: credentials,
            onRefreshedCredentials: { [weak self] refreshed in
                await self?.applyRefreshedCredentials(refreshed)
            }
        )
    }

    private func buildLibraryContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor
    ) async throws -> MusicServiceLibraryContent {
        guard let currentCredentials = credentials else {
            return MusicServiceLibraryContent()
        }
        return try await catalogBuilder.buildLibraryContent(
            from: rootItems,
            service: service,
            initialCredentials: currentCredentials,
            onRefreshedCredentials: { [weak self] refreshed in
                await self?.applyRefreshedCredentials(refreshed)
            }
        )
    }

    private func buildExploreContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor
    ) async throws -> MusicServiceExploreContent {
        guard let currentCredentials = credentials else {
            return MusicServiceExploreContent()
        }
        return try await catalogBuilder.buildExploreContent(
            from: rootItems,
            service: service,
            initialCredentials: currentCredentials,
            onRefreshedCredentials: { [weak self] refreshed in
                await self?.applyRefreshedCredentials(refreshed)
            }
        )
    }

    private func resolveServiceDescriptor(using speaker: SonosSpeaker) async throws -> MusicServiceDescriptor {
        if let cachedService {
            return cachedService
        }
        let descriptor = try await speakerController.fetchNetEaseServiceDescriptor(for: speaker)
        cachedService = descriptor
        return descriptor
    }
}
