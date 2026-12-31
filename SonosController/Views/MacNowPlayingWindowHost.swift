#if os(macOS)
import AppKit
import Observation
import SwiftUI

/// 独立管理 macOS“正在播放”附着子窗口的状态与生命周期。
/// 主窗口无需持有或观察右侧面板状态，从而避免子窗口交互触发主窗口重绘或打断子窗口内过渡动画。
@MainActor
@Observable
final class MacNowPlayingController {
    private(set) var isPresented = false
    var activePanel: NowPlayingView.RightPanel = .playlist {
        didSet {
            guard oldValue != activePanel else { return }
            syncCommandRouterState()
        }
    }

    fileprivate var isContentVisible = false
    fileprivate var leadingSafeInset: CGFloat = 80
    fileprivate var topBarHeight: CGFloat = 52
    fileprivate var scenePhase: ScenePhase = .background

    @ObservationIgnored private weak var parentWindow: NSWindow?
    @ObservationIgnored private var overlayWindow: OverlayWindow?
    @ObservationIgnored private var hostingController: NSHostingController<OverlayRootView>?
    @ObservationIgnored nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored nonisolated(unsafe) private var overlayObservers: [NSObjectProtocol] = []

    deinit {
        let center = NotificationCenter.default
        for token in windowObservers {
            center.removeObserver(token)
        }
        for token in overlayObservers {
            center.removeObserver(token)
        }
    }

    @ObservationIgnored private var store: PlayerStore?
    @ObservationIgnored private var netEaseStore: NetEaseMusicStore?
    @ObservationIgnored private var toastStore: ToastStore?
    @ObservationIgnored private weak var commandRouter: KeyboardCommandRouter?
    @ObservationIgnored private var onOpenDestinationItem: ((MusicServiceItem) -> Void)?

    func configure(
        store: PlayerStore,
        netEaseStore: NetEaseMusicStore,
        toastStore: ToastStore,
        commandRouter: KeyboardCommandRouter,
        onOpenDestinationItem: @escaping (MusicServiceItem) -> Void
    ) {
        self.store = store
        self.netEaseStore = netEaseStore
        self.toastStore = toastStore
        self.commandRouter = commandRouter
        self.onOpenDestinationItem = onOpenDestinationItem
        syncCommandRouterState()
        if isPresented, let parentWindow {
            presentOverlay(on: parentWindow)
        }
    }

    func open(panel: NowPlayingView.RightPanel? = nil) {
        if let panel {
            activePanel = panel
        }
        guard !isPresented else { return }
        isPresented = true
        syncCommandRouterState()
        if let parentWindow {
            presentOverlay(on: parentWindow)
        }
    }

    func close() {
        guard isPresented else { return }
        isPresented = false
        syncCommandRouterState()
        dismissOverlay()
    }

    func togglePanel(_ panel: NowPlayingView.RightPanel) {
        if !isPresented {
            open(panel: panel)
        } else {
            activePanel = activePanel == panel ? .none : panel
        }
    }

    fileprivate func openDestinationItem(_ destination: MusicServiceItem) {
        onOpenDestinationItem?(destination)
        close()
    }

    fileprivate func attach(to window: NSWindow?) {
        guard parentWindow !== window else { return }
        removeWindowObservers()
        if let overlayWindow, let oldParent = parentWindow {
            oldParent.removeChildWindow(overlayWindow)
            overlayWindow.orderOut(nil)
        }
        parentWindow = window
        if let window {
            installWindowObservers(for: window)
            if isPresented {
                presentOverlay(on: window)
            }
        }
    }

    func teardown() {
        removeWindowObservers()
        removeOverlayObservers()
        if let overlayWindow {
            parentWindow?.removeChildWindow(overlayWindow)
            overlayWindow.orderOut(nil)
            overlayWindow.contentViewController = nil
        }
        hostingController = nil
        overlayWindow = nil
        parentWindow = nil
        isContentVisible = false
        scenePhase = .background
    }

    private func syncCommandRouterState() {
        guard let commandRouter else { return }
        commandRouter.isShowingNowPlaying = isPresented
        commandRouter.isShowingQueuePanel = isPresented && activePanel == .playlist
        commandRouter.isShowingLyricsPanel = isPresented && activePanel == .lyrics
        commandRouter.canToggleSidebar = !isPresented
    }

    private func ensureOverlayWindow(for parent: NSWindow) -> OverlayWindow? {
        if let existing = overlayWindow {
            existing.parentActionTarget = parent
            return existing
        }
        guard let store, let netEaseStore, let toastStore else {
            return nil
        }

        let window = OverlayWindow(
            contentRect: parent.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.parentActionTarget = parent
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = parent.toolbarStyle == .automatic ? .unified : parent.toolbarStyle
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        window.configureStandardButtons(forwardingTo: parent)

        // 挂载空工具栏以匹配主窗口统一工具栏高度（红绿灯位置与顶部安全区完全一致）
        let toolbar = NSToolbar(identifier: "NowPlayingOverlayEmptyToolbar")
        window.titlebarSeparatorStyle = .none
        window.toolbar = toolbar

        let rootView = OverlayRootView(
            controller: self,
            store: store,
            netEaseStore: netEaseStore,
            toastStore: toastStore,
            onDismissAnimationCompleted: { [weak self] in
                self?.finalizeDismissIfNeeded()
            }
        )
        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = []
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentViewController = controller
        window.layoutIfNeeded()

        self.hostingController = controller
        self.overlayWindow = window
        installOverlayObservers(for: window)
        return window
    }

    private func presentOverlay(on parent: NSWindow) {
        guard let window = ensureOverlayWindow(for: parent) else { return }

        syncFrameAndChrome(for: window, with: parent)
        window.ignoresMouseEvents = false

        if window.parent !== parent {
            parent.addChildWindow(window, ordered: .above)
        }
        window.makeKey()
        updateScenePhase()

        // 先确保处于未展示态，再触发平滑滑入动画
        if !isContentVisible {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isPresented else { return }
                self.isContentVisible = true
                self.updateScenePhase()
            }
        }
    }

    private func dismissOverlay() {
        guard let overlayWindow else { return }
        overlayWindow.ignoresMouseEvents = true
        let wasContentVisible = isContentVisible
        isContentVisible = false
        updateScenePhase()
        if !wasContentVisible {
            finalizeDismissIfNeeded()
        }
    }

    private func finalizeDismissIfNeeded() {
        guard !isPresented, !isContentVisible else { return }
        if let overlayWindow {
            let parent = parentWindow
            parent?.removeChildWindow(overlayWindow)
            overlayWindow.orderOut(nil)
            if let parent, parent.isVisible {
                parent.makeKey()
            }
        }
        updateScenePhase()
    }

    private func syncFrameAndChrome(for overlay: OverlayWindow, with parent: NSWindow) {
        if overlay.frame != parent.frame {
            overlay.setFrame(parent.frame, display: true)
        }
        let targetStyle = parent.toolbarStyle == .automatic ? .unified : parent.toolbarStyle
        if overlay.toolbarStyle != targetStyle {
            overlay.toolbarStyle = targetStyle
        }
        let isParentFullScreen = parent.styleMask.contains(.fullScreen)
        overlay.setStandardButtonsHidden(isParentFullScreen)
        leadingSafeInset = isParentFullScreen
            ? 20
            : overlay.trafficLightsTrailingInset()
        topBarHeight = overlay.titlebarHeight()
    }

    private func installWindowObservers(for window: NSWindow) {
        let center = NotificationCenter.default
        let names: [NSNotification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didMoveNotification,
            NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let parent = self.parentWindow, let overlay = self.overlayWindow else {
                        return
                    }
                    self.syncFrameAndChrome(for: overlay, with: parent)
                }
            }
            windowObservers.append(token)
        }

        let closeToken = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.teardown()
            }
        }
        windowObservers.append(closeToken)

        let visibilityNames: [NSNotification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in visibilityNames {
            let token = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateScenePhase()
                }
            }
            windowObservers.append(token)
        }

        let appNames: [NSNotification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification
        ]
        for name in appNames {
            let token = center.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateScenePhase()
                }
            }
            windowObservers.append(token)
        }
    }

    private func installOverlayObservers(for overlay: NSWindow) {
        removeOverlayObservers()
        let center = NotificationCenter.default
        let names: [NSNotification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: overlay, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateScenePhase()
                }
            }
            overlayObservers.append(token)
        }
    }

    private func updateScenePhase() {
        guard isPresented, let overlayWindow else {
            if scenePhase != .background {
                scenePhase = .background
            }
            return
        }

        let isOccludedOrHidden = NSApp.isHidden
            || overlayWindow.isMiniaturized
            || (parentWindow?.isMiniaturized ?? false)
            || !overlayWindow.occlusionState.contains(.visible)

        let nextPhase: ScenePhase
        if isOccludedOrHidden {
            nextPhase = .background
        } else if NSApp.isActive {
            nextPhase = .active
        } else {
            nextPhase = .inactive
        }

        if scenePhase != nextPhase {
            scenePhase = nextPhase
        }
    }

    private func removeWindowObservers() {
        let center = NotificationCenter.default
        for token in windowObservers {
            center.removeObserver(token)
        }
        windowObservers.removeAll()
    }

    private func removeOverlayObservers() {
        let center = NotificationCenter.default
        for token in overlayObservers {
            center.removeObserver(token)
        }
        overlayObservers.removeAll()
    }
}

/// 轻量窗口锚点视图：仅负责将主窗口引用绑定到 MacNowPlayingController，不随主界面刷新重建子窗口根视图。
struct MacNowPlayingWindowHost: NSViewRepresentable {
    let controller: MacNowPlayingController

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onWindowChange = { [weak controller] window in
            controller?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        controller.attach(to: nsView.window)
    }

    static func dismantleNSView(_ nsView: AnchorView, coordinator: ()) {
        nsView.onWindowChange = nil
    }

    final class AnchorView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

private struct OverlayRootView: View {
    @Bindable var controller: MacNowPlayingController
    let store: PlayerStore
    let netEaseStore: NetEaseMusicStore
    let toastStore: ToastStore
    let onDismissAnimationCompleted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKey.showLyricsTranslation) private var showLyricsTranslation = true
    @State private var renderedVisible = false

    private var hasLyricsTranslation: Bool {
        store.lyricsState.hasTranslations
    }

    private var transitionAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0.05)
    }

    var body: some View {
        ZStack {
            if renderedVisible {
                NowPlayingView(
                    store: store,
                    netEaseStore: netEaseStore,
                    activePanel: $controller.activePanel,
                    onOpenDestinationItem: { destination in
                        controller.openDestinationItem(destination)
                    },
                    onDismiss: {
                        controller.close()
                    }
                )
                .overlay(alignment: .top) {
                    MacNowPlayingTopBar(
                        activePanel: controller.activePanel,
                        hasLyricsTranslation: hasLyricsTranslation,
                        showLyricsTranslation: $showLyricsTranslation,
                        leadingSafeInset: controller.leadingSafeInset,
                        topBarHeight: controller.topBarHeight,
                        onClose: {
                            controller.close()
                        },
                        onTogglePanel: { panel in
                            withAnimation(NowPlayingView.panelTransitionAnimation(reduceMotion: reduceMotion)) {
                                controller.togglePanel(panel)
                            }
                        }
                    )
                    .ignoresSafeArea(edges: .top)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(toastStore)
        .toastOverlay(toastStore: toastStore, isActive: renderedVisible)
        .environment(\.scenePhase, controller.scenePhase)
        .onChange(of: controller.isContentVisible, initial: true) { _, newValue in
            if newValue {
                withAnimation(transitionAnimation) {
                    renderedVisible = true
                }
            } else if renderedVisible {
                withAnimation(transitionAnimation, completionCriteria: .removed) {
                    renderedVisible = false
                } completion: {
                    onDismissAnimationCompleted()
                }
            }
        }
    }
}

struct MacNowPlayingTopBar: View {
    let activePanel: NowPlayingView.RightPanel
    let hasLyricsTranslation: Bool
    @Binding var showLyricsTranslation: Bool
    var leadingSafeInset: CGFloat = 80
    var topBarHeight: CGFloat = 52
    var enablesWindowDrag: Bool = true
    let onClose: () -> Void
    let onTogglePanel: (NowPlayingView.RightPanel) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .foregroundStyle(.primary)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .help(String(localized: "退出播放页面（⌘P / Esc）"))
            .accessibilityLabel(String(localized: "退出播放页面"))

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: activePanel,
                    onToggle: onTogglePanel
                )

                MacLyricsTranslationButton(
                    isLyricsPanelActive: activePanel == .lyrics,
                    hasLyricsTranslation: hasLyricsTranslation,
                    showTranslation: $showLyricsTranslation
                )
            }
        }
        .padding(.leading, leadingSafeInset)
        .padding(.trailing, 16)
        .frame(height: topBarHeight)
        .background {
            if enablesWindowDrag {
                OverlayWindowDragArea()
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

/// 顶栏空白区域拖拽视图：将拖动和双击缩放事件转发给父窗口。
private struct OverlayWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let targetWindow = window?.parent ?? window else {
                super.mouseDown(with: event)
                return
            }
            if event.clickCount == 2 {
                targetWindow.performZoom(nil)
            } else {
                targetWindow.performDrag(with: event)
            }
        }
    }
}

private final class OverlayWindow: NSWindow {
    weak var parentActionTarget: NSWindow?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func configureStandardButtons(forwardingTo parent: NSWindow) {
        parentActionTarget = parent
        if let closeButton = standardWindowButton(.closeButton) {
            closeButton.target = self
            closeButton.action = #selector(forwardCloseToParent)
        }
        if let miniButton = standardWindowButton(.miniaturizeButton) {
            miniButton.target = self
            miniButton.action = #selector(forwardMiniaturizeToParent)
        }
        if let zoomButton = standardWindowButton(.zoomButton) {
            zoomButton.target = self
            zoomButton.action = #selector(forwardZoomToParent)
        }
    }

    func setStandardButtonsHidden(_ hidden: Bool) {
        standardWindowButton(.closeButton)?.isHidden = hidden
        standardWindowButton(.miniaturizeButton)?.isHidden = hidden
        standardWindowButton(.zoomButton)?.isHidden = hidden
    }

    func trafficLightsTrailingInset() -> CGFloat {
        if let zoomButton = standardWindowButton(.zoomButton),
           let superview = zoomButton.superview {
            let rectInWindow = superview.convert(zoomButton.frame, to: nil)
            if rectInWindow.maxX > 0 {
                return rectInWindow.maxX + 16
            }
        }
        return 80
    }

    func titlebarHeight() -> CGFloat {
        let inset = contentView?.safeAreaInsets.top ?? 0
        return inset > 0 ? inset : 52
    }

    @objc private func forwardCloseToParent() {
        parentActionTarget?.performClose(nil)
    }

    @objc private func forwardMiniaturizeToParent() {
        parentActionTarget?.performMiniaturize(nil)
    }

    @objc private func forwardZoomToParent() {
        if let parentZoom = parentActionTarget?.standardWindowButton(.zoomButton) {
            parentZoom.performClick(nil)
        } else {
            parentActionTarget?.toggleFullScreen(nil)
        }
    }
}

private struct MacNowPlayingPanelToggleCapsule: View {
    let activePanel: NowPlayingView.RightPanel
    let onToggle: (NowPlayingView.RightPanel) -> Void

    var body: some View {
        HStack(spacing: 2) {
            MacToolbarCircleToggleButton(
                title: activePanel == .playlist ? String(localized: "收起播放队列") : String(localized: "显示播放队列"),
                helpText: String(localized: "播放队列（⌥⌘U）"),
                systemImage: "list.bullet",
                isSelected: activePanel == .playlist,
                action: { onToggle(.playlist) }
            )

            MacToolbarCircleToggleButton(
                title: activePanel == .lyrics ? String(localized: "收起歌词") : String(localized: "显示歌词"),
                helpText: String(localized: "歌词（⌥⌘L）"),
                systemImage: "quote.bubble",
                isSelected: activePanel == .lyrics,
                action: { onToggle(.lyrics) }
            )
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct MacToolbarCircleToggleButton: View {
    let title: String
    let helpText: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var isHovering = false

    private var isWindowInactive: Bool {
        controlActiveState == .inactive
    }

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(backgroundColor, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .help(helpText)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(.easeInOut(duration: 0.16), value: isSelected)
        .animation(.easeInOut(duration: 0.12), value: isHovering)

        if isSelected {
            button
                .foregroundStyle(Color.black.opacity(isWindowInactive ? 0.4 : 0.8))
        } else {
            button
                .foregroundStyle(.primary.opacity(isWindowInactive ? 0.3 : 1))
        }
    }

    private var backgroundColor: Color {
        if isSelected {
            return isWindowInactive ? .white.opacity(0.45) : .white
        }
        return isHovering && !isWindowInactive ? .white.opacity(0.14) : .clear
    }
}

private struct MacLyricsTranslationButton: View {
    let isLyricsPanelActive: Bool
    let hasLyricsTranslation: Bool
    @Binding var showTranslation: Bool

    private var isEnabled: Bool {
        isLyricsPanelActive && hasLyricsTranslation
    }

    var body: some View {
        let isHighlighted = isEnabled && showTranslation
        let title = showTranslation ? String(localized: "隐藏歌词翻译") : String(localized: "显示歌词翻译")
        let helpText: String = if !isLyricsPanelActive {
            String(localized: "切换到歌词面板以使用翻译")
        } else if !hasLyricsTranslation {
            String(localized: "当前歌词无翻译")
        } else if showTranslation {
            String(localized: "歌词翻译：开")
        } else {
            String(localized: "歌词翻译：关")
        }

        let button = Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                showTranslation.toggle()
            }
        } label: {
            Image(systemName: "character.bubble")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])

        Group {
            if isHighlighted {
                button
                    .foregroundStyle(Color.black.opacity(0.85))
                    .buttonStyle(.glassProminent)
                    .tint(.white)
            } else {
                button
                    .foregroundStyle(.primary)
                    .buttonStyle(.glass)
            }
        }
        .help(helpText)
    }
}

#if DEBUG
#Preview("顶栏控制按钮") {
    @Previewable @State var activePanel: NowPlayingView.RightPanel = .lyrics
    @Previewable @State var showTranslation = true

    HStack(spacing: 40) {
        VStack(alignment: .trailing, spacing: 20) {
            Text("窗口激活")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: activePanel,
                    onToggle: { panel in
                        activePanel = activePanel == panel ? .none : panel
                    }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: activePanel == .lyrics,
                    hasLyricsTranslation: true,
                    showTranslation: $showTranslation
                )
            }

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: .playlist,
                    onToggle: { _ in }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: false,
                    hasLyricsTranslation: true,
                    showTranslation: .constant(false)
                )
            }

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: .none,
                    onToggle: { _ in }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: false,
                    hasLyricsTranslation: false,
                    showTranslation: .constant(true)
                )
            }
        }
        .environment(\.controlActiveState, .key)

        VStack(alignment: .trailing, spacing: 20) {
            Text("窗口未激活")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: activePanel,
                    onToggle: { panel in
                        activePanel = activePanel == panel ? .none : panel
                    }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: activePanel == .lyrics,
                    hasLyricsTranslation: true,
                    showTranslation: $showTranslation
                )
            }

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: .playlist,
                    onToggle: { _ in }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: false,
                    hasLyricsTranslation: true,
                    showTranslation: .constant(false)
                )
            }

            HStack(spacing: 16) {
                MacNowPlayingPanelToggleCapsule(
                    activePanel: .none,
                    onToggle: { _ in }
                )
                MacLyricsTranslationButton(
                    isLyricsPanelActive: false,
                    hasLyricsTranslation: false,
                    showTranslation: .constant(true)
                )
            }
        }
        .environment(\.controlActiveState, .inactive)
    }
    .padding(32)
    .background(Color(white: 0.22))
    .environment(\.colorScheme, .dark)
}
#endif
#endif
