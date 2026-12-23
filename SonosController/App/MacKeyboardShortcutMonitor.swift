#if os(macOS)
import AppKit
import SwiftUI

struct MacKeyboardShortcutMonitor: NSViewRepresentable {
    let canTogglePlayPause: () -> Bool
    let onTogglePlayPause: () -> Void
    let isShowingNowPlaying: () -> Bool
    let onDismissNowPlaying: () -> Void
    let onCommandKeyHintVisibilityChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            canTogglePlayPause: canTogglePlayPause,
            onTogglePlayPause: onTogglePlayPause,
            isShowingNowPlaying: isShowingNowPlaying,
            onDismissNowPlaying: onDismissNowPlaying,
            onCommandKeyHintVisibilityChanged: onCommandKeyHintVisibilityChanged
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.canTogglePlayPause = canTogglePlayPause
        context.coordinator.onTogglePlayPause = onTogglePlayPause
        context.coordinator.isShowingNowPlaying = isShowingNowPlaying
        context.coordinator.onDismissNowPlaying = onDismissNowPlaying
        context.coordinator.onCommandKeyHintVisibilityChanged = onCommandKeyHintVisibilityChanged
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    static func triggerNativeRefreshInKeyWindow() -> Bool {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let contentView = window.contentView,
              let scrollView = findTopmostRefreshableScrollView(in: contentView),
              let refreshController = scrollView.refreshController else {
            return false
        }

        if refreshController.isRefreshing {
            return true
        }

        guard let action = refreshController.action else {
            return false
        }

        refreshController.beginRefreshing()
        NSApp.sendAction(action, to: refreshController.target, from: refreshController)
        return true
    }

    @MainActor
    private static func findTopmostRefreshableScrollView(in view: NSView) -> NSScrollView? {
        guard !view.isHidden, view.alphaValue > 0.01, !view.visibleRect.isEmpty else {
            return nil
        }
        for subview in view.subviews.reversed() {
            if let found = findTopmostRefreshableScrollView(in: subview) {
                return found
            }
        }
        if let scrollView = view as? NSScrollView, scrollView.refreshController != nil {
            return scrollView
        }
        return nil
    }

    @MainActor
    static func focusToolbarSearchField() {
        let candidateWindow = NSApp.mainWindow ?? NSApp.keyWindow
        guard let window = candidateWindow?.parent ?? candidateWindow else { return }
        window.makeKey()
        if let toolbar = window.toolbar {
            for item in toolbar.items {
                if let searchItem = item as? NSSearchToolbarItem {
                    searchItem.beginSearchInteraction()
                    window.makeFirstResponder(searchItem.searchField)
                    return
                }
            }
        }
        if let contentView = window.contentView,
           let searchField = findSearchField(in: contentView) {
            window.makeFirstResponder(searchField)
        }
    }

    @MainActor
    private static func findSearchField(in view: NSView) -> NSSearchField? {
        if let searchField = view as? NSSearchField {
            return searchField
        }
        for subview in view.subviews {
            if let found = findSearchField(in: subview) {
                return found
            }
        }
        return nil
    }

    @MainActor
    final class Coordinator {
        var canTogglePlayPause: () -> Bool
        var onTogglePlayPause: () -> Void
        var isShowingNowPlaying: () -> Bool
        var onDismissNowPlaying: () -> Void
        var onCommandKeyHintVisibilityChanged: (Bool) -> Void

        private var monitor: Any?
        private var resignActiveObserver: NSObjectProtocol?
        private var commandHintDelayTask: Task<Void, Never>?
        private var isCommandHintVisible = false

        init(
            canTogglePlayPause: @escaping () -> Bool,
            onTogglePlayPause: @escaping () -> Void,
            isShowingNowPlaying: @escaping () -> Bool,
            onDismissNowPlaying: @escaping () -> Void,
            onCommandKeyHintVisibilityChanged: @escaping (Bool) -> Void
        ) {
            self.canTogglePlayPause = canTogglePlayPause
            self.onTogglePlayPause = onTogglePlayPause
            self.isShowingNowPlaying = isShowingNowPlaying
            self.onDismissNowPlaying = onDismissNowPlaying
            self.onCommandKeyHintVisibilityChanged = onCommandKeyHintVisibilityChanged
        }

        func install() {
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                    guard let self else { return event }
                    switch event.type {
                    case .flagsChanged:
                        self.handleFlagsChanged(event)
                        return event
                    case .keyDown:
                        if self.commandHintDelayTask != nil {
                            self.commandHintDelayTask?.cancel()
                            self.commandHintDelayTask = nil
                        }
                        return self.handleKeyDown(event)
                    default:
                        return event
                    }
                }
            }

            if resignActiveObserver == nil {
                resignActiveObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.resetCommandHint()
                    }
                }
            }
        }

        func teardown() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            if let resignActiveObserver {
                NotificationCenter.default.removeObserver(resignActiveObserver)
                self.resignActiveObserver = nil
            }
            resetCommandHint()
        }

        private func handleFlagsChanged(_ event: NSEvent) {
            let relevantFlags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if relevantFlags == .command {
                guard !isCommandHintVisible, commandHintDelayTask == nil else { return }
                commandHintDelayTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled, let self else { return }
                    self.commandHintDelayTask = nil
                    self.setCommandHintVisible(true)
                }
            } else {
                resetCommandHint()
            }
        }

        private func resetCommandHint() {
            commandHintDelayTask?.cancel()
            commandHintDelayTask = nil
            setCommandHintVisible(false)
        }

        private func setCommandHintVisible(_ visible: Bool) {
            guard isCommandHintVisible != visible else { return }
            isCommandHintVisible = visible
            onCommandKeyHintVisibilityChanged(visible)
        }

        private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers.isEmpty else { return event }

            guard let keyWindow = NSApp.keyWindow,
                  keyWindow.attachedSheet == nil else {
                return event
            }

            // Escape: 关闭全屏播放页面（仅在非文本输入状态下）
            if event.keyCode == 53, isShowingNowPlaying(), !isEditingText(in: keyWindow) {
                onDismissNowPlaying()
                return nil
            }

            // Space: 播放 / 暂停（仅在非文本输入状态下，且忽略长按连发）
            if event.keyCode == 49,
               !event.isARepeat,
               !isEditingText(in: keyWindow),
               canTogglePlayPause() {
                onTogglePlayPause()
                return nil
            }

            return event
        }

        private func isEditingText(in window: NSWindow) -> Bool {
            guard let firstResponder = window.firstResponder else { return false }
            if firstResponder is NSText || firstResponder is NSTextField || firstResponder is NSSearchField {
                return true
            }
            return false
        }
    }
}
#endif
