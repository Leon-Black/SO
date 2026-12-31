import SwiftUI

/// 可复用的媒体卡片组件，适用于歌单、专辑、艺人等项目。
/// 交互规则：
/// - 能展开且能直接播放：点击卡片展开；macOS（及支持悬停的设备）悬停时右下角显示原生播放按钮，iOS 同时提供原生上下文菜单直接播放。
/// - 不能展开只能播放：点击卡片直接播放，悬停不显示播放按钮。
/// - 只能展开不能播放：点击卡片展开，悬停不显示播放按钮。
struct MediaItemCardView: View {
    let item: MusicServiceItem
    let onOpen: (MusicServiceItem) -> Void
    let onPlay: (MusicServiceItem) -> Void
    var onEnqueue: ((MusicServiceItem) -> Void)? = nil
    var onUnlike: ((MusicServiceItem) -> Void)? = nil
    var isPinned: Bool = false
    var onTogglePin: ((MusicServiceItem) -> Void)? = nil
    var onHide: ((MusicServiceItem) -> Void)? = nil
    var onDeletePlaylist: ((MusicServiceItem) -> Void)? = nil

    #if os(macOS)
    @State private var isHovering = false
    #endif

    private var placeholderSymbol: String {
        if item.isArtist {
            return "person.fill"
        }
        return item.isContainer ? "music.note.list" : "music.note"
    }

    private var contextMenuItems: [MediaContextMenuItem] {
        MediaCollectionContextMenuBuilder.makeItems(
            item: item,
            onPlay: onPlay,
            onEnqueue: onEnqueue,
            onUnlike: onUnlike,
            isPinned: isPinned,
            onTogglePin: onTogglePin,
            onHide: onHide,
            onDeletePlaylist: onDeletePlaylist
        )
    }

    var body: some View {
        let cardContent = VStack(alignment: .leading, spacing: 12) {
            artworkSection

            Button {
                handleCardTap()
            } label: {
                VStack(alignment: item.isArtist ? .center : .leading, spacing: 4) {
                    Text(item.title)
                        .appTextStyle(.mediaCardTitle)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(item.isArtist ? .center : .leading)
                        .lineLimit(1)

                    if !item.isArtist && !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .appTextStyle(.mediaCardDescription)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: item.isArtist ? .center : .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }

        #if os(macOS)
        cardContent
            .zIndex(isHovering ? 1 : 0)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.16)) {
                    isHovering = hovering
                }
            }
        #else
        cardContent
        #endif
    }

    @ViewBuilder
    private var artworkSection: some View {
        #if os(iOS)
        NativeContextMenuContainer(
            cornerRadius: 16,
            isCircular: item.isArtist,
            accessibilityLabel: item.title,
            onTap: handleCardTap,
            menuItems: contextMenuItems.asNativeContextMenuItems()
        ) {
            ArtworkView(
                url: item.artworkURL,
                cornerRadius: 16,
                maxPixelSize: 480,
                isCircular: item.isArtist,
                placeholderSymbol: placeholderSymbol
            )
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        #else
        Button {
            handleCardTap()
        } label: {
            ArtworkView(
                url: item.artworkURL,
                cornerRadius: 16,
                maxPixelSize: 480,
                isCircular: item.isArtist,
                placeholderSymbol: placeholderSymbol
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.subtitle.isEmpty || item.isArtist ? item.title : String(localized: "\(item.title)，\(item.subtitle)"))
        .overlay(alignment: .bottomTrailing) {
            if item.supportsHoverPlay && isHovering {
                Button {
                    onPlay(item)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .help(String(localized: "立即播放"))
                .accessibilityLabel("播放「\(item.title)」")
                .padding(16)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .contextMenu {
            MediaContextMenuContent(items: contextMenuItems)
        }
        .cardHoverEffect(isHovering: isHovering)
        #endif
    }

    private func handleCardTap() {
        if item.isBrowsable {
            onOpen(item)
        } else if item.canPlay {
            onPlay(item)
        }
    }
}

#if DEBUG
#Preview("媒体卡片 · 歌单 / 艺人") {
    let playlist = MusicServiceItem(
        id: "preview-playlist",
        title: "深夜循环的华语精选",
        subtitle: "32 首歌曲 · 网易云精选",
        artworkURL: nil,
        itemType: "playlist",
        isContainer: true,
        canPlay: true,
        canEnumerate: true,
        durationSeconds: 0,
        mimeType: ""
    )
    let album = MusicServiceItem(
        id: "preview-album",
        title: "漫游指南",
        subtitle: "林海与乐队",
        artworkURL: nil,
        itemType: "album",
        isContainer: true,
        canPlay: true,
        canEnumerate: true,
        durationSeconds: 0,
        mimeType: ""
    )
    let artist = MusicServiceItem(
        id: "preview-artist",
        title: "林海与乐队",
        subtitle: "",
        artworkURL: nil,
        itemType: "artist",
        isContainer: true,
        canPlay: false,
        canEnumerate: true,
        durationSeconds: 0,
        mimeType: ""
    )

    HStack(alignment: .top, spacing: 24) {
        MediaItemCardView(item: playlist, onOpen: { _ in }, onPlay: { _ in })
            .frame(width: 180)
        MediaItemCardView(item: album, onOpen: { _ in }, onPlay: { _ in })
            .frame(width: 180)
        MediaItemCardView(item: artist, onOpen: { _ in }, onPlay: { _ in })
            .frame(width: 150)
    }
    .padding(24)
}
#endif
