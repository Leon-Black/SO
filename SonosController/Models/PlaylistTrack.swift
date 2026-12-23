import Foundation

struct PlaylistTrack: Identifiable, Hashable, Sendable {
    let id: String
    let position: Int
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let resourceURI: String
}
