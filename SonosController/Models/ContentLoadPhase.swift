import Foundation

/// 异步页面内容的通用加载阶段。
enum ContentLoadPhase: Equatable, Sendable {
    /// 尚未发起首次加载（内容为空时视图首帧直接展示骨架屏，避免闪现空状态）。
    case idle
    /// 正在加载中（内容为空时展示骨架屏；已有内容时保留现有内容供下拉刷新）。
    case loading
    /// 已成功完成至少一次加载（内容为空时可明确展示空状态）。
    case loaded
    /// 加载失败（内容为空时展示错误空状态；已有内容时展示顶部错误提示）。
    case failed(String)

    var isLoading: Bool {
        self == .loading
    }

    var hasLoaded: Bool {
        self == .loaded
    }

    var errorMessage: String? {
        if case .failed(let message) = self {
            return message
        }
        return nil
    }

    /// 在当前没有可展示内容的前提下，是否应呈现骨架屏。
    var showsSkeletonWhenEmpty: Bool {
        switch self {
        case .idle, .loading:
            return true
        case .loaded, .failed:
            return false
        }
    }
}
