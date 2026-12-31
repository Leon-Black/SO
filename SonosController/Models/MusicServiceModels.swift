import Foundation

struct MusicServiceDescriptor: Hashable, Codable, Sendable {
    let id: String
    let name: String
    let secureURI: String
    let authType: String
    var presentationMapURI: String? = nil
    var stringsURI: String? = nil
    var manifestURI: String? = nil

    /// Sonos 体系内网易云音乐对应的默认服务编号，仅在服务端返回非数字编号时作为兜底。
    static let defaultNetEaseServiceID = 165

    var numericServiceID: Int {
        Int(id) ?? Self.defaultNetEaseServiceID
    }

    /// Sonos 内部用于标识音乐服务账号的类型编号（serviceID * 256 + 7）。
    var sonosServiceTypeCode: Int {
        numericServiceID * 256 + 7
    }
}

struct MusicServiceCredentials: Hashable, Codable, Sendable {
    let serviceID: String
    let householdID: String
    let deviceID: String
    let authToken: String
    let privateKey: String
}

struct MusicServiceAuthSession: Sendable {
    let service: MusicServiceDescriptor
    let householdID: String
    let registrationURL: URL
    let linkCode: String
    let linkDeviceID: String
}

struct MusicServiceItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    var artist: String = ""
    var album: String = ""
    var artistID: String? = nil
    var albumID: String? = nil
    let artworkURL: URL?
    let itemType: String
    let isContainer: Bool
    let canPlay: Bool
    let canEnumerate: Bool
    let durationSeconds: Double
    let mimeType: String
    var isFavorite: Bool? = nil

    /// Sonos SMAPI 中仅用于层级导航、不能直接作为曲目合集播放的结构性容器类型。
    static let nonPlayableContainerItemTypes: Set<String> = [
        "container",
        "collection",
        "albumlist",
        "artist",
        "favorites",
        "genre",
        "other",
        "search"
    ]

    /// 编排电台（如网易云私人 FM）：由音箱按原生电台地址自主续播，不展开为静态歌单，也不加入本地播放队列。
    var isProgrammedRadio: Bool {
        isPersonalFM || (itemType.lowercased() == "program" && !canEnumerate)
    }

    var supportsQueueInsertion: Bool {
        !isProgrammedRadio
    }

    var isBrowsable: Bool {
        isContainer && canEnumerate && !isProgrammedRadio
    }

    func withCanPlay(_ canPlay: Bool) -> MusicServiceItem {
        guard self.canPlay != canPlay else { return self }
        return MusicServiceItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artist: artist,
            album: album,
            artistID: artistID,
            albumID: albumID,
            artworkURL: artworkURL,
            itemType: itemType,
            isContainer: isContainer,
            canPlay: canPlay,
            canEnumerate: canEnumerate,
            durationSeconds: durationSeconds,
            mimeType: mimeType,
            isFavorite: isFavorite
        )
    }

    func withSubtitle(_ subtitle: String) -> MusicServiceItem {
        guard self.subtitle != subtitle else { return self }
        return MusicServiceItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artist: artist,
            album: album,
            artistID: artistID,
            albumID: albumID,
            artworkURL: artworkURL,
            itemType: itemType,
            isContainer: isContainer,
            canPlay: canPlay,
            canEnumerate: canEnumerate,
            durationSeconds: durationSeconds,
            mimeType: mimeType,
            isFavorite: isFavorite
        )
    }

    /// 归一化为直接播放的编排电台（无播放列表结构，与首页私人电台一致）。
    func asProgrammedRadio() -> MusicServiceItem {
        guard !isProgrammedRadio || !canPlay || canEnumerate else { return self }
        return MusicServiceItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artist: artist,
            album: album,
            artistID: artistID,
            albumID: albumID,
            artworkURL: artworkURL,
            itemType: "program",
            isContainer: isContainer,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: durationSeconds,
            mimeType: mimeType,
            isFavorite: isFavorite
        )
    }

    /// 能展开且能直接播放（悬停时显示播放按钮）。
    var supportsHoverPlay: Bool {
        isBrowsable && canPlay
    }

    /// 不能展开、只能直接播放（点击卡片直接播放，悬停不显示播放按钮）。
    var isDirectPlayOnly: Bool {
        !isBrowsable && canPlay
    }

    var isArtist: Bool {
        itemType.lowercased() == "artist"
    }

    var isPersonalFM: Bool {
        Self.matchesPersonalFM(id: id, title: title)
    }

    var displayTitle: String {
        isPersonalFM ? String(localized: "私人电台") : title
    }

    var isDailyRecommendation: Bool {
        Self.matchesDailyRecommendation(id: id, title: title)
    }

    static func matchesDailyRecommendation(id: String, title: String) -> Bool {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keywords = ["每日推荐", "每日歌曲", "daily"]
        return keywords.contains(where: { normalizedTitle.contains($0) || normalizedID.contains($0) })
    }

    static func matchesPersonalFM(id: String, title: String) -> Bool {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keywords = ["私人fm", "私人 fm", "private fm", "privatefm", "私人漫游", "漫游电台"]
        if keywords.contains(where: { normalizedTitle.contains($0) || normalizedID.contains($0) }) {
            return true
        }
        return normalizedTitle == "fm"
            || normalizedTitle.hasSuffix(" fm")
            || normalizedTitle.hasPrefix("fm ")
    }

    var canPinToSidebar: Bool {
        isBrowsable && !isArtist
    }

    var artistNames: [String] {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let separators = CharacterSet(charactersIn: "/、,&，")
        let parts = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(part) {
            unique.append(part)
        }
        return unique
    }

    var hasAlbumLinkTarget: Bool {
        (albumID?.isEmpty == false)
            || !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasArtistLinkTarget: Bool {
        (artistID?.isEmpty == false) || !artistNames.isEmpty
    }
}

enum MusicServiceLinkTarget: Sendable {
    case album
    case artist(name: String)

    var displayLabel: String {
        switch self {
        case .album: String(localized: "专辑")
        case .artist: String(localized: "艺人")
        }
    }
}

struct MusicServiceSearchCategory: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
}

struct MusicServiceHomeContent: Equatable, Sendable {
    var personalRecommendations: [MusicServiceItem] = []
    var featuredRecommendations: [MusicServiceItem] = []

    var isEmpty: Bool {
        personalRecommendations.isEmpty && featuredRecommendations.isEmpty
    }
}

enum MusicServiceLibrarySectionKind: String, Hashable, Sendable {
    case createdPlaylists
    case collectedPlaylists
    case collectedAlbums
    case collectedPodcasts
    case collectedArtists
    case other

    var sortOrder: Int {
        switch self {
        case .createdPlaylists: 0
        case .collectedPlaylists: 1
        case .collectedAlbums: 2
        case .collectedArtists: 3
        case .collectedPodcasts: 4
        case .other: 5
        }
    }

    var displayTitle: String? {
        switch self {
        case .createdPlaylists: String(localized: "我创建的歌单")
        case .collectedPlaylists: String(localized: "我喜爱的歌单")
        case .collectedAlbums: String(localized: "我喜爱的专辑")
        case .collectedArtists: String(localized: "我喜爱的艺人")
        case .collectedPodcasts: String(localized: "我喜爱的播客")
        case .other: nil
        }
    }

    var isArtistGrid: Bool {
        self == .collectedArtists
    }
}

struct MusicServiceLibrarySection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let kind: MusicServiceLibrarySectionKind
    var items: [MusicServiceItem]
}

struct MusicServiceLibraryContent: Equatable, Sendable {
    var sections: [MusicServiceLibrarySection] = []

    var isEmpty: Bool {
        sections.allSatisfy { $0.items.isEmpty }
    }
}

enum MusicServiceExploreSectionKind: String, Hashable, Sendable {
    case podcasts
    case radio
    case charts
    case categories
    case other

    var sortOrder: Int {
        switch self {
        case .podcasts: 3
        case .radio: 2
        case .charts: 0
        case .categories: 1
        case .other: 4
        }
    }

    /// 设计稿规定的标准分组标题。
    var displayTitle: String? {
        switch self {
        case .podcasts: String(localized: "播客")
        case .radio: String(localized: "电台")
        case .charts: String(localized: "排行榜")
        case .categories: String(localized: "分类")
        case .other: nil
        }
    }
}

struct MusicServiceExploreSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let kind: MusicServiceExploreSectionKind
    var items: [MusicServiceItem]
}

struct MusicServiceExploreContent: Equatable, Sendable {
    var sections: [MusicServiceExploreSection] = []

    var isEmpty: Bool {
        sections.allSatisfy { $0.items.isEmpty }
    }
}

struct HiddenExploreEntry: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    var sectionTitle: String? = nil
}

struct MediaGridSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let items: [MusicServiceItem]
    var isArtistGrid: Bool = false
}

struct MusicServiceBreadcrumb: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    var subtitle: String = ""
    var artworkURL: URL? = nil
    var itemType: String = ""
    var isContainer: Bool = true
    var canPlay: Bool = false
    var canEnumerate: Bool = true
    var isArtistStyle: Bool = false

    init(
        id: String,
        title: String,
        subtitle: String = "",
        artworkURL: URL? = nil,
        itemType: String = "",
        isContainer: Bool = true,
        canPlay: Bool = false,
        canEnumerate: Bool = true,
        isArtistStyle: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.itemType = itemType
        self.isContainer = isContainer
        self.canPlay = canPlay
        self.canEnumerate = canEnumerate
        self.isArtistStyle = isArtistStyle
    }

    init(item: MusicServiceItem, forceArtistStyle: Bool = false) {
        self.id = item.id
        self.title = item.title
        self.subtitle = item.subtitle
        self.artworkURL = item.artworkURL
        self.itemType = item.itemType
        self.isContainer = item.isContainer
        self.canPlay = item.canPlay
        self.canEnumerate = item.canEnumerate
        self.isArtistStyle = forceArtistStyle || item.isArtist
    }

    var isPersonalFM: Bool {
        MusicServiceItem.matchesPersonalFM(id: id, title: title)
    }

    var displayTitle: String {
        isPersonalFM ? String(localized: "私人电台") : title
    }

    var asMusicServiceItem: MusicServiceItem {
        MusicServiceItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artworkURL: artworkURL,
            itemType: itemType.isEmpty ? (isArtistStyle ? "artist" : "playlist") : itemType,
            isContainer: isContainer,
            canPlay: canPlay,
            canEnumerate: canEnumerate,
            durationSeconds: 0,
            mimeType: ""
        )
    }
}

struct MusicServicePlaybackAccount: Hashable, Sendable {
    let serialNumber: String
    let accountDescriptor: String
}

struct MusicServiceHTTPHeader: Hashable, Sendable {
    let name: String
    let value: String
}

struct MusicServiceRelatedAction: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let actionType: String
    let httpURL: String?
    let httpMethod: String
    let httpHeaders: [MusicServiceHTTPHeader]
    let refreshOnSuccess: Bool

    var isQualitySwitchAction: Bool {
        let combined = "\(id) \(title) \(httpURL ?? "")".lowercased()
        let keywords = ["quality", "音质", "品质", "bitrate"]
        return keywords.contains(where: { combined.contains($0) })
    }
}

enum NetEaseStreamQuality: String, CaseIterable, Identifiable, Sendable {
    case standard
    case high

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .standard: String(localized: "标准品质")
        case .high: String(localized: "高品质")
        }
    }

    static func infer(from action: MusicServiceRelatedAction) -> NetEaseStreamQuality? {
        let normalizedTitle = action.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedTitle.contains("super")
            || normalizedTitle.contains("high")
            || normalizedTitle.contains("高")
            || normalizedTitle.contains("无损")
            || normalizedTitle.contains("lossless")
            || normalizedTitle.contains("hq") {
            return .high
        }
        if normalizedTitle.contains("standard")
            || normalizedTitle.contains("normal")
            || normalizedTitle.contains("low")
            || normalizedTitle.contains("标准")
            || normalizedTitle.contains("低")
            || normalizedTitle.contains("流畅") {
            return .standard
        }
        return nil
    }
}
