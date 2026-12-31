import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 全应用媒体操作的统一标题、系统图标与危险属性定义。
/// 修改任意操作的图标或文案时只需更新此处，桌面端右键菜单、移动端长按菜单、左滑操作与按钮会自动同步。
struct MediaActionDescriptor {
    let title: String
    let systemImage: String
    let isDestructive: Bool

    init(title: String, systemImage: String, isDestructive: Bool = false) {
        self.title = title
        self.systemImage = systemImage
        self.isDestructive = isDestructive
    }
}

enum MediaAction {
    static var playNow: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "立即播放"), systemImage: "play")
    }

    static var playNext: MediaActionDescriptor {
        MediaActionDescriptor(
            title: String(localized: "下一首播放"),
            systemImage: "text.line.first.and.arrowtriangle.forward"
        )
    }

    static var enqueue: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "加入播放队列"), systemImage: "text.append")
    }

    static var removeFromQueue: MediaActionDescriptor {
        MediaActionDescriptor(
            title: String(localized: "从队列移除"),
            systemImage: "trash",
            isDestructive: true
        )
    }

    static var swipeRemoveFromQueue: MediaActionDescriptor {
        MediaActionDescriptor(
            title: String(localized: "移除"),
            systemImage: "trash",
            isDestructive: true
        )
    }

    static func toggleLike(isLiked: Bool) -> MediaActionDescriptor {
        MediaActionDescriptor(
            title: isLiked ? String(localized: "取消喜爱") : String(localized: "喜爱"),
            systemImage: isLiked ? "heart.slash" : "heart"
        )
    }

    static var addToPlaylist: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "添加到歌单"), systemImage: "plus")
    }

    static var addToPlaylistPrompt: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "添加到歌单…"), systemImage: "plus")
    }

    static var removeFromPlaylist: MediaActionDescriptor {
        MediaActionDescriptor(
            title: String(localized: "从歌单移除"),
            systemImage: "minus",
            isDestructive: true
        )
    }

    static var goToAlbum: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "前往专辑"), systemImage: "square.stack")
    }

    static var goToArtist: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "前往艺人"), systemImage: "music.microphone")
    }

    static func togglePinToSidebar(isPinned: Bool) -> MediaActionDescriptor {
        MediaActionDescriptor(
            title: isPinned ? String(localized: "从侧边栏取消固定") : String(localized: "固定到侧边栏"),
            systemImage: isPinned ? "pin.slash" : "pin"
        )
    }

    static var hideItem: MediaActionDescriptor {
        MediaActionDescriptor(title: String(localized: "不显示"), systemImage: "eye.slash")
    }

    static var deletePlaylist: MediaActionDescriptor {
        MediaActionDescriptor(
            title: String(localized: "删除歌单"),
            systemImage: "trash",
            isDestructive: true
        )
    }
}

/// 平台无关的上下文菜单动作项。
struct MediaContextMenuAction {
    let title: String
    let systemImage: String?
    let isDestructive: Bool
    let handler: () -> Void

    init(
        title: String,
        systemImage: String? = nil,
        isDestructive: Bool = false,
        handler: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isDestructive = isDestructive
        self.handler = handler
    }

    init(_ descriptor: MediaActionDescriptor, handler: @escaping () -> Void) {
        self.init(
            title: descriptor.title,
            systemImage: descriptor.systemImage,
            isDestructive: descriptor.isDestructive,
            handler: handler
        )
    }
}

/// 平台无关的上下文菜单节点，支持普通动作、子菜单与分组。
enum MediaContextMenuItem {
    case action(MediaContextMenuAction)
    case submenu(title: String, systemImage: String? = nil, children: [MediaContextMenuItem])
    case section([MediaContextMenuItem])

    static func buildSections(_ rawSections: [[MediaContextMenuItem]]) -> [MediaContextMenuItem] {
        let nonEmpty = rawSections.filter { !$0.isEmpty }
        guard nonEmpty.count > 1 else {
            return nonEmpty.first ?? []
        }
        return nonEmpty.map(MediaContextMenuItem.section)
    }
}

// MARK: - 曲目菜单构建器

enum TrackContextMenuBuilder {
    static func makeItems(
        canPlay: Bool,
        onPlay: (() -> Void)? = nil,
        onPlayNext: (() -> Void)? = nil,
        onEnqueue: (() -> Void)? = nil,
        onRemoveFromQueue: (() -> Void)? = nil,
        isLiked: Bool = false,
        onToggleLike: (() -> Void)? = nil,
        targetPlaylists: [NetEaseWebPlaylist] = [],
        onAddToPlaylist: ((NetEaseWebPlaylist) -> Void)? = nil,
        onRemoveFromPlaylist: (() -> Void)? = nil,
        onPromptLoginForPlaylist: (() -> Void)? = nil,
        canOpenAlbum: Bool = false,
        onOpenAlbum: (() -> Void)? = nil,
        canOpenArtist: Bool = false,
        artist: String = "",
        artistNames: [String] = [],
        onOpenArtist: ((String) -> Void)? = nil
    ) -> [MediaContextMenuItem] {
        var playbackItems: [MediaContextMenuItem] = []
        if canPlay, let onPlay {
            playbackItems.append(.action(MediaContextMenuAction(MediaAction.playNow, handler: onPlay)))
            if let onPlayNext {
                playbackItems.append(.action(MediaContextMenuAction(MediaAction.playNext, handler: onPlayNext)))
            }
            if let onEnqueue {
                playbackItems.append(.action(MediaContextMenuAction(MediaAction.enqueue, handler: onEnqueue)))
            }
        }
        if let onRemoveFromQueue {
            playbackItems.append(
                .action(MediaContextMenuAction(MediaAction.removeFromQueue, handler: onRemoveFromQueue))
            )
        }

        var libraryItems: [MediaContextMenuItem] = []
        if let onToggleLike {
            libraryItems.append(
                .action(MediaContextMenuAction(MediaAction.toggleLike(isLiked: isLiked), handler: onToggleLike))
            )
        }
        if !targetPlaylists.isEmpty, let onAddToPlaylist {
            let children = targetPlaylists.map { playlist in
                MediaContextMenuItem.action(
                    MediaContextMenuAction(title: playlist.name) {
                        onAddToPlaylist(playlist)
                    }
                )
            }
            let descriptor = MediaAction.addToPlaylist
            libraryItems.append(
                .submenu(title: descriptor.title, systemImage: descriptor.systemImage, children: children)
            )
        } else if let onPromptLoginForPlaylist {
            libraryItems.append(
                .action(MediaContextMenuAction(MediaAction.addToPlaylistPrompt, handler: onPromptLoginForPlaylist))
            )
        }
        if let onRemoveFromPlaylist {
            libraryItems.append(
                .action(MediaContextMenuAction(MediaAction.removeFromPlaylist, handler: onRemoveFromPlaylist))
            )
        }

        var navigationItems: [MediaContextMenuItem] = []
        if canOpenAlbum, let onOpenAlbum {
            navigationItems.append(
                .action(MediaContextMenuAction(MediaAction.goToAlbum, handler: onOpenAlbum))
            )
        }
        if canOpenArtist, let onOpenArtist {
            let descriptor = MediaAction.goToArtist
            if artistNames.count > 1 {
                let children = artistNames.map { artistName in
                    MediaContextMenuItem.action(
                        MediaContextMenuAction(title: artistName) {
                            onOpenArtist(artistName)
                        }
                    )
                }
                navigationItems.append(
                    .submenu(title: descriptor.title, systemImage: descriptor.systemImage, children: children)
                )
            } else {
                let targetArtist = artistNames.first ?? artist
                navigationItems.append(
                    .action(
                        MediaContextMenuAction(descriptor) {
                            onOpenArtist(targetArtist)
                        }
                    )
                )
            }
        }

        return MediaContextMenuItem.buildSections([playbackItems, libraryItems, navigationItems])
    }
}

// MARK: - 媒体卡片 / 容器菜单构建器

enum MediaCollectionContextMenuBuilder {
    static func makeItems(
        item: MusicServiceItem,
        onPlay: ((MusicServiceItem) -> Void)? = nil,
        onEnqueue: ((MusicServiceItem) -> Void)? = nil,
        onUnlike: ((MusicServiceItem) -> Void)? = nil,
        isPinned: Bool = false,
        onTogglePin: ((MusicServiceItem) -> Void)? = nil,
        onHide: ((MusicServiceItem) -> Void)? = nil,
        onDeletePlaylist: ((MusicServiceItem) -> Void)? = nil
    ) -> [MediaContextMenuItem] {
        var playbackItems: [MediaContextMenuItem] = []
        if item.canPlay, let onPlay {
            playbackItems.append(
                .action(MediaContextMenuAction(MediaAction.playNow) {
                    onPlay(item)
                })
            )
            if item.supportsQueueInsertion, let onEnqueue {
                playbackItems.append(
                    .action(MediaContextMenuAction(MediaAction.enqueue) {
                        onEnqueue(item)
                    })
                )
            }
        }

        var libraryItems: [MediaContextMenuItem] = []
        if let onUnlike {
            libraryItems.append(
                .action(MediaContextMenuAction(MediaAction.toggleLike(isLiked: true)) {
                    onUnlike(item)
                })
            )
        }

        var sidebarItems: [MediaContextMenuItem] = []
        #if os(macOS)
        if item.canPinToSidebar, let onTogglePin {
            sidebarItems.append(
                .action(MediaContextMenuAction(MediaAction.togglePinToSidebar(isPinned: isPinned)) {
                    onTogglePin(item)
                })
            )
        }
        #endif

        var hideItems: [MediaContextMenuItem] = []
        if let onHide {
            hideItems.append(
                .action(MediaContextMenuAction(MediaAction.hideItem) {
                    onHide(item)
                })
            )
        }

        var destructiveItems: [MediaContextMenuItem] = []
        if let onDeletePlaylist {
            destructiveItems.append(
                .action(MediaContextMenuAction(MediaAction.deletePlaylist) {
                    onDeletePlaylist(item)
                })
            )
        }

        return MediaContextMenuItem.buildSections([playbackItems, libraryItems, sidebarItems, hideItems, destructiveItems])
    }
}

// MARK: - SwiftUI 渲染器

struct MediaContextMenuContent: View {
    let items: [MediaContextMenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            renderItem(item, isFirst: index == 0)
        }
    }

    @ViewBuilder
    private func renderItem(_ item: MediaContextMenuItem, isFirst: Bool) -> some View {
        switch item {
        case .action(let action):
            renderAction(action)
        case .submenu(let title, let systemImage, let children):
            if let systemImage {
                Menu(title, systemImage: systemImage) {
                    MediaContextMenuContent(items: children)
                }
                .labelStyle(.titleAndIcon)
            } else {
                Menu(title) {
                    MediaContextMenuContent(items: children)
                }
            }
        case .section(let children):
            if !children.isEmpty {
                if !isFirst {
                    Divider()
                }
                MediaContextMenuContent(items: children)
            }
        }
    }

    @ViewBuilder
    private func renderAction(_ action: MediaContextMenuAction) -> some View {
        let role: ButtonRole? = action.isDestructive ? .destructive : nil
        if let systemImage = action.systemImage {
            Button(action.title, systemImage: systemImage, role: role, action: action.handler)
                .labelStyle(.titleAndIcon)
        } else {
            Button(action.title, role: role, action: action.handler)
        }
    }
}

// MARK: - iOS 原生 UIKit 转换器

#if os(iOS)
extension MediaContextMenuItem {
    func asNativeContextMenuItem() -> NativeContextMenuItem {
        switch self {
        case .action(let action):
            return .action(
                NativeContextMenuAction(
                    title: action.title,
                    systemImage: action.systemImage,
                    isDestructive: action.isDestructive,
                    handler: action.handler
                )
            )
        case .submenu(let title, let systemImage, let children):
            return .submenu(
                title: title,
                systemImage: systemImage,
                children: children.map { $0.asNativeContextMenuItem() }
            )
        case .section(let children):
            return .section(children.map { $0.asNativeContextMenuItem() })
        }
    }

    @MainActor
    func asUIMenuElement() -> UIMenuElement? {
        switch self {
        case .action(let action):
            return UIAction(
                title: action.title,
                image: action.systemImage.flatMap { UIImage(systemName: $0) },
                attributes: action.isDestructive ? .destructive : []
            ) { _ in
                action.handler()
            }
        case .submenu(let title, let systemImage, let children):
            let elements = children.compactMap { $0.asUIMenuElement() }
            guard !elements.isEmpty else { return nil }
            return UIMenu(
                title: title,
                image: systemImage.flatMap { UIImage(systemName: $0) },
                children: elements
            )
        case .section(let children):
            let elements = children.compactMap { $0.asUIMenuElement() }
            guard !elements.isEmpty else { return nil }
            return UIMenu(title: "", options: .displayInline, children: elements)
        }
    }
}

extension Array where Element == MediaContextMenuItem {
    func asNativeContextMenuItems() -> [NativeContextMenuItem] {
        map { $0.asNativeContextMenuItem() }
    }

    @MainActor
    func asUIMenu() -> UIMenu {
        UIMenu(title: "", children: compactMap { $0.asUIMenuElement() })
    }
}
#endif
