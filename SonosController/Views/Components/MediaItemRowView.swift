import SwiftUI

/// 可复用的歌单/专辑/艺人列表行组件，用于二级页面的列表视图模式。
/// 交互规则与 `MediaItemCardView` 保持一致。
struct MediaItemRowView: View {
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

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var artworkSize: CGFloat {
        isCompactWidth ? 48 : 64
    }

    private var placeholderSymbol: String {
        if item.isArtist {
            return "person.fill"
        }
        return item.isContainer ? "music.note.list" : "music.note"
    }

    var body: some View {
        let row = HStack(spacing: 16) {
            ArtworkView(
                url: item.artworkURL,
                cornerRadius: 8,
                maxPixelSize: 180,
                isCircular: item.isArtist,
                usesConcentricCorners: true,
                placeholderSymbol: placeholderSymbol
            )
            .frame(width: artworkSize, height: artworkSize)
            #if os(macOS)
            .overlay {
                if item.supportsHoverPlay && isHovering {
                    playButton
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            #endif

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .appTextStyle(.trackRowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .appTextStyle(.trackRowMetadata)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingControls
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background {
            #if os(macOS)
            if isHovering {
                RoundedRectangle(cornerRadius: 16)
                    .fill(.quaternary.opacity(0.6))
            }
            #endif
        }
        .containerShape(.rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .onTapGesture {
            handleRowTap()
        }
        .accessibilityAddTraits((item.isBrowsable || item.canPlay) ? .isButton : [])
        .contextMenu {
            MediaContextMenuContent(
                items: MediaCollectionContextMenuBuilder.makeItems(
                    item: item,
                    onPlay: onPlay,
                    onEnqueue: onEnqueue,
                    onUnlike: onUnlike,
                    isPinned: isPinned,
                    onTogglePin: onTogglePin,
                    onHide: onHide,
                    onDeletePlaylist: onDeletePlaylist
                )
            )
        }

        #if os(macOS)
        row
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
        #else
        row
        #endif
    }

    @ViewBuilder
    private var trailingControls: some View {
        if item.isBrowsable {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    #if os(macOS)
    private var playButton: some View {
        Button {
            onPlay(item)
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .help(String(localized: "立即播放"))
        .accessibilityLabel("播放「\(item.title)」")
    }
    #endif

    private func handleRowTap() {
        if item.isBrowsable {
            onOpen(item)
        } else if item.canPlay {
            onPlay(item)
        }
    }
}

#if DEBUG
private struct MediaItemRowPreviewList: View {
    private let items: [MusicServiceItem] = [
        MusicServiceItem(
            id: "preview-row-playlist",
            title: "清晨咖啡馆轻音乐",
            subtitle: "24 首歌曲 · 网易云精选",
            artworkURL: nil,
            itemType: "playlist",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-row-folder",
            title: "华语流行分类",
            subtitle: "精选歌单合集",
            artworkURL: nil,
            itemType: "collection",
            isContainer: true,
            canPlay: false,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-row-artist",
            title: "苏晚晴",
            subtitle: "艺人",
            artworkURL: nil,
            itemType: "artist",
            isContainer: true,
            canPlay: false,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(items) { item in
                MediaItemRowView(item: item, onOpen: { _ in }, onPlay: { _ in })
            }
        }
        .padding(16)
    }
}

#Preview("媒体列表行") {
    MediaItemRowPreviewList()
    #if os(macOS)
        .frame(width: 520)
    #endif
}
#endif
