import Foundation

/// 网易云 Sonos 目录构建服务：将 SMAPI 根目录与子容器按规则整理为首页、资料库与发现页内容。
/// 每次并发浏览均通过 `onRefreshedCredentials` 及时回传刷新后的凭证，本身不持有可变业务状态。
struct NetEaseCatalogBuilder: Sendable {
    let musicServiceClient: SonosMusicServiceClient

    func buildHomeContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor,
        initialCredentials: MusicServiceCredentials?,
        onRefreshedCredentials: @Sendable (MusicServiceCredentials) async -> Void
    ) async throws -> MusicServiceHomeContent {
        var personal: [MusicServiceItem] = []
        var featured: [MusicServiceItem] = []
        var expandableFeaturedContainers: [MusicServiceItem] = []
        var otherContainers: [MusicServiceItem] = []

        for item in rootItems {
            if isPersonalRecommendation(item) {
                appendUnique(item, to: &personal)
            } else if isFeaturedRecommendationContainer(item) {
                expandableFeaturedContainers.append(item)
            } else if item.isContainer {
                otherContainers.append(item)
            }
        }

        // 如果根目录包含“推荐/精选推荐/发现”等分组目录，展开其子项以填充首页卡片
        if var activeCredentials = initialCredentials, !expandableFeaturedContainers.isEmpty {
            for container in expandableFeaturedContainers {
                try Task.checkCancellation()
                let children: MusicServiceBrowseResult
                do {
                    children = try await musicServiceClient.browseMetadata(
                        service: service,
                        credentials: activeCredentials,
                        containerID: container.id,
                        index: 0,
                        count: 50
                    )
                } catch MusicServiceClientError.authenticationRequired {
                    throw MusicServiceClientError.authenticationRequired
                } catch where error.isCancellation {
                    throw error
                } catch {
                    appendUnique(container, to: &featured)
                    continue
                }
                if let refreshed = children.refreshedCredentials {
                    activeCredentials = refreshed
                    await onRefreshedCredentials(refreshed)
                }

                if children.items.isEmpty {
                    appendUnique(container, to: &featured)
                    continue
                }

                for child in children.items {
                    if isPersonalRecommendation(child) {
                        appendUnique(child, to: &personal)
                    } else if isFeaturedRecommendationContainer(child), child.isBrowsable {
                        try Task.checkCancellation()
                        do {
                            let nested = try await musicServiceClient.browseMetadata(
                                service: service,
                                credentials: activeCredentials,
                                containerID: child.id,
                                index: 0,
                                count: 50
                            )
                            if let refreshed = nested.refreshedCredentials {
                                activeCredentials = refreshed
                                await onRefreshedCredentials(refreshed)
                            }
                            for nestedItem in nested.items {
                                if isPersonalRecommendation(nestedItem) {
                                    appendUnique(nestedItem, to: &personal)
                                } else {
                                    appendUnique(nestedItem, to: &featured)
                                }
                            }
                        } catch MusicServiceClientError.authenticationRequired {
                            throw MusicServiceClientError.authenticationRequired
                        } catch where error.isCancellation {
                            throw error
                        } catch {
                            appendUnique(child, to: &featured)
                        }
                    } else {
                        appendUnique(child, to: &featured)
                    }
                }
            }
        }

        // 如果精选推荐仍为空，则使用根目录其余容器作为兜底展示
        if featured.isEmpty {
            for item in otherContainers {
                appendUnique(item, to: &featured)
            }
        }

        let sortedPersonal = personal.enumerated()
            .sorted { lhs, rhs in
                let leftRank = personalRecommendationRank(lhs.element)
                let rightRank = personalRecommendationRank(rhs.element)
                if leftRank != rightRank {
                    return leftRank < rightRank
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        return MusicServiceHomeContent(
            personalRecommendations: sortedPersonal,
            featuredRecommendations: featured
        )
    }

    func buildLibraryContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor,
        initialCredentials: MusicServiceCredentials,
        onRefreshedCredentials: @Sendable (MusicServiceCredentials) async -> Void
    ) async throws -> MusicServiceLibraryContent {
        var activeCredentials = initialCredentials

        // 先区分「我的音乐 / 音乐库」父目录与根目录下的个人收藏分组；
        // 根目录中的通用「播客 / 主播电台 / 歌手 / 歌单」属于发现页分类，不能混入音乐库。
        var libraryParentContainers: [MusicServiceItem] = []
        var rootPersonalSectionContainers: [MusicServiceItem] = []
        var candidateContainers: [MusicServiceItem] = []
        var directPlayableItems: [MusicServiceItem] = []

        for item in rootItems {
            if isPersonalRecommendation(item) || isFeaturedRecommendationContainer(item) {
                continue
            }
            if isLibraryRootContainer(item) {
                libraryParentContainers.append(item)
            } else if isPersonalRootLibrarySectionContainer(item) {
                rootPersonalSectionContainers.append(item)
            }
        }

        // 优先展开「我的音乐 / Library」聚合目录的子项
        let parentExpansion = try await expandParentContainers(
            libraryParentContainers,
            service: service,
            activeCredentials: &activeCredentials,
            onRefreshedCredentials: onRefreshedCredentials
        ) { child in
            if child.isBrowsable {
                if child.canPlay && classifyLibrarySectionKind(child, insideLibraryRoot: true) == .other {
                    appendUnique(child, to: &directPlayableItems)
                } else {
                    appendUnique(child, to: &candidateContainers)
                }
            }
        }

        if !libraryParentContainers.isEmpty,
           parentExpansion.succeededCount == 0,
           rootPersonalSectionContainers.isEmpty,
           let parentFetchError = parentExpansion.firstError {
            throw parentFetchError
        }

        // 补充根目录中明确带有个人归属标识（如「我创建的歌单」「我收藏的播客」）的分组
        for item in rootPersonalSectionContainers {
            appendUnique(item, to: &candidateContainers)
        }

        let hasLibraryRoot = !libraryParentContainers.isEmpty

        // 并行加载各个分组下的子项
        let browsedContainers = try await browseContainersConcurrently(
            candidateContainers,
            service: service,
            activeCredentials: &activeCredentials,
            onRefreshedCredentials: onRefreshedCredentials
        )

        var fetchedSections: [(index: Int, section: MusicServiceLibrarySection)] = []
        var fallbackPlayableCards: [MusicServiceItem] = directPlayableItems

        for outcome in browsedContainers {
            var children = outcome.items
            guard !children.isEmpty else { continue }

            // 如果子项都是单曲而非子容器，说明该目录本身是一个可直接展示的歌单卡片（如「我喜欢的音乐」）
            let containsSubContainers = children.contains { $0.isContainer }
            if !containsSubContainers && outcome.container.canPlay {
                appendUnique(outcome.container, to: &fallbackPlayableCards)
                continue
            }

            let kind = classifyLibrarySectionKind(outcome.container, insideLibraryRoot: hasLibraryRoot)

            // 仅当容器本身不是个人收藏目录（例如通用「播客 / 电台」分组）且其子项中存在无封面的个人收藏子目录时才下钻一层，
            // 且只有下钻后的内容仍为播客频道容器（而非单期节目单曲）时才采用，避免误钻进某个播客频道内部。
            if kind == .collectedPodcasts,
               !hasPersonalOwnershipKeyword(outcome.container),
               let personalPodcastFolder = children.first(where: { isPersonalPodcastSubcontainer($0) }) {
                if let nested = try? await musicServiceClient.browseMetadata(
                    service: service,
                    credentials: activeCredentials,
                    containerID: personalPodcastFolder.id,
                    index: 0,
                    count: 100
                ) {
                    if let refreshed = nested.refreshedCredentials {
                        activeCredentials = refreshed
                        await onRefreshedCredentials(refreshed)
                    }
                    if nested.items.contains(where: \.isContainer) {
                        children = nested.items
                    }
                }
            }

            // 「我收藏的播客」只展示播客频道（容器），不展示单期节目（音频条目）
            if kind == .collectedPodcasts {
                let channels = children.filter(\.isContainer)
                guard !channels.isEmpty else { continue }
                children = channels
            }

            guard !children.isEmpty else { continue }

            let normalizedChildren: [MusicServiceItem]
            if kind == .collectedArtists {
                normalizedChildren = children.map { child in
                    if child.isArtist {
                        return child
                    }
                    return MusicServiceItem(
                        id: child.id,
                        title: child.title,
                        subtitle: child.subtitle,
                        artist: child.artist,
                        album: child.album,
                        artistID: child.artistID,
                        albumID: child.albumID,
                        artworkURL: child.artworkURL,
                        itemType: "artist",
                        isContainer: child.isContainer,
                        canPlay: child.canPlay,
                        canEnumerate: child.canEnumerate,
                        durationSeconds: child.durationSeconds,
                        mimeType: child.mimeType,
                        isFavorite: child.isFavorite
                    )
                }
            } else {
                normalizedChildren = children
            }

            let section = MusicServiceLibrarySection(
                id: outcome.container.id,
                title: kind.displayTitle ?? outcome.container.title,
                kind: kind,
                items: normalizedChildren
            )
            fetchedSections.append((outcome.index, section))
        }

        // 按设计稿顺序排序，并合并同一标准分组类型（避免重复 section）
        let sortedRaw = fetchedSections.sorted { lhs, rhs in
            if lhs.section.kind.sortOrder != rhs.section.kind.sortOrder {
                return lhs.section.kind.sortOrder < rhs.section.kind.sortOrder
            }
            return lhs.index < rhs.index
        }

        var orderedSections: [MusicServiceLibrarySection] = []
        for entry in sortedRaw {
            let section = entry.section
            if section.kind != .other,
               let existingIndex = orderedSections.firstIndex(where: { $0.kind == section.kind }) {
                for item in section.items {
                    appendUnique(item, to: &orderedSections[existingIndex].items)
                }
            } else {
                orderedSections.append(section)
            }
        }

        // 若「我的音乐」下未直接提供收藏播客，则检查根目录下「播客 / 电台」内是否存在明确标示为个人收藏/订阅的子目录
        if !orderedSections.contains(where: { $0.kind == .collectedPodcasts }) {
            let rootPodcastContainers = rootItems.filter { item in
                item.isBrowsable
                    && !isLibraryRootContainer(item)
                    && !isPersonalRootLibrarySectionContainer(item)
                    && ["播客", "电台", "podcast", "radio", "dj"].contains(where: {
                        item.title.lowercased().contains($0) || item.id.lowercased().contains($0)
                    })
            }

            for container in rootPodcastContainers {
                guard let children = try? await musicServiceClient.browseMetadata(
                    service: service,
                    credentials: activeCredentials,
                    containerID: container.id,
                    index: 0,
                    count: 50
                ) else { continue }
                if let refreshed = children.refreshedCredentials {
                    activeCredentials = refreshed
                    await onRefreshedCredentials(refreshed)
                }

                guard let personalPodcastFolder = children.items.first(where: { isPersonalPodcastSubcontainer($0) }),
                      let collected = try? await musicServiceClient.browseMetadata(
                        service: service,
                        credentials: activeCredentials,
                        containerID: personalPodcastFolder.id,
                        index: 0,
                        count: 100
                      ) else {
                    continue
                }
                if let refreshed = collected.refreshedCredentials {
                    activeCredentials = refreshed
                    await onRefreshedCredentials(refreshed)
                }

                let podcastChannels = collected.items.filter(\.isContainer)
                guard !podcastChannels.isEmpty else { continue }

                orderedSections.append(
                    MusicServiceLibrarySection(
                        id: personalPodcastFolder.id,
                        title: MusicServiceLibrarySectionKind.collectedPodcasts.displayTitle ?? String(localized: "我喜爱的播客"),
                        kind: .collectedPodcasts,
                        items: podcastChannels
                    )
                )
                orderedSections.sort { $0.kind.sortOrder < $1.kind.sortOrder }
                break
            }
        }

        // 若有独立的「我喜欢的音乐」等直接可播歌单，前置到「我创建的歌单」或新建分组
        if !fallbackPlayableCards.isEmpty {
            if let createdIndex = orderedSections.firstIndex(where: { $0.kind == .createdPlaylists }) {
                var merged = fallbackPlayableCards
                for item in orderedSections[createdIndex].items {
                    appendUnique(item, to: &merged)
                }
                orderedSections[createdIndex].items = merged
            } else {
                orderedSections.insert(
                    MusicServiceLibrarySection(
                        id: "library-created-playlists",
                        title: MusicServiceLibrarySectionKind.createdPlaylists.displayTitle ?? String(localized: "我创建的歌单"),
                        kind: .createdPlaylists,
                        items: fallbackPlayableCards
                    ),
                    at: 0
                )
            }
        }

        try Task.checkCancellation()
        return MusicServiceLibraryContent(sections: orderedSections)
    }

    func buildExploreContent(
        from rootItems: [MusicServiceItem],
        service: MusicServiceDescriptor,
        initialCredentials: MusicServiceCredentials,
        onRefreshedCredentials: @Sendable (MusicServiceCredentials) async -> Void
    ) async throws -> MusicServiceExploreContent {
        var activeCredentials = initialCredentials
        var exploreParentContainers: [MusicServiceItem] = []
        var candidateContainers: [MusicServiceItem] = []

        for item in rootItems {
            if isPersonalRecommendation(item)
                || isLibraryRootContainer(item)
                || isPersonalRootLibrarySectionContainer(item) {
                continue
            }

            if item.isBrowsable && classifyExploreSectionKind(item) != .other {
                appendUnique(item, to: &candidateContainers)
            } else if isExploreRootContainer(item) {
                exploreParentContainers.append(item)
            } else if item.isBrowsable && !isFeaturedRecommendationContainer(item) {
                appendUnique(item, to: &candidateContainers)
            }
        }

        // 若根目录存在「发现 / Explore」聚合目录，展开其子容器以提取播客、电台、排行榜、分类等分组
        let parentExpansion = try await expandParentContainers(
            exploreParentContainers,
            service: service,
            activeCredentials: &activeCredentials,
            onRefreshedCredentials: onRefreshedCredentials
        ) { child in
            guard child.isBrowsable,
                  !isPersonalRecommendation(child),
                  !isLibraryRootContainer(child),
                  !isPersonalRootLibrarySectionContainer(child),
                  !isPersonalPodcastSubcontainer(child) else {
                return
            }
            if classifyExploreSectionKind(child) != .other || !isFeaturedRecommendationContainer(child) {
                appendUnique(child, to: &candidateContainers)
            }
        }

        if !exploreParentContainers.isEmpty,
           parentExpansion.succeededCount == 0,
           candidateContainers.isEmpty,
           let parentFetchError = parentExpansion.firstError {
            throw parentFetchError
        }

        let browsedContainers = try await browseContainersConcurrently(
            candidateContainers,
            service: service,
            activeCredentials: &activeCredentials,
            onRefreshedCredentials: onRefreshedCredentials
        )

        var fetchedSections: [(index: Int, section: MusicServiceExploreSection)] = []
        for outcome in browsedContainers {
            let children = outcome.items.filter { child in
                !isPersonalPodcastSubcontainer(child)
                    && !isPersonalRootLibrarySectionContainer(child)
            }
            guard !children.isEmpty else { continue }

            let kind = classifyExploreSectionKind(outcome.container)
            let normalizedItems: [MusicServiceItem] = if kind == .radio {
                children.map { $0.asProgrammedRadio() }
            } else {
                children
            }
            let section = MusicServiceExploreSection(
                id: outcome.container.id,
                title: kind.displayTitle ?? outcome.container.title,
                kind: kind,
                items: normalizedItems
            )
            fetchedSections.append((outcome.index, section))
        }

        let sortedRaw = fetchedSections.sorted { lhs, rhs in
            if lhs.section.kind.sortOrder != rhs.section.kind.sortOrder {
                return lhs.section.kind.sortOrder < rhs.section.kind.sortOrder
            }
            return lhs.index < rhs.index
        }

        var orderedSections: [MusicServiceExploreSection] = []
        for entry in sortedRaw {
            let section = entry.section
            if section.kind != .other,
               let existingIndex = orderedSections.firstIndex(where: { $0.kind == section.kind }) {
                for item in section.items {
                    appendUnique(item, to: &orderedSections[existingIndex].items)
                }
            } else {
                orderedSections.append(section)
            }
        }

        try Task.checkCancellation()
        return MusicServiceExploreContent(sections: orderedSections)
    }

    // MARK: - 分类与判定规则

    private func personalRecommendationRank(_ item: MusicServiceItem) -> Int {
        if item.isDailyRecommendation {
            return 0
        }
        let normalizedTitle = item.title.lowercased()
        let normalizedID = item.id.lowercased()
        let fmKeywords = ["私人fm", "私人 fm", "private fm", "漫游", "fm"]
        if fmKeywords.contains(where: { normalizedTitle.contains($0) || normalizedID.contains($0) }) || item.isDirectPlayOnly {
            return 1
        }
        return 2
    }

    private func isPersonalRecommendation(_ item: MusicServiceItem) -> Bool {
        if item.isDailyRecommendation || item.isPersonalFM {
            return true
        }
        return item.isDirectPlayOnly && item.itemType.lowercased() == "stream"
    }

    private func isFeaturedRecommendationContainer(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable, !item.canPlay else { return false }
        let normalizedTitle = item.title.lowercased()
        let normalizedID = item.id.lowercased()
        let keywords = ["推荐", "精选", "发现", "recommend", "discover", "featured"]
        return keywords.contains(where: { normalizedTitle.contains($0) || normalizedID.contains($0) })
    }

    private func isLibraryRootContainer(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable, !item.canPlay else { return false }
        let normalizedTitle = item.title.lowercased()
        let normalizedID = item.id.lowercased()
        let exactOrParentKeywords = [
            "我的音乐", "音乐库", "我的收藏", "个人中心", "library", "my music", "my library"
        ]
        if exactOrParentKeywords.contains(where: { normalizedTitle.contains($0) || normalizedID.contains($0) }) {
            return true
        }
        return normalizedTitle == "我的" || normalizedID == "my" || normalizedID == "mine"
    }

    /// 根目录下的音乐库分组必须明确带有个人归属标识，避免把发现页的「播客 / 主播电台 / 歌手」误当成个人收藏。
    private func isPersonalRootLibrarySectionContainer(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable else { return false }
        let kind = classifyLibrarySectionKind(item, insideLibraryRoot: false)
        guard kind != .other else { return false }
        return hasPersonalOwnershipKeyword(item)
    }

    private func hasPersonalOwnershipKeyword(_ item: MusicServiceItem) -> Bool {
        let combined = "\(item.title.lowercased()) \(item.id.lowercased())"
        let ownershipKeywords = [
            "我", "收藏", "订阅", "关注", "创建", "自建",
            "my", "created", "collected", "subscribed", "favorite", "followed", "user"
        ]
        return ownershipKeywords.contains(where: { combined.contains($0) })
    }

    private func isPersonalPodcastSubcontainer(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable, !item.canPlay else { return false }
        let combined = "\(item.title.lowercased()) \(item.id.lowercased())"
        let hasOwnership = ["收藏", "订阅", "我的", "subscribed", "collected", "favorite", "my"].contains {
            combined.contains($0)
        }
        let hasPodcast = ["播客", "电台", "podcast", "radio", "dj"].contains {
            combined.contains($0)
        }
        let isEpisodeFolder = ["节目", "声音", "episode", "program", "track"].contains {
            combined.contains($0)
        }
        return hasOwnership && hasPodcast && !isEpisodeFolder
    }

    private func classifyLibrarySectionKind(
        _ item: MusicServiceItem,
        insideLibraryRoot: Bool
    ) -> MusicServiceLibrarySectionKind {
        let normalizedTitle = item.title.lowercased()
        let normalizedID = item.id.lowercased()
        let combined = "\(normalizedTitle) \(normalizedID)"

        if ["创建", "自建", "created", "my playlist", "我的歌单"].contains(where: { combined.contains($0) }) {
            return .createdPlaylists
        }
        if ["收藏的歌单", "收藏歌单", "subscribed playlist", "collected playlist", "favorite playlist"].contains(where: { combined.contains($0) }) {
            return .collectedPlaylists
        }
        if insideLibraryRoot && combined.contains("收藏") && combined.contains("歌单") {
            return .collectedPlaylists
        }
        let isEpisodeFolder = ["节目", "声音", "episode", "program"].contains { combined.contains($0) }
        if !isEpisodeFolder,
           ["播客", "电台", "podcast", "radio", "dj"].contains(where: { combined.contains($0) }) {
            if insideLibraryRoot || hasPersonalOwnershipKeyword(item) {
                return .collectedPodcasts
            }
        }
        if ["艺术家", "歌手", "艺人", "artist", "singer"].contains(where: { combined.contains($0) }) {
            if insideLibraryRoot || hasPersonalOwnershipKeyword(item) {
                return .collectedArtists
            }
        }
        return .other
    }

    private func isExploreRootContainer(_ item: MusicServiceItem) -> Bool {
        guard item.isBrowsable, !item.canPlay else { return false }
        let combined = "\(item.title.lowercased()) \(item.id.lowercased())"
        let keywords = ["发现", "探索", "广场", "explore", "discover", "browse"]
        return keywords.contains(where: { combined.contains($0) })
    }

    private func classifyExploreSectionKind(_ item: MusicServiceItem) -> MusicServiceExploreSectionKind {
        let combined = "\(item.title.lowercased()) \(item.id.lowercased())"

        if ["播客", "podcast", "有声", "audiobook"].contains(where: { combined.contains($0) }) {
            return .podcasts
        }
        if ["电台", "调频", "radio", "dj"].contains(where: { combined.contains($0) }) {
            return .radio
        }
        if ["排行", "榜单", "热歌榜", "飙升榜", "chart", "top", "rank", "billboard"].contains(where: { combined.contains($0) }) {
            return .charts
        }
        if ["分类", "曲风", "流派", "风格", "场景", "语种", "歌单广场", "全部歌单", "category", "categories", "genre", "style", "mood", "tag"].contains(where: { combined.contains($0) }) {
            return .categories
        }
        return .other
    }

    // MARK: - 并发容器浏览助手

    private func expandParentContainers(
        _ parents: [MusicServiceItem],
        service: MusicServiceDescriptor,
        activeCredentials: inout MusicServiceCredentials,
        onRefreshedCredentials: @Sendable (MusicServiceCredentials) async -> Void,
        onChild: (MusicServiceItem) -> Void
    ) async throws -> (succeededCount: Int, firstError: Error?) {
        var firstError: Error?
        var succeededCount = 0
        for parent in parents {
            try Task.checkCancellation()
            do {
                let children = try await musicServiceClient.browseMetadata(
                    service: service,
                    credentials: activeCredentials,
                    containerID: parent.id,
                    index: 0,
                    count: 100
                )
                succeededCount += 1
                if let refreshed = children.refreshedCredentials {
                    activeCredentials = refreshed
                    await onRefreshedCredentials(refreshed)
                }
                for child in children.items {
                    onChild(child)
                }
            } catch MusicServiceClientError.authenticationRequired {
                throw MusicServiceClientError.authenticationRequired
            } catch where error.isCancellation {
                throw error
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }
        return (succeededCount, firstError)
    }

    private func browseContainersConcurrently(
        _ containers: [MusicServiceItem],
        service: MusicServiceDescriptor,
        activeCredentials: inout MusicServiceCredentials,
        onRefreshedCredentials: @Sendable (MusicServiceCredentials) async -> Void
    ) async throws -> [(index: Int, container: MusicServiceItem, items: [MusicServiceItem])] {
        let initialCredentials = activeCredentials
        var results: [(index: Int, container: MusicServiceItem, items: [MusicServiceItem])] = []
        var succeededCount = 0
        var failedCount = 0
        var firstError: Error?
        var encounteredAuthError = false
        var encounteredCancellation = false

        await withTaskGroup(
            of: (index: Int, container: MusicServiceItem, result: Result<MusicServiceBrowseResult, Error>).self
        ) { group in
            for (index, container) in containers.enumerated() {
                group.addTask { [musicServiceClient] in
                    do {
                        let result = try await musicServiceClient.browseMetadata(
                            service: service,
                            credentials: initialCredentials,
                            containerID: container.id,
                            index: 0,
                            count: 100
                        )
                        return (index, container, .success(result))
                    } catch {
                        return (index, container, .failure(error))
                    }
                }
            }

            for await outcome in group {
                switch outcome.result {
                case .success(let response):
                    succeededCount += 1
                    if let refreshed = response.refreshedCredentials {
                        activeCredentials = refreshed
                        await onRefreshedCredentials(refreshed)
                    }
                    results.append((outcome.index, outcome.container, response.items))
                case .failure(let error):
                    if case MusicServiceClientError.authenticationRequired = error {
                        encounteredAuthError = true
                    } else if error.isCancellation {
                        encounteredCancellation = true
                    } else {
                        failedCount += 1
                        if firstError == nil {
                            firstError = error
                        }
                    }
                }
            }
        }

        if encounteredAuthError {
            throw MusicServiceClientError.authenticationRequired
        }
        if encounteredCancellation || Task.isCancelled {
            throw CancellationError()
        }
        if !containers.isEmpty,
           succeededCount == 0,
           failedCount > 0,
           let firstError {
            throw firstError
        }

        return results
    }

    private func appendUnique(_ item: MusicServiceItem, to array: inout [MusicServiceItem]) {
        guard !array.contains(where: { $0.id == item.id }) else { return }
        array.append(item)
    }
}
