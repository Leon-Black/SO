import Foundation

struct QueueTrack: Identifiable, Equatable, Sendable {
    let id: String
    let position: Int
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let durationSeconds: Double
    let resourceURI: String

    init(
        id: String,
        position: Int,
        title: String,
        artist: String,
        album: String,
        artworkURL: URL?,
        durationSeconds: Double = 0,
        resourceURI: String = ""
    ) {
        self.id = id
        self.position = position
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.durationSeconds = durationSeconds
        self.resourceURI = resourceURI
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
        !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasArtistLinkTarget: Bool {
        !artistNames.isEmpty
    }

    /// 供云端按名称兜底检索专辑或艺术家详情页使用（不带云端编号，跳过扩展元数据请求）。
    var asLinkLookupItem: MusicServiceItem {
        asMusicServiceItem(id: "")
    }

    func asMusicServiceItem(id: String) -> MusicServiceItem {
        MusicServiceItem(
            id: id,
            title: title,
            subtitle: artist,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: durationSeconds,
            mimeType: ""
        )
    }
}
