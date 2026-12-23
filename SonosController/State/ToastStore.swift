import Foundation
import Observation

/// 全局顶部悬浮提示状态管理器，统一调度加载中与瞬时结果提示的生命周期。
@MainActor
@Observable
final class ToastStore {
    private(set) var currentToast: ToastItem?

    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    @discardableResult
    func showLoading(_ message: String) -> UUID {
        dismissTask?.cancel()
        dismissTask = nil
        let item = ToastItem(message: message, style: .loading)
        currentToast = item
        return item.id
    }

    func show(
        _ message: String,
        style: ToastStyle,
        duration: Duration = .seconds(3)
    ) {
        dismissTask?.cancel()
        let item = ToastItem(message: message, style: style)
        currentToast = item
        let itemID = item.id
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.dismiss(id: itemID)
        }
    }

    func showSuccess(
        _ message: String,
        systemImage: String = ToastIcon.success,
        duration: Duration = .seconds(3)
    ) {
        show(message, style: .success(systemImage: systemImage), duration: duration)
    }

    func showInfo(
        _ message: String,
        systemImage: String = ToastIcon.info,
        duration: Duration = .seconds(3)
    ) {
        show(message, style: .info(systemImage: systemImage), duration: duration)
    }

    func showError(
        _ message: String,
        systemImage: String = ToastIcon.error,
        duration: Duration = .seconds(3)
    ) {
        show(message, style: .error(systemImage: systemImage), duration: duration)
    }

    func dismiss(id: UUID? = nil) {
        if let id, currentToast?.id != id {
            return
        }
        dismissTask?.cancel()
        dismissTask = nil
        currentToast = nil
    }
}
