import Foundation

/// 网易云音乐直连（网页/客户端通道）账号凭证与基础资料，独立于 Sonos 官方通道凭据。
struct NetEaseWebCredentials: Hashable, Codable, Sendable {
    let userID: String
    let nickname: String
    let avatarURL: URL?
    let cookie: String
    let musicU: String
    let updatedAt: Date
}

struct NetEaseWebAccountProfile: Hashable, Sendable {
    let userID: String
    let nickname: String
    let avatarURL: URL?
}

struct NetEaseWebPlaylist: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let trackCount: Int
    let isLikedSongs: Bool
}

struct NetEaseWebAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let artist: String
    let trackCount: Int
    let artworkURL: URL?
}

struct NetEaseQRKeySession: Hashable, Sendable {
    let key: String
    let qrURL: URL
}

enum NetEaseQRCheckOutcome: Equatable, Sendable {
    case expired
    case waiting
    case scanned(nickname: String?, avatarURL: URL?)
    case confirmed(cookie: String, musicU: String)
    case failed(String)
}

enum NetEaseQRLoginStatus: Equatable, Sendable {
    case idle
    case loading
    case waiting
    case scanned(nickname: String?, avatarURL: URL?)
    case verifying
    case expired
    case failed(String)
}
