import Foundation

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case library
    case explore

    var id: Self { self }

    var title: String {
        switch self {
        case .home:
            String(localized: "首页")
        case .library:
            String(localized: "资料库")
        case .explore:
            String(localized: "发现")
        }
    }

    var systemImage: String {
        switch self {
        case .home:
            "music.note.house"
        case .library:
            "music.note.square.stack"
        case .explore:
            "safari"
        }
    }

    var shortcutHint: String {
        switch self {
        case .home:
            "⌘1"
        case .library:
            "⌘2"
        case .explore:
            "⌘3"
        }
    }
}

enum SidebarSelection: Hashable {
    case section(SidebarSection)
    case pinnedPlaylist(String)
}

enum AppTab: Hashable {
    case home
    case library
    case explore
    case search
}

enum HomePlaylistSectionDestination: Hashable {
    case allFeatured
    case featuredSection(id: String, title: String)

    var title: String {
        switch self {
        case .allFeatured:
            String(localized: "精选推荐")
        case .featuredSection(_, let title):
            title
        }
    }
}

enum HomeNavigationRoute: Hashable {
    case folder(MusicServiceBreadcrumb)
    case section(HomePlaylistSectionDestination)
}

enum DetailRoute: Hashable {
    case section(SidebarSection)
    case homeSection(HomePlaylistSectionDestination)
    case folder(MusicServiceBreadcrumb)
    case search(query: String, scope: GlobalSearchScope)
}
