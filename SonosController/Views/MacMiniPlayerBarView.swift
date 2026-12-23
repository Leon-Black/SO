#if os(macOS)
import AppKit
import SwiftUI

struct MacMiniPlayerBarView: View {
    @Bindable var store: PlayerStore
    let onOpenNowPlaying: () -> Void

    private var isSpeakerConnected: Bool {
        store.selectedSpeaker != nil
    }

    var body: some View {
        HStack(spacing: 24) {
            MacMiniPlayerTrackInfoButton(
                store: store,
                onOpenNowPlaying: onOpenNowPlaying
            )

            PlaybackProgressBarView(store: store, style: .accent)
                .frame(minWidth: 160, maxWidth: .infinity)

            HStack(spacing: 4) {
                Button("上一首", systemImage: "backward.fill") {
                    store.previousTrack()
                }
                .buttonStyle(.roundedSquareIcon(symbolSize: 16))
                .disabled(!store.canSkipToPreviousTrack)
                .help(String(localized: "上一首（⌘←）"))

                Button(
                    store.playbackState.isPlaying ? String(localized: "暂停") : String(localized: "播放"),
                    systemImage: store.playbackState.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    store.togglePlayPause()
                }
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                .animation(.default, value: store.playbackState.isPlaying)
                .buttonStyle(.roundedSquareIcon(symbolSize: 21))
                .disabled(!store.canTogglePlayPause)
                .help(store.playbackState.isPlaying ? String(localized: "暂停（空格）") : String(localized: "播放（空格）"))

                Button("下一首", systemImage: "forward.fill") {
                    store.nextTrack()
                }
                .buttonStyle(.roundedSquareIcon(symbolSize: 16))
                .disabled(!store.canSkipToNextTrack)
                .help(String(localized: "下一首（⌘→）"))
            }

            HStack(spacing: 4) {
                let shuffleTitle = store.playMode.isShuffleEnabled ? String(localized: "关闭随机播放") : String(localized: "开启随机播放")
                let shuffleHelpText = store.playMode.isShuffleEnabled
                    ? String(localized: "随机播放：开（⌥⌘S）")
                    : String(localized: "随机播放：关（⌥⌘S）")
                Button(shuffleTitle, systemImage: "shuffle") {
                    store.toggleShuffle()
                }
                .buttonStyle(
                    .roundedSquareIcon(
                        symbolSize: 15,
                        isSelected: store.playMode.isShuffleEnabled
                    )
                )
                .disabled(!isSpeakerConnected)
                .help(shuffleHelpText)

                let repeatTitle = store.playMode.repeatMode.displayText
                Button(repeatTitle, systemImage: store.playMode.repeatMode.systemImage) {
                    store.cycleRepeatMode()
                }
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                .animation(.default, value: store.playMode.repeatMode)
                .buttonStyle(
                    .roundedSquareIcon(
                        symbolSize: 15,
                        isSelected: store.playMode.repeatMode.isActive
                    )
                )
                .disabled(!isSpeakerConnected)
                .help(repeatHelpText)

                MacVolumePopoverButton(store: store)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 8)
        .frame(maxWidth: 1032)
        .glassEffect(.regular, in: .capsule)
        .floatingPanelShadow()
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var repeatHelpText: String {
        switch store.playMode.repeatMode {
        case .off:
            String(localized: "重复：关（⌥⌘R）")
        case .all:
            String(localized: "重复：全部（⌥⌘R）")
        case .one:
            String(localized: "重复：单曲（⌥⌘R）")
        }
    }
}

/// 独立观察当前曲目元数据与封面，隔离 2 秒播放进度轮询对迷你播放栏其余控件及音量弹窗宿主视图的重绘影响。
private struct MacMiniPlayerTrackInfoButton: View {
    let store: PlayerStore
    let onOpenNowPlaying: () -> Void

    private var trackTooltip: String {
        if store.nowPlaying.artist.isEmpty {
            return store.nowPlaying.title
        }
        return "\(store.nowPlaying.title) — \(store.nowPlaying.artist)"
    }

    var body: some View {
        Button(action: onOpenNowPlaying) {
            HStack(spacing: 12) {
                ArtworkView(
                    url: store.nowPlaying.artworkURL,
                    fallbackURL: store.nowPlayingFallbackArtworkURL,
                    cornerRadius: 6,
                    maxPixelSize: 160
                )
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.nowPlaying.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !store.nowPlaying.artist.isEmpty {
                        Text(store.nowPlaying.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 100, maxWidth: 180, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(String(localized: "打开正在播放（⌘P）"))
        .accessibilityLabel("打开正在播放页面")
        .accessibilityValue(trackTooltip)
    }
}

private struct MacVolumePopoverButton: View {
    @Bindable var store: PlayerStore

    @State private var isHoveringButton = false
    @State private var isHoveringPopover = false
    @State private var isDraggingVolume = false
    @State private var isShowingPopover = false
    @State private var suppressHoverUntilExit = false
    @State private var dismissTask: Task<Void, Never>?
    @State private var popoverHandle = VolumePopoverHandle()

    private var isSpeakerConnected: Bool {
        store.selectedSpeaker != nil
    }

    var body: some View {
        Button(muteButtonTitle, systemImage: volumeIconName) {
            dismissTask?.cancel()
            isShowingPopover = false
            suppressHoverUntilExit = isHoveringButton
            store.toggleMute()
        }
        .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
        .animation(.default, value: volumeIconName)
        .buttonStyle(
            .roundedSquareIcon(
                tone: store.volume < 1 ? .standardSecondary : .standard,
                symbolSize: 16,
                isHighlighted: isShowingPopover
            )
        )
        .disabled(!isSpeakerConnected)
        .help(muteHelpText)
        .onHover { hovering in
            isHoveringButton = hovering
            if hovering {
                guard isSpeakerConnected, !suppressHoverUntilExit else { return }
                dismissTask?.cancel()
                isShowingPopover = true
            } else {
                suppressHoverUntilExit = false
                scheduleDismissIfNeeded()
            }
        }
        .onChange(of: isSpeakerConnected) { _, connected in
            if !connected {
                dismissTask?.cancel()
                isShowingPopover = false
            }
        }
        .background {
            NativeVolumePopoverPresenter(
                isPresented: $isShowingPopover,
                popoverHandle: popoverHandle,
                onPopoverHoverChanged: { hovering in
                    isHoveringPopover = hovering
                    if hovering {
                        dismissTask?.cancel()
                    } else {
                        scheduleDismissIfNeeded()
                    }
                }
            ) {
                popoverContent
            }
        }
        .onChange(of: isShowingPopover) { _, shown in
            if !shown {
                isHoveringPopover = false
                if isDraggingVolume {
                    isDraggingVolume = false
                    store.endVolumeAdjustment()
                }
            }
        }
        .onDisappear {
            dismissTask?.cancel()
            isShowingPopover = false
            if isDraggingVolume {
                isDraggingVolume = false
                store.endVolumeAdjustment()
            }
        }
    }

    private var popoverContent: some View {
        VStack(spacing: 10) {
            Text(Int(store.volume.rounded()), format: .percent)
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)

            NativeVerticalVolumeSlider(
                volume: Binding(
                    get: { store.volume },
                    set: { store.updateVolume($0) }
                ),
                onEditingChanged: { editing in
                    isDraggingVolume = editing
                    if editing {
                        dismissTask?.cancel()
                        store.beginVolumeAdjustment()
                    } else {
                        store.endVolumeAdjustment()
                        scheduleDismissIfNeeded()
                    }
                }
            )
            .frame(width: 28, height: 112)

            Button {
                store.toggleMute()
            } label: {
                Label(muteButtonTitle, systemImage: volumeIconName)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(store.volume < 1 ? Color.secondary : Color.primary)
                    .frame(width: 28, height: 28)
                    .contentShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(muteHelpText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
    }

    private var muteButtonTitle: String {
        store.volume < 1 ? String(localized: "取消静音") : String(localized: "静音")
    }

    private var muteHelpText: String {
        store.volume < 1 ? String(localized: "静音：开（⌥⌘↓）") : String(localized: "静音：关（⌥⌘↓）")
    }

    private var volumeIconName: String {
        switch store.volume {
        case ..<1:
            "speaker.slash.fill"
        case ..<35:
            "speaker.wave.1.fill"
        case ..<70:
            "speaker.wave.2.fill"
        default:
            "speaker.wave.3.fill"
        }
    }

    private func scheduleDismissIfNeeded() {
        dismissTask?.cancel()
        dismissTask = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            if !isHoveringButton && !isHoveringPopover && !isDraggingVolume && !popoverHandle.isPointerInsidePopoverOrAnchor {
                isShowingPopover = false
            }
        }
    }
}

@MainActor
private final class VolumePopoverHandle {
    var checkPointerInside: (() -> Bool)?

    var isPointerInsidePopoverOrAnchor: Bool {
        checkPointerInside?() ?? false
    }
}

private struct NativeVolumePopoverPresenter<PopoverContent: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let popoverHandle: VolumePopoverHandle
    let onPopoverHoverChanged: (Bool) -> Void
    @ViewBuilder let content: () -> PopoverContent

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isPresented: $isPresented,
            onPopoverHoverChanged: onPopoverHoverChanged
        )
    }

    func makeNSView(context: Context) -> PopoverAnchorView {
        let coordinator = context.coordinator
        popoverHandle.checkPointerInside = { [weak coordinator] in
            coordinator?.isPointerInsidePopoverOrAnchor() ?? false
        }
        return PopoverAnchorView()
    }

    func updateNSView(_ nsView: PopoverAnchorView, context: Context) {
        context.coordinator.isPresented = $isPresented
        context.coordinator.onPopoverHoverChanged = onPopoverHoverChanged
        context.coordinator.update(
            anchorView: nsView,
            isPresented: isPresented,
            rootView: content()
        )
    }

    static func dismantleNSView(_ nsView: PopoverAnchorView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class PopoverAnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closeIfNeeded()
    }

    private final class HoverTrackingHostingView<Content: View>: NSHostingView<Content> {
        var onHoverChanged: (Bool) -> Void
        private var hoverTrackingArea: NSTrackingArea?

        init(rootView: Content, onHoverChanged: @escaping (Bool) -> Void) {
            self.onHoverChanged = onHoverChanged
            super.init(rootView: rootView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @available(*, unavailable)
        required init(rootView: Content) {
            fatalError("init(rootView:) has not been implemented")
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverTrackingArea {
                removeTrackingArea(hoverTrackingArea)
            }
            let trackingArea = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(trackingArea)
            hoverTrackingArea = trackingArea
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            onHoverChanged(true)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            onHoverChanged(false)
        }
    }

    private final class HoverTrackingHostingController<Content: View>: NSViewController {
        private let hostingView: HoverTrackingHostingView<Content>

        init(rootView: Content, onHoverChanged: @escaping (Bool) -> Void) {
            self.hostingView = HoverTrackingHostingView(
                rootView: rootView,
                onHoverChanged: onHoverChanged
            )
            super.init(nibName: nil, bundle: nil)
            preferredContentSize = hostingView.fittingSize
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func loadView() {
            view = hostingView
        }

        var rootView: Content {
            get { hostingView.rootView }
            set {
                hostingView.rootView = newValue
                let fitting = hostingView.fittingSize
                if preferredContentSize != fitting {
                    preferredContentSize = fitting
                }
            }
        }

        var onHoverChanged: (Bool) -> Void {
            get { hostingView.onHoverChanged }
            set { hostingView.onHoverChanged = newValue }
        }

        override func viewDidLayout() {
            super.viewDidLayout()
            let fitting = hostingView.fittingSize
            if preferredContentSize != fitting {
                preferredContentSize = fitting
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        var isPresented: Binding<Bool>
        var onPopoverHoverChanged: (Bool) -> Void
        private var popover: NSPopover?
        private var hostingController: HoverTrackingHostingController<PopoverContent>?
        private weak var anchorView: NSView?
        nonisolated(unsafe) private var localEventMonitor: Any?
        nonisolated(unsafe) private var isObservingResignActive = false

        init(
            isPresented: Binding<Bool>,
            onPopoverHoverChanged: @escaping (Bool) -> Void
        ) {
            self.isPresented = isPresented
            self.onPopoverHoverChanged = onPopoverHoverChanged
        }

        deinit {
            if let localEventMonitor {
                NSEvent.removeMonitor(localEventMonitor)
            }
            if isObservingResignActive {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSApplication.didResignActiveNotification,
                    object: nil
                )
            }
        }

        func isPointerInsidePopoverOrAnchor() -> Bool {
            let mouseLocation = NSEvent.mouseLocation

            if let popoverWindow = popover?.contentViewController?.view.window,
               popoverWindow.frame.contains(mouseLocation) {
                return true
            }

            if let anchorView,
               let anchorWindow = anchorView.window {
                let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
                let anchorRectOnScreen = anchorWindow.convertToScreen(anchorRectInWindow)
                if anchorRectOnScreen.contains(mouseLocation) {
                    return true
                }
            }

            return false
        }

        func update(anchorView: NSView, isPresented: Bool, rootView: PopoverContent) {
            self.anchorView = anchorView

            if isPresented {
                if let hostingController, popover != nil {
                    hostingController.onHoverChanged = { [weak self] hovering in
                        self?.onPopoverHoverChanged(hovering)
                    }
                    hostingController.rootView = rootView
                } else {
                    showNewPopover(relativeTo: anchorView, rootView: rootView)
                }
            } else {
                closeIfNeeded()
            }
        }

        func teardown() {
            removeMonitors()
            if let hostingController {
                hostingController.onHoverChanged = { _ in }
                self.hostingController = nil
            }
            if let popover {
                self.popover = nil
                popover.delegate = nil
                if popover.isShown {
                    popover.close()
                }
            }
        }

        private func showNewPopover(relativeTo anchorView: NSView, rootView: PopoverContent) {
            guard anchorView.window != nil else { return }

            let controller = HoverTrackingHostingController(
                rootView: rootView,
                onHoverChanged: { [weak self] hovering in
                    self?.onPopoverHoverChanged(hovering)
                }
            )
            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = true
            popover.delegate = self
            popover.contentViewController = controller

            self.hostingController = controller
            self.popover = popover

            popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY)
            installMonitors()
        }

        func closeIfNeeded() {
            removeMonitors()
            if let hostingController {
                hostingController.onHoverChanged = { _ in }
                self.hostingController = nil
            }
            guard let popover else { return }
            self.popover = nil
            popover.delegate = nil
            if popover.isShown {
                popover.performClose(nil)
            }
        }

        private func installMonitors() {
            guard localEventMonitor == nil else { return }

            localEventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .keyDown]
            ) { [weak self] event in
                guard let self, let popover = self.popover, popover.isShown else {
                    return event
                }

                if event.type == .keyDown {
                    if event.keyCode == 53 {
                        self.dismissFromOutside()
                        return nil
                    }
                    return event
                }

                if let popoverWindow = popover.contentViewController?.view.window,
                   event.window === popoverWindow {
                    return event
                }

                if let anchorView = self.anchorView,
                   let anchorWindow = anchorView.window,
                   event.window === anchorWindow {
                    let pointInAnchor = anchorView.convert(event.locationInWindow, from: nil)
                    if anchorView.bounds.contains(pointInAnchor) {
                        return event
                    }
                }

                self.dismissFromOutside()
                return event
            }

            if !isObservingResignActive {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(handleApplicationDidResignActive),
                    name: NSApplication.didResignActiveNotification,
                    object: nil
                )
                isObservingResignActive = true
            }
        }

        private func removeMonitors() {
            if let localEventMonitor {
                NSEvent.removeMonitor(localEventMonitor)
                self.localEventMonitor = nil
            }
            if isObservingResignActive {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSApplication.didResignActiveNotification,
                    object: nil
                )
                isObservingResignActive = false
            }
        }

        @objc private func handleApplicationDidResignActive(_ notification: Notification) {
            dismissFromOutside()
        }

        private func dismissFromOutside() {
            closeIfNeeded()
            if isPresented.wrappedValue {
                isPresented.wrappedValue = false
            }
        }

        func popoverDidClose(_ notification: Notification) {
            guard let closedPopover = notification.object as? NSPopover,
                  closedPopover === self.popover else {
                return
            }
            removeMonitors()
            if let hostingController {
                hostingController.onHoverChanged = { _ in }
                self.hostingController = nil
            }
            self.popover = nil
            if isPresented.wrappedValue {
                Task { @MainActor [weak self] in
                    guard let self, self.popover == nil else { return }
                    self.isPresented.wrappedValue = false
                }
            }
        }
    }
}

private struct NativeVerticalVolumeSlider: NSViewRepresentable {
    @Binding var volume: Double
    let onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(volume: $volume, onEditingChanged: onEditingChanged)
    }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(
            value: volume,
            minValue: 0,
            maxValue: 100,
            target: context.coordinator,
            action: #selector(Coordinator.valueChanged(_:))
        )
        slider.isVertical = true
        slider.sliderType = .linear
        slider.isContinuous = true
        slider.controlSize = .regular
        slider.setAccessibilityLabel(String(localized: "音量"))
        return slider
    }

    func updateNSView(_ nsView: NSSlider, context: Context) {
        context.coordinator.volume = $volume
        context.coordinator.onEditingChanged = onEditingChanged
        if !context.coordinator.isDragging, abs(nsView.doubleValue - volume) > 0.5 {
            nsView.doubleValue = volume
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var volume: Binding<Double>
        var onEditingChanged: (Bool) -> Void
        var isDragging = false

        init(volume: Binding<Double>, onEditingChanged: @escaping (Bool) -> Void) {
            self.volume = volume
            self.onEditingChanged = onEditingChanged
        }

        @objc func valueChanged(_ sender: NSSlider) {
            let newValue = sender.doubleValue.rounded()
            let eventType = NSApp.currentEvent?.type

            switch eventType {
            case .leftMouseDown, .leftMouseDragged:
                if !isDragging {
                    isDragging = true
                    onEditingChanged(true)
                }
                volume.wrappedValue = newValue
            case .leftMouseUp:
                volume.wrappedValue = newValue
                if isDragging {
                    isDragging = false
                    onEditingChanged(false)
                } else {
                    onEditingChanged(true)
                    onEditingChanged(false)
                }
            default:
                volume.wrappedValue = newValue
            }
        }
    }
}

#if DEBUG
#Preview("macOS 迷你播放栏") {
    let store = PlayerStore()
    store.playbackState = .playing
    store.playMode = .repeatAll
    store.volume = 48
    store.nowPlaying = NowPlayingTrack(
        trackNumber: 1,
        title: "夜晚城市漫步",
        artist: "苏晚晴",
        album: "霓虹信件",
        artworkURL: nil,
        elapsedSeconds: 74,
        durationSeconds: 228,
        resourceURI: ""
    )

    return MacMiniPlayerBarView(store: store, onOpenNowPlaying: {})
        .frame(width: 1080)
        .padding(.top, 16)
}
#endif
#endif
