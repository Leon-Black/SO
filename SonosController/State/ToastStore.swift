import Foundation
import Observation

/// 全局顶部悬浮提示状态管理器，统一调度延迟加载提示、原地结果过渡与自动收起生命周期。
@MainActor
@Observable
final class ToastStore {
    private static let defaultLoadingDelay: Duration = .milliseconds(250)
    private static let minimumLoadingVisibility: Duration = .milliseconds(300)

    private(set) var currentToast: ToastItem?

    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var pendingLoadingTask: Task<Void, Never>?
    @ObservationIgnored private var pendingLoadingID: UUID?
    @ObservationIgnored private var pendingTransitionTask: Task<Void, Never>?
    @ObservationIgnored private var pendingTransitionID: UUID?
    @ObservationIgnored private var loadingShownAt: ContinuousClock.Instant?

    /// 发起加载中提示；默认延迟片刻再展示，请求足够快时直接跳过加载态。
    @discardableResult
    func showLoading(
        _ message: String,
        delay: Duration = ToastStore.defaultLoadingDelay
    ) -> UUID {
        let orphanedLoadingID = pendingTransitionID
        cancelPendingLoading()
        cancelPendingTransition()

        let loadingID = UUID()
        if delay <= .zero {
            presentLoading(id: loadingID, message: message)
            return loadingID
        }

        // 若前一条加载提示正等待最小展示时长后原地过渡，取消其过渡任务的同时清理该孤儿加载条，
        // 避免新加载在延迟期内被取消时旧加载条永久卡在顶部。
        if let orphanedLoadingID, currentToast?.id == orphanedLoadingID {
            dismissTask?.cancel()
            dismissTask = nil
            loadingShownAt = nil
            currentToast = nil
        }

        pendingLoadingID = loadingID
        pendingLoadingTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.pendingLoadingID == loadingID else { return }
            self.pendingLoadingID = nil
            self.pendingLoadingTask = nil
            self.presentLoading(id: loadingID, message: message)
        }
        return loadingID
    }

    /// 结束一次加载中提示：若加载态尚未展示则直接弹出结果；若正在展示则保持同一条提示原地过渡。
    func finishLoading(
        id: UUID?,
        message: String,
        style: ToastStyle,
        duration: Duration = .seconds(3)
    ) {
        if let id, pendingLoadingID == id {
            cancelPendingLoading()
            show(message, style: style, duration: duration)
            return
        }

        guard let id, currentToast?.id == id else {
            show(message, style: style, duration: duration)
            return
        }

        cancelPendingLoading()
        cancelPendingTransition()
        dismissTask?.cancel()
        dismissTask = nil

        let remainingDelay = remainingMinimumLoadingVisibility()
        guard remainingDelay > .zero else {
            applyInPlaceTransition(id: id, message: message, style: style, duration: duration)
            return
        }

        pendingTransitionID = id
        pendingTransitionTask = Task { [weak self] in
            try? await Task.sleep(for: remainingDelay)
            guard !Task.isCancelled,
                  let self,
                  self.pendingTransitionID == id,
                  self.currentToast?.id == id else {
                return
            }
            self.pendingTransitionID = nil
            self.pendingTransitionTask = nil
            self.applyInPlaceTransition(id: id, message: message, style: style, duration: duration)
        }
    }

    func finishLoadingSuccess(
        id: UUID?,
        _ message: String,
        systemImage: String = ToastIcon.success,
        duration: Duration = .seconds(3)
    ) {
        finishLoading(
            id: id,
            message: message,
            style: .success(systemImage: systemImage),
            duration: duration
        )
    }

    func finishLoadingInfo(
        id: UUID?,
        _ message: String,
        systemImage: String = ToastIcon.info,
        duration: Duration = .seconds(3)
    ) {
        finishLoading(
            id: id,
            message: message,
            style: .info(systemImage: systemImage),
            duration: duration
        )
    }

    func finishLoadingError(
        id: UUID?,
        _ message: String,
        systemImage: String = ToastIcon.error,
        duration: Duration = .seconds(3)
    ) {
        finishLoading(
            id: id,
            message: message,
            style: .error(systemImage: systemImage),
            duration: duration
        )
    }

    func show(
        _ message: String,
        style: ToastStyle,
        duration: Duration = .seconds(3)
    ) {
        cancelPendingLoading()
        cancelPendingTransition()
        dismissTask?.cancel()
        loadingShownAt = nil

        let item = ToastItem(message: message, style: style)
        currentToast = item
        scheduleDismiss(for: item.id, after: duration)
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
        if let id {
            if pendingLoadingID == id {
                cancelPendingLoading()
            }
            if pendingTransitionID == id {
                cancelPendingTransition()
            }
            guard currentToast?.id == id else {
                return
            }
        } else {
            cancelPendingLoading()
            cancelPendingTransition()
        }

        dismissTask?.cancel()
        dismissTask = nil
        loadingShownAt = nil
        currentToast = nil
    }

    private func presentLoading(id: UUID, message: String) {
        dismissTask?.cancel()
        dismissTask = nil
        loadingShownAt = ContinuousClock.now
        currentToast = ToastItem(id: id, message: message, style: .loading)
    }

    private func applyInPlaceTransition(
        id: UUID,
        message: String,
        style: ToastStyle,
        duration: Duration
    ) {
        loadingShownAt = nil
        currentToast = ToastItem(id: id, message: message, style: style)
        scheduleDismiss(for: id, after: duration)
    }

    private func scheduleDismiss(for itemID: UUID, after duration: Duration) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.dismiss(id: itemID)
        }
    }

    private func remainingMinimumLoadingVisibility() -> Duration {
        guard let loadingShownAt else { return .zero }
        let elapsed = loadingShownAt.duration(to: ContinuousClock.now)
        return elapsed < Self.minimumLoadingVisibility
            ? Self.minimumLoadingVisibility - elapsed
            : .zero
    }

    private func cancelPendingLoading() {
        pendingLoadingTask?.cancel()
        pendingLoadingTask = nil
        pendingLoadingID = nil
    }

    private func cancelPendingTransition() {
        pendingTransitionTask?.cancel()
        pendingTransitionTask = nil
        pendingTransitionID = nil
    }
}
