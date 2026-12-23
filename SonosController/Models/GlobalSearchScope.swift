import Foundation

enum GlobalSearchScope: String, Hashable, Identifiable, Sendable {
    case currentPlaylist
    case library
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .currentPlaylist: String(localized: "歌单")
        case .library: String(localized: "资料库")
        case .cloud: String(localized: "云端")
        }
    }
}
