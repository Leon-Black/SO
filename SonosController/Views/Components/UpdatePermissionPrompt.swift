#if os(macOS)
import AppKit
import SwiftUI

/// 记录用户在手动检查更新后是否已经询问过开启后台自动更新。
struct AutomaticUpdatePromptPolicy {
    static let storageKey = "SOAutomaticUpdatePermissionPrompted"
    static let defaultAlwaysPromptInDebug: Bool = {
        #if DEBUG
        true
        #else
        false
        #endif
    }()

    private let defaults: UserDefaults
    private let key: String
    let alwaysPromptInDebug: Bool

    init(
        defaults: UserDefaults = .standard,
        key: String = AutomaticUpdatePromptPolicy.storageKey,
        alwaysPromptInDebug: Bool = AutomaticUpdatePromptPolicy.defaultAlwaysPromptInDebug
    ) {
        self.defaults = defaults
        self.key = key
        self.alwaysPromptInDebug = alwaysPromptInDebug
    }

    var hasPrompted: Bool {
        defaults.bool(forKey: key)
    }

    func shouldPrompt(userInitiated: Bool, alreadyEnabled: Bool = false) -> Bool {
        guard userInitiated else { return false }
        if alwaysPromptInDebug {
            return true
        }
        return !hasPrompted && !alreadyEnabled
    }

    func markPrompted() {
        defaults.set(true, forKey: key)
    }
}

enum UpdatePermissionDecision: Equatable, Sendable {
    case checkAutomatically
    case dontCheck(dontAskAgain: Bool)
    case closed

    /// 目标自动检查开关；若用户直接关闭弹窗未做决定则返回 `nil` 以保留现有设置。
    var automaticChecksPreference: Bool? {
        switch self {
        case .checkAutomatically:
            true
        case .dontCheck:
            false
        case .closed:
            nil
        }
    }

    /// 是否抑制后续自动更新权限询问。
    var suppressesFuturePrompts: Bool {
        switch self {
        case .checkAutomatically:
            true
        case .dontCheck(let dontAskAgain):
            dontAskAgain
        case .closed:
            false
        }
    }
}

private struct UpdatePermissionPromptView: View {
    @State private var dontAskAgain = false
    let onDecision: (UpdatePermissionDecision) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            UpdatePromptAppIcon()
                .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 10) {
                Text("自动检查更新")
                    .font(.headline)

                Text("开启后，SO! 会在后台定期检查新版本。你也可以随时在菜单栏手动检查。")
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("不再询问", isOn: $dontAskAgain)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .toggleStyle(.checkbox)
                    .padding(.top, 2)

                HStack(spacing: 10) {
                    Spacer()
                    Button("暂不开启") {
                        onDecision(.dontCheck(dontAskAgain: dontAskAgain))
                    }
                    Button("开启") {
                        onDecision(.checkAutomatically)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: 470)
    }
}

@MainActor
final class UpdatePermissionWindowController: NSWindowController, NSWindowDelegate {
    private var completion: ((UpdatePermissionDecision) -> Void)?
    private var resolved = false

    init(completion: @escaping (UpdatePermissionDecision) -> Void) {
        self.completion = completion
        let window = UpdatePromptWindowFactory.makeWindow(width: 470, title: String(localized: "软件更新"))
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: UpdatePermissionPromptView { [weak self] decision in
            self?.finish(with: decision, closeWindow: true)
        })
        window.contentViewController = hosting
        window.setContentSize(hosting.view.fittingSize)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        positionWindow()
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    static func clampedOrigin(
        for windowSize: NSSize,
        relativeTo statusFrame: NSRect,
        within visibleFrame: NSRect?,
        spacing: CGFloat = 16
    ) -> NSPoint {
        var targetX = statusFrame.midX - windowSize.width / 2
        var targetY = statusFrame.minY - spacing - windowSize.height
        if let visibleFrame {
            if targetY < visibleFrame.minY {
                targetY = statusFrame.maxY + spacing
            }
            let maxX = max(visibleFrame.minX, visibleFrame.maxX - windowSize.width)
            let maxY = max(visibleFrame.minY, visibleFrame.maxY - windowSize.height)
            targetX = min(max(targetX, visibleFrame.minX), maxX)
            targetY = min(max(targetY, visibleFrame.minY), maxY)
        }
        return NSPoint(x: targetX, y: targetY)
    }

    private func positionWindow() {
        guard let window else { return }
        if let statusWindow = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == "SUStatus" }) {
            let visibleFrame = (statusWindow.screen ?? NSScreen.main)?.visibleFrame
            let origin = Self.clampedOrigin(
                for: window.frame.size,
                relativeTo: statusWindow.frame,
                within: visibleFrame
            )
            window.setFrameOrigin(origin)
        } else {
            window.center()
        }
    }

    func windowWillClose(_ notification: Notification) {
        finish(with: .closed, closeWindow: false)
    }

    override func cancelOperation(_ sender: Any?) {
        finish(with: .closed, closeWindow: true)
    }

    private func finish(with decision: UpdatePermissionDecision, closeWindow: Bool) {
        guard !resolved else { return }
        resolved = true
        let completion = self.completion
        self.completion = nil
        if closeWindow {
            window?.close()
        }
        completion?(decision)
    }
}

struct UpdatePromptAppIcon: View {
    var body: some View {
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.tint)
        }
    }
}

enum UpdatePromptWindowFactory {
    @MainActor
    static func makeWindow(width: CGFloat, title: String) -> NSWindow {
        let window = EscapeClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.standardWindowButton(.closeButton)?.isEnabled = true
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        return window
    }
}
#endif
