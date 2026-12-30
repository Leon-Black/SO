import SwiftUI

/// 为任意视图开启系统原生占位遮罩（Skeleton），并叠加适配深浅色模式与无障碍设置的轻量流光动画。
private struct SkeletonLoadingModifier: ViewModifier {
    private static let shimmerDuration: TimeInterval = 1.45

    let isActive: Bool
    let accessibilityLabel: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var animationStartDate: Date = .now

    private var shouldPauseShimmer: Bool {
        reduceMotion || scenePhase == .background
    }

    func body(content: Content) -> some View {
        if isActive {
            skeletonContent(content)
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .onAppear {
                    animationStartDate = .now
                }
        } else {
            content
        }
    }

    @ViewBuilder
    private func skeletonContent(_ content: Content) -> some View {
        if reduceMotion {
            content
                .opacity(0.75)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPauseShimmer)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(animationStartDate))
                let phase = elapsed.truncatingRemainder(dividingBy: Self.shimmerDuration) / Self.shimmerDuration
                let shimmerProgress = CGFloat(-1.0 + phase * 3.0)

                content
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.45), location: 0.0),
                                .init(color: .black.opacity(0.45), location: 0.32),
                                .init(color: .black.opacity(1.0), location: 0.5),
                                .init(color: .black.opacity(0.45), location: 0.68),
                                .init(color: .black.opacity(0.45), location: 1.0)
                            ],
                            startPoint: UnitPoint(x: shimmerProgress - 0.6, y: shimmerProgress - 0.3),
                            endPoint: UnitPoint(x: shimmerProgress + 0.6, y: shimmerProgress + 0.3)
                        )
                    }
            }
        }
    }
}

extension View {
    /// 以系统原生占位遮罩和流光动效呈现加载骨架。
    func skeletonLoading(
        _ isActive: Bool = true,
        accessibilityLabel: String = String(localized: "正在加载内容")
    ) -> some View {
        modifier(
            SkeletonLoadingModifier(
                isActive: isActive,
                accessibilityLabel: accessibilityLabel
            )
        )
    }
}

// MARK: - 骨架占位假数据

extension MusicServiceItem {
    /// 首页「专属推荐」大卡片的占位数据。
    static let skeletonFeaturedCards: [MusicServiceItem] = [
        .skeletonCard(id: "skeleton-featured-1", title: "每日歌曲推荐精选", subtitle: "根据你的音乐口味生成"),
        .skeletonCard(id: "skeleton-featured-2", title: "私人漫游电台", subtitle: "随时发现好音乐"),
        .skeletonCard(id: "skeleton-featured-3", title: "最近常听的歌单", subtitle: "精选 30 首热门曲目")
    ]

    /// 通用媒体卡片网格的占位数据。
    static func skeletonCards(prefix: String, count: Int, isArtist: Bool = false) -> [MusicServiceItem] {
        let sampleTitles = [
            "深夜循环的华语精选",
            "清晨咖啡馆轻音乐",
            "城市漫步独立摇滚",
            "经典原声大碟合集",
            "周末午后爵士时光",
            "运动节拍精选歌单",
            "专注工作纯音乐",
            "流行热歌精选榜单"
        ]
        let sampleSubtitles = [
            "32 首歌曲",
            "网易云精选",
            "24 首歌曲",
            "热门歌单",
            "18 首歌曲",
            "官方推荐"
        ]

        return (0..<count).map { index in
            skeletonCard(
                id: "\(prefix)-\(index)",
                title: sampleTitles[index % sampleTitles.count],
                subtitle: isArtist ? "" : sampleSubtitles[index % sampleSubtitles.count],
                isArtist: isArtist
            )
        }
    }

    /// 曲目列表行的占位数据。
    static func skeletonTracks(prefix: String, count: Int) -> [MusicServiceItem] {
        let sampleTitles = [
            "晴天里的微风轻轻吹过",
            "夜空中最亮的星光",
            "城市角落的旧唱片店",
            "雨后初晴的午后时光",
            "海边日落与慢节拍",
            "穿过隧道后的霓虹灯",
            "写给夏天的最后一首歌",
            "清晨七点的电车窗外"
        ]
        let sampleArtists = [
            "林海与乐队",
            "陈默",
            "北方信号",
            "苏晚晴",
            "白日梦俱乐部",
            "周屿"
        ]
        let sampleAlbums = [
            "漫游指南",
            "蓝色海岸线",
            "城市夜话",
            "光影集",
            "拾光纪事",
            "夏日回响"
        ]
        let sampleDurations: [Double] = [234, 198, 265, 212, 248, 186, 275, 220]

        return (0..<count).map { index in
            let artist = sampleArtists[index % sampleArtists.count]
            let album = sampleAlbums[index % sampleAlbums.count]
            return MusicServiceItem(
                id: "\(prefix)-\(index)",
                title: sampleTitles[index % sampleTitles.count],
                subtitle: "\(artist) · \(album)",
                artist: artist,
                album: album,
                artworkURL: nil,
                itemType: "track",
                isContainer: false,
                canPlay: true,
                canEnumerate: false,
                durationSeconds: sampleDurations[index % sampleDurations.count],
                mimeType: ""
            )
        }
    }

    private static func skeletonCard(
        id: String,
        title: String,
        subtitle: String,
        isArtist: Bool = false
    ) -> MusicServiceItem {
        MusicServiceItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artworkURL: nil,
            itemType: isArtist ? "artist" : "playlist",
            isContainer: true,
            canPlay: false,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    }
}

extension MediaGridSection {
    /// 音乐库与发现页通用的分组骨架数据。
    static let skeletonSections: [MediaGridSection] = [
        MediaGridSection(
            id: "skeleton-section-1",
            title: "精选内容分组标题",
            items: MusicServiceItem.skeletonCards(prefix: "skeleton-grid-1", count: 6)
        ),
        MediaGridSection(
            id: "skeleton-section-2",
            title: "更多推荐歌单列表",
            items: MusicServiceItem.skeletonCards(prefix: "skeleton-grid-2", count: 6)
        )
    ]
}

extension LyricLine {
    /// 歌词区域的占位数据（长短错落，贴近真实歌词节奏）。
    static let skeletonLines: [LyricLine] = [
        LyricLine(id: 0, time: nil, text: "微风吹过安静的街道", translation: nil),
        LyricLine(id: 1, time: nil, text: "远处的灯光一点点亮起", translation: nil),
        LyricLine(id: 2, time: nil, text: "耳机里循环着熟悉的旋律和节拍", translation: nil),
        LyricLine(id: 3, time: nil, text: "时间在黄昏里慢了下来", translation: nil),
        LyricLine(id: 4, time: nil, text: "记下此刻所有温柔的瞬间", translation: nil),
        LyricLine(id: 5, time: nil, text: "晚风带来雨后的清香", translation: nil),
        LyricLine(id: 6, time: nil, text: "等待下一段副歌响起", translation: nil)
    ]
}

#if DEBUG
#Preview("骨架屏加载效果") {
    VStack(alignment: .leading, spacing: 24) {
        Text("精选推荐")
            .appTextStyle(.sectionTitle)

        HStack(spacing: 16) {
            ForEach(MusicServiceItem.skeletonCards(prefix: "preview-skeleton", count: 3)) { item in
                MediaItemCardView(item: item, onOpen: { _ in }, onPlay: { _ in })
                    .frame(width: 160)
            }
        }
    }
    .padding(24)
    .skeletonLoading()
}
#endif
