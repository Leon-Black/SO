import Foundation
import Observation

/// 管理网易云音乐的本地用户偏好持久化：侧边栏固定歌单与发现页隐藏项/分组。
@MainActor
@Observable
final class NetEasePreferencesStore {
    private static let pinnedPlaylistsStorageKey = "sonos.sidebar.pinnedPlaylists.v1"
    private static let hiddenExploreItemsStorageKey = "sonos.explore.hiddenItems.v1"
    private static let hiddenExploreSectionsStorageKey = "sonos.explore.hiddenSections.v1"

    private nonisolated static let pinnedResourceKeywords: Set<String> = [
        "playlist", "playlists", "album", "albums", "radio", "dj", "podcast", "podcasts", "program", "list"
    ]

    var pinnedPlaylists: [MusicServiceBreadcrumb] = []
    var hiddenExploreItems: [HiddenExploreEntry] = []
    var hiddenExploreSections: [HiddenExploreEntry] = []

    init(isPreview: Bool = ProcessInfo.processInfo.isRunningForXcodePreviews) {
        let loadedPinned = isPreview ? [] : Self.loadPinnedPlaylists()
        let deduplicatedPinned = Self.deduplicatedPinnedPlaylists(loadedPinned)
        self.pinnedPlaylists = deduplicatedPinned
        if !isPreview, deduplicatedPinned.count != loadedPinned.count {
            persistPinnedPlaylists()
        }
        self.hiddenExploreItems = isPreview ? [] : Self.loadHiddenExploreEntries(forKey: Self.hiddenExploreItemsStorageKey)
        self.hiddenExploreSections = isPreview ? [] : Self.loadHiddenExploreEntries(forKey: Self.hiddenExploreSectionsStorageKey)
    }

    // MARK: - 侧边栏固定歌单

    func isPinned(_ item: MusicServiceItem) -> Bool {
        pinnedPlaylists.contains { Self.matchesPinnedEntry($0, item: item) }
    }

    func isPinned(_ breadcrumb: MusicServiceBreadcrumb) -> Bool {
        pinnedPlaylists.contains { Self.matchesPinnedEntry($0, breadcrumb) }
    }

    func togglePinned(_ item: MusicServiceItem) {
        guard item.canPinToSidebar else { return }
        if isPinned(item) {
            pinnedPlaylists.removeAll { Self.matchesPinnedEntry($0, item: item) }
            persistPinnedPlaylists()
        } else {
            pinnedPlaylists.append(MusicServiceBreadcrumb(item: item))
            persistPinnedPlaylists()
        }
    }

    func unpinPlaylist(id: String) {
        if let target = pinnedPlaylists.first(where: { $0.id == id }) {
            pinnedPlaylists.removeAll { $0.id == id || Self.matchesPinnedEntry($0, target) }
        } else {
            pinnedPlaylists.removeAll { $0.id == id }
        }
        persistPinnedPlaylists()
    }

    func markPinnedContainerNonPlayable(id: String) {
        var didUpdate = false
        pinnedPlaylists = pinnedPlaylists.map { entry in
            guard entry.id == id, entry.canPlay else { return entry }
            var updated = entry
            updated.canPlay = false
            didUpdate = true
            return updated
        }
        if didUpdate {
            persistPinnedPlaylists()
        }
    }

    func removePinnedPlaylistMatching(itemID: String, webPlaylistID: String, normalizedName: String) {
        let originalCount = pinnedPlaylists.count
        pinnedPlaylists.removeAll { entry in
            if entry.id == itemID {
                return true
            }
            if let entryCoreID = Self.extractCoreNumericID(from: entry.id),
               entryCoreID == webPlaylistID {
                return true
            }
            if entry.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedName,
               Self.extractCoreNumericID(from: entry.id) == nil {
                return true
            }
            return false
        }
        if pinnedPlaylists.count != originalCount {
            persistPinnedPlaylists()
        }
    }

    func syncPinnedPlaylists(
        with latestItems: [MusicServiceItem],
        resolveItem: (MusicServiceItem) -> MusicServiceItem
    ) {
        guard !pinnedPlaylists.isEmpty, !latestItems.isEmpty else { return }

        let containers = latestItems.filter { $0.isContainer || $0.isProgrammedRadio }
        guard !containers.isEmpty else { return }

        var latestByID: [String: MusicServiceItem] = [:]
        var containersByCoreID: [String: [MusicServiceItem]] = [:]
        var containersByTitle: [String: [MusicServiceItem]] = [:]
        for item in containers {
            latestByID[item.id] = item
            if let coreID = Self.extractCoreNumericID(from: item.id) {
                containersByCoreID[coreID, default: []].append(item)
            }
            let normalizedTitle = Self.normalizedPinnedTitle(item.title)
            if !normalizedTitle.isEmpty {
                containersByTitle[normalizedTitle, default: []].append(item)
            }
        }

        var didUpdate = false
        let updatedEntries: [MusicServiceBreadcrumb] = pinnedPlaylists.compactMap { entry in
            let matched: MusicServiceItem?
            if let byID = latestByID[entry.id] {
                matched = byID
            } else if let entryCoreID = Self.extractCoreNumericID(from: entry.id),
                      let coreCandidates = containersByCoreID[entryCoreID] {
                let compatible = coreCandidates.filter {
                    Self.arePinnedTypesCompatible(entry.itemType, $0.itemType)
                }
                matched = compatible.count == 1 ? compatible.first : nil
            } else {
                let normalizedTitle = Self.normalizedPinnedTitle(entry.title)
                let candidates = (containersByTitle[normalizedTitle] ?? []).filter {
                    Self.matchesPinnedEntry(entry, item: $0)
                }
                matched = candidates.count == 1 ? candidates.first : nil
            }

            guard let latest = matched else { return entry }
            let resolvedLatest = resolveItem(latest)
            guard resolvedLatest.canPinToSidebar else {
                didUpdate = true
                return nil
            }
            let updatedID = resolvedLatest.id.isEmpty ? entry.id : resolvedLatest.id
            let updatedTitle = resolvedLatest.title.isEmpty ? entry.title : resolvedLatest.title
            let updatedSubtitle = resolvedLatest.subtitle.isEmpty ? entry.subtitle : resolvedLatest.subtitle
            let updatedArtworkURL = resolvedLatest.artworkURL ?? entry.artworkURL
            let updatedItemType = resolvedLatest.itemType.isEmpty ? entry.itemType : resolvedLatest.itemType
            let updatedCanPlay = resolvedLatest.canPlay
            let updatedCanEnumerate = resolvedLatest.canEnumerate

            guard updatedID != entry.id
                || updatedTitle != entry.title
                || updatedSubtitle != entry.subtitle
                || updatedArtworkURL != entry.artworkURL
                || updatedItemType != entry.itemType
                || updatedCanPlay != entry.canPlay
                || updatedCanEnumerate != entry.canEnumerate else {
                return entry
            }

            didUpdate = true
            return MusicServiceBreadcrumb(
                id: updatedID,
                title: updatedTitle,
                subtitle: updatedSubtitle,
                artworkURL: updatedArtworkURL,
                itemType: updatedItemType,
                isContainer: entry.isContainer,
                canPlay: updatedCanPlay,
                canEnumerate: updatedCanEnumerate,
                isArtistStyle: entry.isArtistStyle
            )
        }

        let deduplicated = Self.deduplicatedPinnedPlaylists(updatedEntries)
        if deduplicated.count != updatedEntries.count {
            didUpdate = true
        }
        pinnedPlaylists = deduplicated

        if didUpdate {
            persistPinnedPlaylists()
        }
    }

    // MARK: - 发现页隐藏项与分组

    var hasHiddenExploreContent: Bool {
        !hiddenExploreItems.isEmpty || !hiddenExploreSections.isEmpty
    }

    func isExploreItemHidden(id: String) -> Bool {
        hiddenExploreItems.contains { $0.id == id }
    }

    func isExploreSectionHidden(id: String) -> Bool {
        hiddenExploreSections.contains { $0.id == id }
    }

    func hideExploreItem(_ item: MusicServiceItem, sectionTitle: String? = nil) {
        guard !isExploreItemHidden(id: item.id) else { return }
        hiddenExploreItems.append(
            HiddenExploreEntry(id: item.id, title: item.title, sectionTitle: sectionTitle)
        )
        persistHiddenExploreEntries(hiddenExploreItems, forKey: Self.hiddenExploreItemsStorageKey)
    }

    func unhideExploreItem(id: String) {
        hiddenExploreItems.removeAll { $0.id == id }
        persistHiddenExploreEntries(hiddenExploreItems, forKey: Self.hiddenExploreItemsStorageKey)
    }

    func hideExploreSection(id: String, title: String) {
        guard !isExploreSectionHidden(id: id) else { return }
        hiddenExploreSections.append(HiddenExploreEntry(id: id, title: title))
        persistHiddenExploreEntries(hiddenExploreSections, forKey: Self.hiddenExploreSectionsStorageKey)
    }

    func unhideExploreSection(id: String) {
        hiddenExploreSections.removeAll { $0.id == id }
        persistHiddenExploreEntries(hiddenExploreSections, forKey: Self.hiddenExploreSectionsStorageKey)
    }

    func restoreAllHiddenExploreContent() {
        hiddenExploreItems.removeAll()
        hiddenExploreSections.removeAll()
        persistHiddenExploreEntries(hiddenExploreItems, forKey: Self.hiddenExploreItemsStorageKey)
        persistHiddenExploreEntries(hiddenExploreSections, forKey: Self.hiddenExploreSectionsStorageKey)
    }

    // MARK: - 编号匹配与持久化辅助

    nonisolated static func matchesPinnedEntry(_ entry: MusicServiceBreadcrumb, item: MusicServiceItem) -> Bool {
        matchesPinnedIdentity(
            lhsID: entry.id,
            lhsTitle: entry.title,
            lhsItemType: entry.itemType,
            rhsID: item.id,
            rhsTitle: item.title,
            rhsItemType: item.itemType
        )
    }

    nonisolated static func matchesPinnedEntry(_ lhs: MusicServiceBreadcrumb, _ rhs: MusicServiceBreadcrumb) -> Bool {
        matchesPinnedIdentity(
            lhsID: lhs.id,
            lhsTitle: lhs.title,
            lhsItemType: lhs.itemType,
            rhsID: rhs.id,
            rhsTitle: rhs.title,
            rhsItemType: rhs.itemType
        )
    }

    nonisolated static func extractCoreNumericID(from rawID: String) -> String? {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withoutQuery = trimmed
            .split(whereSeparator: { $0 == "?" || $0 == "#" })
            .first
            .map(String.init) ?? trimmed
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery

        let tokens = decoded
            .split(whereSeparator: { $0 == ":" || $0 == "/" || $0 == "_" || $0 == "-" || $0 == "|" || $0 == "." })
            .map(String.init)
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else { return nil }

        for index in tokens.indices {
            let lower = tokens[index].lowercased()
            if pinnedResourceKeywords.contains(lower) || lower.contains("playlist") || lower.contains("album") {
                if index + 1 < tokens.count {
                    let candidate = tokens[index + 1]
                    if isLikelyCoreNumericID(candidate) {
                        return candidate
                    }
                }
            }
        }

        return tokens.first(where: isLikelyCoreNumericID)
    }

    nonisolated static func isLikelyCoreNumericID(_ token: String) -> Bool {
        guard token.count >= 5, token.allSatisfy(\.isNumber) else { return false }
        if token.count == 13,
           token.first == "1",
           let second = token.dropFirst().first,
           ["6", "7", "8", "9"].contains(second) {
            return false
        }
        return true
    }

    private nonisolated static func matchesPinnedIdentity(
        lhsID: String,
        lhsTitle: String,
        lhsItemType: String,
        rhsID: String,
        rhsTitle: String,
        rhsItemType: String
    ) -> Bool {
        if lhsID == rhsID {
            return true
        }

        guard arePinnedTypesCompatible(lhsItemType, rhsItemType) else {
            return false
        }

        let lhsCoreID = extractCoreNumericID(from: lhsID)
        let rhsCoreID = extractCoreNumericID(from: rhsID)
        if let lhsCoreID, let rhsCoreID {
            return lhsCoreID == rhsCoreID
        }

        let normalizedLHS = normalizedPinnedTitle(lhsTitle)
        let normalizedRHS = normalizedPinnedTitle(rhsTitle)
        guard !normalizedLHS.isEmpty, !normalizedRHS.isEmpty else {
            return false
        }
        return normalizedLHS == normalizedRHS
    }

    private nonisolated static func deduplicatedPinnedPlaylists(_ entries: [MusicServiceBreadcrumb]) -> [MusicServiceBreadcrumb] {
        var result: [MusicServiceBreadcrumb] = []
        for entry in entries {
            if let existingIndex = result.firstIndex(where: { matchesPinnedEntry($0, entry) }) {
                result[existingIndex] = entry
            } else {
                result.append(entry)
            }
        }
        return result
    }

    private nonisolated static func arePinnedTypesCompatible(_ lhs: String, _ rhs: String) -> Bool {
        let normalizedLHS = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedRHS = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedLHS.isEmpty || normalizedRHS.isEmpty {
            return true
        }
        if normalizedLHS == "container" || normalizedRHS == "container" {
            return true
        }
        return normalizedLHS == normalizedRHS
    }

    private nonisolated static func normalizedPinnedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func persistPinnedPlaylists() {
        guard let data = try? JSONEncoder().encode(pinnedPlaylists) else { return }
        UserDefaults.standard.set(data, forKey: Self.pinnedPlaylistsStorageKey)
    }

    private static func loadPinnedPlaylists() -> [MusicServiceBreadcrumb] {
        guard let data = UserDefaults.standard.data(forKey: pinnedPlaylistsStorageKey),
              let decoded = try? JSONDecoder().decode([MusicServiceBreadcrumb].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistHiddenExploreEntries(_ entries: [HiddenExploreEntry], forKey key: String) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func loadHiddenExploreEntries(forKey key: String) -> [HiddenExploreEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([HiddenExploreEntry].self, from: data) else {
            return []
        }
        return decoded
    }
}
