import Foundation

struct SonosFavorite: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let resourceURI: String
    let resourceMetadata: String
    let favoriteType: String
    let browseObjectID: String?

    var canBrowseTracks: Bool {
        browseObjectID != nil
    }

    /// 判断是否应作为单条电台/直播流直接播放，而非加入播放队列。
    var prefersDirectPlayback: Bool {
        let lowerURI = resourceURI.lowercased()
        let streamPrefixes = [
            "x-sonosapi-stream:",
            "x-sonosapi-radio:",
            "x-sonosapi-hls:",
            "x-rincon-mp3radio:",
            "hls-radio:",
            "aac:",
            "http://",
            "https://"
        ]
        if streamPrefixes.contains(where: { lowerURI.hasPrefix($0) }) {
            return true
        }
        return resourceMetadata.contains("audioItem.audioBroadcast")
    }
}
