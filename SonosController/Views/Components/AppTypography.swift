import SwiftUI

/// 应用级业务排版令牌，将统一的界面语义角色映射到各平台最贴合原生规范的系统语义字体。
/// 所有样式均基于系统原生文本样式，完整支持系统级动态字体缩放与无障碍粗体文本设置。
enum AppTextStyle {
    /// 首页及内容区的分组标题（macOS 22pt 一级标题加粗，iOS 22pt 二级标题加粗）。
    case sectionTitle
    /// 专属推荐大卡片的底部主标题（macOS 26pt 大标题超粗，iOS 22pt 二级标题超粗）。
    case featuredCardTitle
    /// 专属推荐大卡片的底部描述文字（macOS 13pt 正文，iOS 13pt 脚注）。
    case featuredCardDescription
    /// 歌单/专辑等网格卡片的主标题（macOS 15pt 三级标题加粗，iOS 15pt 副标题加粗）。
    case mediaCardTitle
    /// 歌单/专辑等网格卡片的描述文字（macOS 13pt 正文，iOS 13pt 脚注）。
    case mediaCardDescription
    /// 歌单/艺术家二级详情页的头部主标题（macOS 26pt 大标题加粗，iOS 28pt 一级标题加粗）。
    case detailHeaderTitle
    /// 歌单/艺术家二级详情页的头部描述文字（macOS 15pt 三级标题，iOS 15pt 副标题）。
    case detailHeaderDescription
    /// 曲目列表行的歌曲主标题（macOS 13pt 正文加粗，iOS 15pt 副标题加粗）。
    case trackRowTitle
    /// 曲目列表行的序号、专辑、歌手与时长等次要信息（macOS 13pt 正文，iOS 13pt 脚注）。
    case trackRowMetadata
    /// 空状态提示的主标题（macOS 二级标题加粗，iOS 二级标题加粗）。
    case emptyStateTitle
    /// 空状态提示的说明文字（macOS 正文，iOS 副标题）。
    case emptyStateDescription

    var font: Font {
        #if os(iOS)
        switch self {
        case .sectionTitle:
            .title3.bold()
        case .featuredCardTitle:
			.headline.weight(.black).width(.expanded)
        case .featuredCardDescription:
            .footnote
        case .mediaCardTitle:
            .subheadline.bold()
        case .mediaCardDescription:
            .footnote
        case .detailHeaderTitle:
            .title2.bold()
        case .detailHeaderDescription:
            .subheadline
        case .trackRowTitle:
			.subheadline.bold()
        case .trackRowMetadata:
			.footnote
        case .emptyStateTitle:
            .title3.bold()
        case .emptyStateDescription:
            .subheadline
        }
        #else
        switch self {
        case .sectionTitle:
            .title.bold()
        case .featuredCardTitle:
			.title2.weight(.black).width(.expanded)
        case .featuredCardDescription:
            .body
        case .mediaCardTitle:
            .title3.bold()
        case .mediaCardDescription:
            .body
        case .detailHeaderTitle:
			.largeTitle.bold()
        case .detailHeaderDescription:
			.body
        case .trackRowTitle:
            .body.bold()
        case .trackRowMetadata:
            .body
        case .emptyStateTitle:
            .title2.bold()
        case .emptyStateDescription:
            .body
        }
        #endif
    }
}

extension View {
    func appTextStyle(_ style: AppTextStyle) -> some View {
        font(style.font)
    }
}

#if DEBUG
private struct AppTypographyPreviewRow: View {
    let name: String
    let sample: String
    let style: AppTextStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(sample)
                .appTextStyle(style)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("排版字号总览") {
    ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            AppTypographyPreviewRow(name: "分组标题 · sectionTitle", sample: "专属推荐", style: .sectionTitle)
            AppTypographyPreviewRow(name: "专属推荐卡片标题 · featuredCardTitle", sample: "每日推荐", style: .featuredCardTitle)
            AppTypographyPreviewRow(name: "专属推荐卡片描述 · featuredCardDescription", sample: "根据你的音乐口味生成", style: .featuredCardDescription)
            Divider()
            AppTypographyPreviewRow(name: "媒体卡片标题 · mediaCardTitle", sample: "深夜循环的华语精选", style: .mediaCardTitle)
            AppTypographyPreviewRow(name: "媒体卡片描述 · mediaCardDescription", sample: "32 首歌曲 · 网易云精选", style: .mediaCardDescription)
            Divider()
            AppTypographyPreviewRow(name: "详情页头部标题 · detailHeaderTitle", sample: "我喜欢的音乐", style: .detailHeaderTitle)
            AppTypographyPreviewRow(name: "详情页头部描述 · detailHeaderDescription", sample: "收录近期反复循环的精选曲目与现场版本。", style: .detailHeaderDescription)
            Divider()
            AppTypographyPreviewRow(name: "曲目行标题 · trackRowTitle", sample: "晴天里的微风轻轻吹过", style: .trackRowTitle)
            AppTypographyPreviewRow(name: "曲目行元信息 · trackRowMetadata", sample: "林海与乐队 · 漫游指南 · 03:54", style: .trackRowMetadata)
            Divider()
            AppTypographyPreviewRow(name: "空状态标题 · emptyStateTitle", sample: "尚未登录网易云音乐", style: .emptyStateTitle)
            AppTypographyPreviewRow(name: "空状态描述 · emptyStateDescription", sample: "关联后即可直接浏览个人歌单与每日推荐。", style: .emptyStateDescription)
        }
        .padding(24)
    }
}
#endif
