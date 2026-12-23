import SwiftUI

/// 首页「专属推荐」大卡片（如每日推荐、私人 FM）。
/// 支持有封面与无封面渐变两种展示样式，并按屏幕尺寸类别自适应卡片宽高。
struct FeaturedRecommendCardView: View {
    let item: MusicServiceItem
    let onOpen: (MusicServiceItem) -> Void
    let onPlay: (MusicServiceItem) -> Void
    var onEnqueue: ((MusicServiceItem) -> Void)? = nil
    var onUnlike: ((MusicServiceItem) -> Void)? = nil
    var isPinned: Bool = false
    var onTogglePin: ((MusicServiceItem) -> Void)? = nil

    @Environment(\.redactionReasons) private var redactionReasons
    @State private var isHovering = false
    @State private var isCardVisible = true
    @State private var extractedFeatureColor: (url: URL, color: ArtworkFeatureColor)?
	@ScaledMetric(relativeTo: .largeTitle) private var gradientTitleSize: CGFloat = 40
    @ScaledMetric(relativeTo: .largeTitle) private var compactGradientTitleSize: CGFloat = 32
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

    private var cardSize: CGSize {
        isCompactWidth ? CGSize(width: 224, height: 280) : CGSize(width: 280, height: 352)
    }

    private var footerHeight: CGFloat {
        cardSize.height - cardSize.width
    }

    private var footerPadding: CGFloat {
        isCompactWidth ? 12 : 16
    }

    private var playButtonSize: CGFloat {
        isCompactWidth ? 36 : 40
    }

    private var cornerRadius: CGFloat {
        isCompactWidth ? 24 : 36
    }

    private var cardBaseColor: Color {
        if let featureColor = resolvedFeatureColor {
            return Color(red: featureColor.red, green: featureColor.green, blue: featureColor.blue)
        }
        return Color(red: 16.0 / 255.0, green: 16.0 / 255.0, blue: 16.0 / 255.0)
    }

    private var resolvedFeatureColor: ArtworkFeatureColor? {
        guard let url = item.artworkURL else { return nil }
        if let extractedFeatureColor, extractedFeatureColor.url == url {
            return extractedFeatureColor.color
        }
        return ArtworkCacheStore.shared.cachedFeatureColor(for: url)
    }

    private var usesGradientStyle: Bool {
        item.artworkURL == nil || item.isPersonalFM
    }

    var body: some View {
        Button {
            handleCardTap()
        } label: {
            cardContent
                .frame(width: cardSize.width, height: cardSize.height)
                .clipShape(.rect(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
						.strokeBorder(.quaternary, lineWidth: 1)
                }
                .contentShape(.rect(cornerRadius: cornerRadius))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            if item.supportsHoverPlay && isHovering {
                Button {
                    onPlay(item)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: isCompactWidth ? 15 : 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: playButtonSize, height: playButtonSize)
                        .contentShape(.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .help(String(localized: "立即播放"))
                .accessibilityLabel("播放「\(item.displayTitle)」")
                .padding(.trailing, footerPadding)
                .padding(.bottom, (footerHeight - playButtonSize) / 2)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .cardHoverEffect(isHovering: isHovering)
        .zIndex(isHovering ? 1 : 0)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
        .task(id: item.artworkURL) {
            guard !usesGradientStyle, let url = item.artworkURL else {
                extractedFeatureColor = nil
                return
            }
            if let cached = ArtworkCacheStore.shared.cachedFeatureColor(for: url) {
                extractedFeatureColor = (url, cached)
                return
            }
            let color = await ArtworkCacheStore.shared.featureColor(for: url, maxPixelSize: 700)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.1)) {
                extractedFeatureColor = color.map { (url, $0) }
            }
        }
        .onAppear {
            isCardVisible = true
        }
        .onDisappear {
            isCardVisible = false
        }
        .contextMenu {
            MediaContextMenuContent(
                items: MediaCollectionContextMenuBuilder.makeItems(
                    item: item,
                    onPlay: onPlay,
                    onEnqueue: onEnqueue,
                    onUnlike: onUnlike,
                    isPinned: isPinned,
                    onTogglePin: onTogglePin
                )
            )
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        if redactionReasons.contains(.placeholder) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(.quaternary)
                    .frame(width: cardSize.width, height: cardSize.width)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .appTextStyle(.featuredCardTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .appTextStyle(.featuredCardDescription)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, footerPadding)
                .frame(width: cardSize.width, height: footerHeight, alignment: .leading)
                .background(.quaternary.opacity(0.45))
            }
        } else if usesGradientStyle {
            ZStack(alignment: .topLeading) {
                if item.isPersonalFM {
                    FlowingGradientArtworkView(isPaused: !isCardVisible)
                } else {
                    RadialGradient(
                        colors: [
                            Color(red: 0.0, green: 1.0, blue: 169.0 / 255.0),
                            Color(red: 0.0, green: 21.0 / 255.0, blue: 1.0)
                        ],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: hypot(cardSize.width, cardSize.height)
                    )
                }

                Text(item.displayTitle)
					.font(
						.system(size: isCompactWidth ? compactGradientTitleSize : gradientTitleSize)
						.weight(.black).width(.expanded)
					)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .padding(isCompactWidth ? 20 : 24)
            }
        } else {
            VStack(spacing: 0) {
                ArtworkView(
                    url: item.artworkURL,
                    cornerRadius: 0,
                    maxPixelSize: 700,
                    aspectRatio: 1,
                    showsBorder: false,
                    placeholderSymbol: "sparkles"
                )
                .frame(width: cardSize.width, height: cardSize.width)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .appTextStyle(.featuredCardTitle)
						.foregroundStyle(.white)
                        .lineLimit(1)

                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .appTextStyle(.featuredCardDescription)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, (item.supportsHoverPlay && isHovering) ? playButtonSize + 8 : 0)
                .padding(.horizontal, footerPadding)
                .frame(width: cardSize.width, height: footerHeight)
                .environment(\.colorScheme, .dark)
            }
            .background(cardBaseColor)
        }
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
private extension MusicServiceItem {
    static let previewDailyRecommend = MusicServiceItem(
        id: "preview-daily-recommend",
        title: "每日推荐",
        subtitle: "根据你的音乐口味每日更新",
        artworkURL: URL(string: "https://example.invalid/daily.jpg"),
        itemType: "playlist",
        isContainer: true,
        canPlay: true,
        canEnumerate: true,
        durationSeconds: 0,
        mimeType: ""
    )

    static let previewPrivateFM = MusicServiceItem(
        id: "preview-private-fm",
        title: "私人电台",
        subtitle: "随时发现好音乐",
        artworkURL: nil,
        itemType: "stream",
        isContainer: false,
        canPlay: true,
        canEnumerate: false,
        durationSeconds: 0,
        mimeType: ""
    )
}

private struct FeaturedRecommendPreviewRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("专属推荐")
                .appTextStyle(.sectionTitle)
                .foregroundStyle(.primary)

            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    FeaturedRecommendCardView(
                        item: .previewDailyRecommend,
                        onOpen: { _ in },
                        onPlay: { _ in }
                    )
                    FeaturedRecommendCardView(
                        item: .previewPrivateFM,
                        onOpen: { _ in },
                        onPlay: { _ in }
                    )
                    FeaturedRecommendCardView(
                        item: MusicServiceItem.skeletonFeaturedCards[0],
                        onOpen: { _ in },
                        onPlay: { _ in }
                    )
                    .skeletonLoading()
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(24)
    }
}

#Preview("专属推荐卡片") {
    FeaturedRecommendPreviewRow()
    #if os(macOS)
        .frame(width: 960, height: 460)
    #endif
}
#endif
