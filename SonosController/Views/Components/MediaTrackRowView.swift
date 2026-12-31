import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 歌单、艺术家详情页与沉浸式播放队列共用的通用单曲列表行骨架。
struct TrackListRowView: View {
    enum Appearance: Equatable {
        case standard
        case immersive(isCurrent: Bool, isHistory: Bool)
    }

    var index: Int? = nil
    let title: String
    let subtitle: String
    let album: String
    let artist: String
    let artistNames: [String]
    let artworkURL: URL?
    var fallbackArtworkURL: URL? = nil
    let durationSeconds: Double
    var canPlay: Bool = true
    var hasAlbumLinkTarget: Bool = false
    var hasArtistLinkTarget: Bool = false
    var appearance: Appearance = .standard
    var showsReorderHandle: Bool = false
    var suppressesHover: Bool = false
    var embedsInteractiveGestures: Bool = true
    let onPlay: () -> Void
    var onPlayNext: (() -> Void)? = nil
    var onEnqueue: (() -> Void)? = nil
    var onRemoveFromQueue: (() -> Void)? = nil
    var isLiked: Bool = false
    var onToggleLike: (() -> Void)? = nil
    var targetPlaylists: [NetEaseWebPlaylist] = []
    var onAddToPlaylist: ((NetEaseWebPlaylist) -> Void)? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var onPromptLoginForPlaylist: (() -> Void)? = nil
    var onOpenAlbum: (() -> Void)? = nil
    var onOpenArtist: ((String) -> Void)? = nil

    @State private var isHovering = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .footnote) private var indexColumnWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .footnote) private var durationColumnWidth: CGFloat = 52
    #else
    @ScaledMetric(relativeTo: .body) private var indexColumnWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var durationColumnWidth: CGFloat = 52
    #endif

    private let outerCornerRadius: CGFloat = 14
    private let innerMinCornerRadius: CGFloat = 6

    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var formattedDuration: String {
        guard durationSeconds.isFinite, durationSeconds > 0 else { return "" }
        let total = Int(durationSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var canOpenAlbum: Bool {
        hasAlbumLinkTarget && onOpenAlbum != nil
    }

    private var canOpenArtist: Bool {
        hasArtistLinkTarget && onOpenArtist != nil
    }

    private var isImmersiveAppearance: Bool {
        if case .immersive = appearance {
            return true
        }
        return false
    }

    private var compactArtworkSize: CGFloat {
        isImmersiveAppearance ? 56 : 48
    }

    private var compactContentSpacing: CGFloat {
        isImmersiveAppearance ? 16 : 12
    }

    private var effectiveIsHovering: Bool {
        !suppressesHover && isHovering
    }

    private var rowOpacity: Double {
        if case .immersive(_, let isHistory) = appearance, isHistory && !effectiveIsHovering {
            return 0.45
        }
        return 1.0
    }

    #if os(iOS)
    private var iOSAccessibilityLabel: String {
        subtitle.isEmpty ? title : String(localized: "\(title)，\(subtitle)")
    }
    #endif

    private var contextMenuItems: [MediaContextMenuItem] {
        TrackContextMenuBuilder.makeItems(
            canPlay: canPlay,
            onPlay: onPlay,
            onPlayNext: onPlayNext,
            onEnqueue: onEnqueue,
            onRemoveFromQueue: onRemoveFromQueue,
            isLiked: isLiked,
            onToggleLike: onToggleLike,
            targetPlaylists: targetPlaylists,
            onAddToPlaylist: onAddToPlaylist,
            onRemoveFromPlaylist: onRemoveFromPlaylist,
            onPromptLoginForPlaylist: onPromptLoginForPlaylist,
            canOpenAlbum: canOpenAlbum,
            onOpenAlbum: onOpenAlbum,
            canOpenArtist: canOpenArtist,
            artist: artist,
            artistNames: artistNames,
            onOpenArtist: onOpenArtist
        )
    }

    var body: some View {
        #if os(iOS)
        if embedsInteractiveGestures {
            NativeContextMenuContainer(
                cornerRadius: outerCornerRadius,
                previewBackgroundColor: isImmersiveAppearance ? .black : .systemBackground,
                accessibilityLabel: iOSAccessibilityLabel,
                onTap: isCompactWidth ? { handleRowTap() } : nil,
                menuItems: contextMenuItems.asNativeContextMenuItems()
            ) {
                if isCompactWidth {
                    rowContent
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background {
                            iosRowBackground
                        }
                        .containerShape(.rect(cornerRadius: outerCornerRadius))
                } else {
                    rowContent
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background {
                            iosRowBackground
                        }
                        .containerShape(.rect(cornerRadius: outerCornerRadius))
                        .contentShape(.rect(cornerRadius: outerCornerRadius))
                        .onTapGesture {
                            handleRowTap()
                        }
                        .accessibilityAddTraits(canPlay ? .isButton : [])
                }
            }
            .opacity(rowOpacity)
        } else {
            rowContent
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background {
                    iosRowBackground
                }
                .containerShape(.rect(cornerRadius: outerCornerRadius))
                .opacity(rowOpacity)
        }
        #else
        rowContent
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background {
                macRowBackground
            }
            .containerShape(.rect(cornerRadius: outerCornerRadius))
            .opacity(rowOpacity)
            .contentShape(.rect(cornerRadius: outerCornerRadius))
            .onTapGesture {
                handleRowTap()
            }
            .accessibilityAddTraits(canPlay ? .isButton : [])
            .onHover { hovering in
                guard !suppressesHover else {
                    if isHovering {
                        isHovering = false
                    }
                    return
                }
                withAnimation(.easeInOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
            .onChange(of: suppressesHover) { _, suppressed in
                if suppressed {
                    isHovering = false
                }
            }
            .contextMenu {
                MediaContextMenuContent(items: contextMenuItems)
            }
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private var iosRowBackground: some View {
        if case .immersive(let isCurrent, _) = appearance, isCurrent {
            RoundedRectangle(cornerRadius: outerCornerRadius)
                .fill(.white.opacity(0.2))
        }
    }
    #endif

    #if os(macOS)
    @ViewBuilder
    private var macRowBackground: some View {
        switch appearance {
        case .standard:
            if effectiveIsHovering {
                RoundedRectangle(cornerRadius: outerCornerRadius)
                    .fill(.quaternary.opacity(0.6))
            }
        case .immersive(let isCurrent, _):
            if isCurrent {
                RoundedRectangle(cornerRadius: outerCornerRadius)
                    .fill(.white.opacity(0.2))
            } else if effectiveIsHovering {
                RoundedRectangle(cornerRadius: outerCornerRadius)
                    .fill(.white.opacity(0.1))
            }
        }
    }
    #endif

    private func handleRowTap() {
        if canPlay {
            onPlay()
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        if isCompactWidth {
            HStack(spacing: compactContentSpacing) {
                ArtworkView(
                    url: artworkURL,
                    fallbackURL: fallbackArtworkURL,
                    cornerRadius: innerMinCornerRadius,
                    maxPixelSize: 168,
                    usesConcentricCorners: true,
                    placeholderSymbol: "music.note"
                )
                .frame(width: compactArtworkSize, height: compactArtworkSize)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .appTextStyle(.trackRowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .appTextStyle(.trackRowMetadata)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !formattedDuration.isEmpty {
                    Text(formattedDuration)
                        .appTextStyle(.trackRowMetadata)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                if showsReorderHandle {
                    reorderHandleView(compact: true)
                }
            }
        } else {
            HStack(spacing: 16) {
                if let index {
                    Group {
                        if isHovering && canPlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                        } else {
                            Text("\(index)")
                                .appTextStyle(.trackRowMetadata)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .frame(width: indexColumnWidth, alignment: .center)
                }

                ArtworkView(
                    url: artworkURL,
                    fallbackURL: fallbackArtworkURL,
                    cornerRadius: innerMinCornerRadius,
                    maxPixelSize: 132,
                    usesConcentricCorners: true,
                    placeholderSymbol: "music.note"
                )
                .frame(width: 48, height: 48)

                HStack(spacing: 16) {
                    Text(title)
                        .appTextStyle(.trackRowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Group {
                        if canOpenArtist, let onOpenArtist, !artistNames.isEmpty {
                            HStack(spacing: 0) {
                                ForEach(artistNames.enumerated(), id: \.offset) { offset, artistName in
                                    if offset > 0 {
                                        Text(" / ")
                                            .appTextStyle(.trackRowMetadata)
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                    }
                                    TrackMetadataLinkButton(title: artistName) {
                                        onOpenArtist(artistName)
                                    }
                                }
                            }
                            .lineLimit(1)
                        } else {
                            let artistText = artist.isEmpty ? subtitle : artist
                            Text(artistText)
                                .appTextStyle(.trackRowMetadata)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Group {
                        if canOpenAlbum, let onOpenAlbum, !album.isEmpty {
                            TrackMetadataLinkButton(title: album, action: onOpenAlbum)
                        } else {
                            Text(album)
                                .appTextStyle(.trackRowMetadata)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(formattedDuration)
                        .appTextStyle(.trackRowMetadata)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: durationColumnWidth, alignment: .trailing)

                    if showsReorderHandle {
                        reorderHandleView(compact: false)
                    }
                }
            }
        }
    }

    private func reorderHandleView(compact: Bool) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: compact ? 32 : 24, height: compact ? 44 : 36, alignment: .center)
            .accessibilityHidden(true)
    }
}

/// 歌单与艺术家二级详情页复用的单曲列表行组件（对应设计稿 `Playlist/List Item`）。
struct MediaTrackRowView: View {
    let index: Int
    let item: MusicServiceItem
    let onPlay: (MusicServiceItem) -> Void
    var onPlayNext: ((MusicServiceItem) -> Void)? = nil
    var onEnqueue: ((MusicServiceItem) -> Void)? = nil
    var isLiked: Bool = false
    var onToggleLike: ((MusicServiceItem) -> Void)? = nil
    var targetPlaylists: [NetEaseWebPlaylist] = []
    var onAddToPlaylist: ((MusicServiceItem, NetEaseWebPlaylist) -> Void)? = nil
    var onRemoveFromPlaylist: ((MusicServiceItem) -> Void)? = nil
    var onPromptLoginForPlaylist: (() -> Void)? = nil
    var onOpenAlbum: ((MusicServiceItem) -> Void)? = nil
    var onOpenArtist: ((MusicServiceItem, String) -> Void)? = nil

    var body: some View {
        TrackListRowView(
            index: index,
            title: item.title,
            subtitle: item.subtitle,
            album: item.album,
            artist: item.artist,
            artistNames: item.artistNames,
            artworkURL: item.artworkURL,
            durationSeconds: item.durationSeconds,
            canPlay: item.canPlay,
            hasAlbumLinkTarget: item.hasAlbumLinkTarget,
            hasArtistLinkTarget: item.hasArtistLinkTarget,
            appearance: .standard,
            onPlay: { onPlay(item) },
            onPlayNext: onPlayNext.map { handler in { handler(item) } },
            onEnqueue: onEnqueue.map { handler in { handler(item) } },
            isLiked: isLiked,
            onToggleLike: onToggleLike.map { handler in { handler(item) } },
            targetPlaylists: targetPlaylists,
            onAddToPlaylist: onAddToPlaylist.map { handler in { playlist in handler(item, playlist) } },
            onRemoveFromPlaylist: onRemoveFromPlaylist.map { handler in { handler(item) } },
            onPromptLoginForPlaylist: onPromptLoginForPlaylist,
            onOpenAlbum: onOpenAlbum.map { handler in { handler(item) } },
            onOpenArtist: onOpenArtist.map { handler in { artistName in handler(item, artistName) } }
        )
    }
}

private struct TrackMetadataLinkButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .appTextStyle(.trackRowMetadata)
                .foregroundStyle(isHovering ? .primary : .secondary)
                .underline(isHovering)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

#if DEBUG
private struct MediaTrackRowPreviewList: View {
    private let sampleIndices = [1, 42, 100, 1280]
    private let tracks = MusicServiceItem.skeletonTracks(prefix: "preview-track", count: 4)

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(zip(sampleIndices, tracks)), id: \.1.id) { index, track in
                MediaTrackRowView(
                    index: index,
                    item: track,
                    onPlay: { _ in },
                    onEnqueue: { _ in },
                    onOpenAlbum: { _ in },
                    onOpenArtist: { _, _ in }
                )
            }
        }
        .padding(16)
    }
}

#Preview("曲目行") {
    MediaTrackRowPreviewList()
    #if os(macOS)
        .frame(width: 780)
    #endif
}
#endif
