import SwiftUI

/// 应用级统一空状态视图，底层封装系统原生 `ContentUnavailableView`，
/// 并将标题与描述文字统一收拢到 `AppTextStyle` 排版令牌管理。
struct EmptyStateView<Actions: View>: View {
    let title: String
    let systemImage: String
    let description: String?
    @ViewBuilder let actions: () -> Actions

    init(
        _ title: String,
        systemImage: String,
        description: String? = nil,
        @ViewBuilder actions: @escaping () -> Actions
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .appTextStyle(.emptyStateTitle)
					.foregroundStyle(.primary)
            } icon: {
                Image(systemName: systemImage)
            }
        } description: {
            if let description {
                Text(description)
                    .appTextStyle(.emptyStateDescription)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            actions()
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
        }
    }
}

extension EmptyStateView {
    /// 统一的“搜索无结果”空状态视图，支持自定义说明文字与操作按钮（如“在云端搜索”）。
    static func search(
        text: String,
        description: String = String(localized: "请检查拼写或尝试新的搜索词。"),
        @ViewBuilder actions: @escaping () -> Actions
    ) -> EmptyStateView {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty
            ? String(localized: "无结果")
            : String(localized: "没有“\(trimmed)”的结果")
        return EmptyStateView(
            title,
            systemImage: "magnifyingglass",
            description: description,
            actions: actions
        )
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(
        _ title: String,
        systemImage: String,
        description: String? = nil
    ) {
        self.init(title, systemImage: systemImage, description: description) {
            EmptyView()
        }
    }

    /// 统一的“搜索无结果”空状态快捷视图，替代不可定制文本样式的原生 `ContentUnavailableView.search`。
    static func search(
        text: String,
        description: String = String(localized: "请检查拼写或尝试新的搜索词。")
    ) -> EmptyStateView {
        EmptyStateView.search(text: text, description: description) {
            EmptyView()
        }
    }
}

#if DEBUG
#Preview("带操作按钮的空状态") {
    EmptyStateView(
        "未连接音箱",
        systemImage: "hifispeaker.2",
        description: "请确认本机与 Sonos 音箱在同一局域网内。"
    ) {
        Button("扫描局域网音箱") {}
    }
}

#Preview("搜索无结果") {
    EmptyStateView.search(text: "深夜爵士")
}
#endif
