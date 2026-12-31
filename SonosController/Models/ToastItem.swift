import Foundation

/// 所有悬浮提示条使用的系统图标单一定义，业务代码与画布预览共用。
enum ToastIcon {
    static let success = "checkmark"
    static let info = "info"
    static let error = "exclamationmark.triangle"
    static let favorite = "heart"
    static let playNext = "text.line.first.and.arrowtriangle.forward"
    static let enqueue = "text.append"
}

enum ToastStyle: Equatable, Hashable, Sendable {
    case loading
    case success(systemImage: String = ToastIcon.success)
    case info(systemImage: String = ToastIcon.info)
    case error(systemImage: String = ToastIcon.error)

    static let favorite: Self = .success(systemImage: ToastIcon.favorite)
    static let playNext: Self = .success(systemImage: ToastIcon.playNext)
    static let enqueue: Self = .success(systemImage: ToastIcon.enqueue)
}

struct ToastItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let message: String
    let style: ToastStyle

    init(id: UUID = UUID(), message: String, style: ToastStyle) {
        self.id = id
        self.message = message
        self.style = style
    }
}
