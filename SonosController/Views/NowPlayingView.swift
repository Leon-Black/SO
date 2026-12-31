import SwiftUI

struct NowPlayingView: View {
    enum RightPanel: Equatable {
        case none
        case lyrics
        case playlist
    }

    @Bindable var store: PlayerStore
    var netEaseStore: NetEaseMusicStore? = nil
    @Binding var activePanel: RightPanel
    var sheetColorScheme: ColorScheme? = nil
    var onOpenDestinationItem: ((MusicServiceItem) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ToastStore.self) private var toastStore: ToastStore?
    @State private var lastNonEmptyPanel: RightPanel
    @State private var trackActions = NetEaseTrackActionCoordinator()
    @State private var playlistPickerTarget: PlaylistPickerTarget?

    #if !os(macOS)
    @AppStorage(AppStorageKey.showLyricsTranslation) private var showLyricsTranslation = true
    @Environment(\.dismiss) private var dismiss
    @State private var shouldAnimateHorizontalPanelSwitch = false
    #endif

    init(
        store: PlayerStore,
        netEaseStore: NetEaseMusicStore? = nil,
        activePanel: Binding<RightPanel> = .constant(.playlist),
        sheetColorScheme: ColorScheme? = nil,
        onOpenDestinationItem: ((MusicServiceItem) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.netEaseStore = netEaseStore
        self._activePanel = activePanel
        self.sheetColorScheme = sheetColorScheme
        self._lastNonEmptyPanel = State(
            initialValue: activePanel.wrappedValue == .none ? .playlist : activePanel.wrappedValue
        )
        self.onOpenDestinationItem = onOpenDestinationItem
        self.onDismiss = onDismiss
    }

    var body: some View {
        Group {
            #if os(macOS)
            macImmersiveBody
            #else
            iosImmersiveBody
            #endif
        }
        .onAppear {
            if activePanel == .lyrics {
                store.refreshLyricsIfNeeded()
            } else if activePanel == .playlist {
                Task {
                    await store.refreshQueue()
                }
            }
        }
        .task(id: "\(isNetEaseAuthorized)-\(netEaseStore?.webAccountStore.isSignedIn ?? false)") {
            if let netEaseStore, netEaseStore.isAuthorized, netEaseStore.webAccountStore.isSignedIn {
                await netEaseStore.webAccountStore.loadCreatedPlaylistsIfNeeded()
            }
        }
        .netEaseActionErrorAlert(
            isPresented: $trackActions.isShowingActionError,
            message: trackActions.actionErrorMessage,
            needsWebLogin: $trackActions.actionErrorNeedsWebLogin,
            webAccountStore: netEaseStore?.webAccountStore,
            onBeforePromptLogin: onDismiss
        )
        .onChange(of: isWebSignedIn) { _, signedIn in
            if !signedIn {
                playlistPickerTarget = nil
            }
        }
        .onChange(of: activePanel) { _, newPanel in
            if newPanel != .none {
                lastNonEmptyPanel = newPanel
            }
            if newPanel == .lyrics {
                store.refreshLyricsIfNeeded()
            } else if newPanel == .playlist {
                Task {
                    await store.refreshQueue()
                }
            }
        }
        .onDisappear {
            playlistPickerTarget = nil
            trackActions.cancelPendingLinkResolution(toastStore: toastStore)
        }
    }

    #if os(macOS)
    private var macImmersiveBody: some View {
        GeometryReader { geometry in
            let isShowingSidePanel = activePanel != .none
            let sidePanelLeadingInset: CGFloat = isShowingSidePanel ? 48 : 0
            let leftColumnWidth = isShowingSidePanel
                ? max(geometry.size.width * 0.5, 380)
                : geometry.size.width
            let isCompactHeight = geometry.size.height < 690
            let coverSize = min(
                440,
                max(isCompactHeight ? 180 : 240, min(leftColumnWidth - 100, geometry.size.height - (isCompactHeight ? 330 : 390)))
            )
            let minimumControlWidth: CGFloat = 304
            let availableControlWidth = max(
                minimumControlWidth,
                leftColumnWidth - sidePanelLeadingInset - 48
            )
            let controlWidth = min(availableControlWidth, max(coverSize, minimumControlWidth))

            HStack(spacing: 0) {
                macLeftControlColumn(coverSize: coverSize, controlWidth: controlWidth)
                    .geometryGroup()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, sidePanelLeadingInset)
                    .frame(width: leftColumnWidth, height: geometry.size.height)

                if isShowingSidePanel {
                    immersiveSidePanel(for: resolvedRightPanel, queueHorizontalInset: 48)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .transition(sidePanelContainerTransition)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .animation(panelTransitionAnimation, value: activePanel)
        }
        .background {
            immersiveBackdrop
        }
        .contentShape(.rect)
        .environment(\.colorScheme, .dark)
    }

    private func macLeftControlColumn(coverSize: CGFloat, controlWidth: CGFloat) -> some View {
        let coverCornerRadius = Self.coverCornerRadius(for: coverSize)
        let isCompactLayout = coverSize < 240

        return VStack(alignment: .leading, spacing: isCompactLayout ? 16 : 24) {
            ArtworkView(
                url: store.nowPlaying.artworkURL,
                fallbackURL: store.nowPlayingFallbackArtworkURL,
                cornerRadius: coverCornerRadius,
                maxPixelSize: 960
            )
            .frame(width: coverSize, height: coverSize)
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

            immersiveTrackMetadata

            PlaybackProgressBarView(store: store, style: .immersiveLight)

            immersiveTransportControls

            immersiveVolumeRow

            immersiveSpeakerLabel
                .frame(maxWidth: .infinity)
        }
        .frame(width: controlWidth)
        .padding(.vertical, isCompactLayout ? 24 : 48)
    }

    private var sidePanelContainerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }
    #endif

    private var resolvedRightPanel: RightPanel {
        activePanel == .none ? lastNonEmptyPanel : activePanel
    }

    private var queuePanelTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity)
    }

    private var lyricsPanelTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }

    private func immersiveQueuePanel(horizontalInset: CGFloat) -> some View {
        let isSignedIn = isWebSignedIn
        let playlists = targetPlaylists

        return QueueListView(
            tracks: store.queue,
            totalTrackCount: store.queueTotalCount,
            currentTrackNumber: store.nowPlaying.trackNumber,
            immersiveHorizontalInset: horizontalInset,
            fallbackArtworkURL: { track in
                store.fallbackArtworkURL(for: track)
            },
            onSelectTrack: { track in
                store.playQueueTrack(track)
            },
            onClearQueue: {
                store.clearQueue()
            },
            onMoveTracks: { source, destination in
                store.moveQueueTracks(from: source, to: destination)
            },
            onRemoveTrack: { track in
                store.removeQueueTrack(track)
            },
            isTrackLiked: { track in
                isQueueTrackLiked(track)
            },
            canToggleLike: { track in
                canToggleLikeQueueTrack(track)
            },
            onToggleLike: (netEaseStore?.isAuthorized == true && store.selectedSpeaker != nil) ? { track in
                toggleLikeQueueTrack(track)
            } : nil,
            targetPlaylists: playlists,
            onAddToPlaylist: (isNetEaseAuthorized && isSignedIn && netEaseStore != nil) ? { track, playlist in
                addQueueTrackToPlaylist(track, playlist: playlist)
            } : nil,
            onPromptLoginForPlaylist: (isNetEaseAuthorized && !isSignedIn && netEaseStore != nil) ? {
                promptLoginForPlaylist()
            } : nil,
            onOpenAlbum: canResolveQueueMetadataLinks ? { track in
                openQueueMetadataLink(for: track, target: .album)
            } : nil,
            onOpenArtist: canResolveQueueMetadataLinks ? { track, artistName in
                openQueueMetadataLink(for: track, target: .artist(name: artistName))
            } : nil
        )
    }

    private func immersiveLyricsPanel(isActive: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 0.15, paused: !isActive || !store.playbackState.isPlaying)) { context in
            let currentTime = store.estimatedElapsedSeconds(at: context.date)
            LyricsView(
                state: store.lyricsState,
                currentTime: currentTime,
                isPlaying: store.playbackState.isPlaying,
                liveElapsedTime: { date in
                    store.estimatedElapsedSeconds(at: date)
                },
                style: .immersive,
                onSeek: { seconds in
                    store.seek(to: seconds)
                },
                onRetry: {
                    store.refreshLyricsIfNeeded(force: true)
                }
            )
            .equatable()
        }
    }

    #if os(macOS)
    private func immersiveSidePanel(
        for panel: RightPanel,
        queueHorizontalInset: CGFloat
    ) -> some View {
        ZStack {
            if panel == .playlist {
                immersiveQueuePanel(horizontalInset: queueHorizontalInset)
                    .geometryGroup()
                    .transition(queuePanelTransition)
            }

            if panel == .lyrics {
                immersiveLyricsPanel(isActive: true)
                    .geometryGroup()
                    .transition(lyricsPanelTransition)
            }
        }
    }
    #endif

    private var canResolveQueueMetadataLinks: Bool {
        netEaseStore?.isAuthorized == true
            && store.selectedSpeaker != nil
            && onOpenDestinationItem != nil
    }

    private func openQueueMetadataLink(
        for track: QueueTrack,
        target: MusicServiceLinkTarget
    ) {
        guard let netEaseStore,
              netEaseStore.isAuthorized,
              let speaker = store.selectedSpeaker,
              let onOpenDestinationItem else {
            return
        }
        trackActions.openMetadataLink(
            for: track.asLinkLookupItem,
            target: target,
            netEaseStore: netEaseStore,
            speaker: speaker,
            toastStore: toastStore,
            onOpenItem: onOpenDestinationItem
        )
    }

    static func panelTransitionAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.4)
    }

    private var panelTransitionAnimation: Animation {
        Self.panelTransitionAnimation(reduceMotion: reduceMotion)
    }

    private static func coverCornerRadius(for coverSize: CGFloat) -> CGFloat {
        min(24, max(12, (coverSize * (24.0 / 440.0)).rounded()))
    }

    private var immersiveBackdrop: some View {
        ImmersiveFlowingBackdrop(
            artworkURL: store.nowPlaying.artworkURL,
            fallbackURL: store.nowPlayingFallbackArtworkURL,
            isPlaying: store.playbackState.isPlaying
        )
    }

    private var isNetEaseAuthorized: Bool {
        netEaseStore?.isAuthorized == true
    }

    private var isWebSignedIn: Bool {
        isNetEaseAuthorized && netEaseStore?.webAccountStore.isSignedIn == true
    }

    private var targetPlaylists: [NetEaseWebPlaylist] {
        guard isWebSignedIn, let netEaseStore else { return [] }
        return netEaseStore.webTargetPlaylists()
    }

    private var nowPlayingResourceURI: String {
        let direct = store.nowPlaying.resourceURI.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty {
            return direct
        }
        return store.queue.first(where: { $0.position == store.nowPlaying.trackNumber })?.resourceURI ?? ""
    }

    private var nowPlayingSMAPITrackID: String? {
        NetEaseMusicStore.smapiTrackID(fromResourceURI: nowPlayingResourceURI)
    }

    private var nowPlayingNetEaseItem: MusicServiceItem? {
        guard let smapiID = nowPlayingSMAPITrackID else { return nil }
        return store.nowPlaying.asMusicServiceItem(id: smapiID)
    }

    private var isNowPlayingLiked: Bool {
        guard let netEaseStore, let item = nowPlayingNetEaseItem else { return false }
        return netEaseStore.isTrackLiked(item)
    }

    private var canToggleLikeNowPlaying: Bool {
        store.nowPlaying.hasPlayableTrack
            && store.selectedSpeaker != nil
            && netEaseStore?.isAuthorized == true
            && nowPlayingNetEaseItem != nil
    }

    private var canAddNowPlayingToPlaylist: Bool {
        store.nowPlaying.hasPlayableTrack && isNetEaseAuthorized
    }

    private func toggleLikeNowPlaying() {
        guard let netEaseStore,
              let speaker = store.selectedSpeaker,
              let item = nowPlayingNetEaseItem else {
            return
        }
        trackActions.toggleLike(
            for: item,
            netEaseStore: netEaseStore,
            speaker: speaker,
            toastStore: toastStore
        )
    }

    private func presentAddNowPlayingToPlaylist() {
        guard store.nowPlaying.hasPlayableTrack else { return }
        let item = store.nowPlaying.asMusicServiceItem(id: nowPlayingSMAPITrackID ?? "")
        playlistPickerTarget = PlaylistPickerTarget(
            item: item,
            title: store.nowPlaying.title,
            artist: store.nowPlaying.artist
        )
        if let netEaseStore, isWebSignedIn, targetPlaylists.isEmpty {
            Task {
                await netEaseStore.webAccountStore.loadCreatedPlaylistsIfNeeded()
            }
        }
    }

    private func addSnapshotToPlaylist(_ target: PlaylistPickerTarget, playlist: NetEaseWebPlaylist) {
        playlistPickerTarget = nil
        guard let netEaseStore else { return }
        trackActions.addTrackToWebPlaylist(
            target.item,
            playlist: playlist,
            netEaseStore: netEaseStore,
            toastStore: toastStore
        )
    }

    private func netEaseItem(for track: QueueTrack) -> MusicServiceItem? {
        guard let smapiID = NetEaseMusicStore.smapiTrackID(fromResourceURI: track.resourceURI) else {
            return nil
        }
        return track.asMusicServiceItem(id: smapiID)
    }

    private func isQueueTrackLiked(_ track: QueueTrack) -> Bool {
        guard let netEaseStore, let item = netEaseItem(for: track) else { return false }
        return netEaseStore.isTrackLiked(item)
    }

    private func canToggleLikeQueueTrack(_ track: QueueTrack) -> Bool {
        store.selectedSpeaker != nil
            && netEaseStore?.isAuthorized == true
            && netEaseItem(for: track) != nil
    }

    private func toggleLikeQueueTrack(_ track: QueueTrack) {
        guard let netEaseStore,
              let speaker = store.selectedSpeaker,
              let item = netEaseItem(for: track) else {
            return
        }
        trackActions.toggleLike(
            for: item,
            netEaseStore: netEaseStore,
            speaker: speaker,
            toastStore: toastStore
        )
    }

    private func addQueueTrackToPlaylist(_ track: QueueTrack, playlist: NetEaseWebPlaylist) {
        guard let netEaseStore else { return }
        let smapiID = NetEaseMusicStore.smapiTrackID(fromResourceURI: track.resourceURI) ?? ""
        let item = track.asMusicServiceItem(id: smapiID)
        trackActions.addTrackToWebPlaylist(
            item,
            playlist: playlist,
            netEaseStore: netEaseStore,
            toastStore: toastStore
        )
    }

    private func promptLoginForPlaylist() {
        guard let netEaseStore, netEaseStore.isAuthorized else { return }
        onDismiss?()
        netEaseStore.webAccountStore.isShowingLoginSheet = true
    }

    private var immersiveTrackMetadata: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.nowPlaying.title)
                    .font(.title2.weight(.bold).width(.expanded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .help(store.nowPlaying.title)

                if !store.nowPlaying.artist.isEmpty {
                    Text(store.nowPlaying.artist)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(store.nowPlaying.artist)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isNetEaseAuthorized {
                immersiveTrackActionButtons
            }
        }
    }

    private var immersiveTrackActionButtons: some View {
        let likeDescriptor = MediaAction.toggleLike(isLiked: isNowPlayingLiked)
        let addDescriptor = isWebSignedIn ? MediaAction.addToPlaylist : MediaAction.addToPlaylistPrompt

        return HStack(spacing: 2) {
            Button(
                likeDescriptor.title,
                systemImage: isNowPlayingLiked ? "heart.fill" : "heart"
            ) {
                toggleLikeNowPlaying()
            }
            .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
            .animation(.default, value: isNowPlayingLiked)
            .buttonStyle(
                .roundedSquareIcon(
                    tone: .immersive,
                    shape: immersiveButtonShape,
                    containerSize: 44,
                    symbolSize: immersiveSecondarySymbolSize,
                    isSelected: isNowPlayingLiked
                )
            )
            .disabled(!canToggleLikeNowPlaying)
            #if os(macOS)
            .help(likeDescriptor.title)
            #endif

            if isWebSignedIn {
                Button(addDescriptor.title, systemImage: "plus") {
                    presentAddNowPlayingToPlaylist()
                }
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: immersiveButtonShape,
                        containerSize: 44,
                        symbolSize: immersiveSecondarySymbolSize
                    )
                )
                .disabled(!canAddNowPlayingToPlaylist)
                #if os(macOS)
                .help(addDescriptor.title)
                #endif
                .popover(item: $playlistPickerTarget) { target in
                    PlaylistPickerPopoverView(
                        target: target,
                        playlists: targetPlaylists,
                        isLoading: netEaseStore?.webAccountStore.isLoadingPlaylists == true,
                        sheetColorScheme: sheetColorScheme,
                        onSelectPlaylist: { playlist in
                            addSnapshotToPlaylist(target, playlist: playlist)
                        }
                    )
                }
            } else {
                Button(addDescriptor.title, systemImage: "plus") {
                    promptLoginForPlaylist()
                }
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: immersiveButtonShape,
                        containerSize: 44,
                        symbolSize: immersiveSecondarySymbolSize
                    )
                )
                .disabled(!canAddNowPlayingToPlaylist)
                #if os(macOS)
                .help(addDescriptor.title)
                #endif
            }
        }
    }

    private var immersiveButtonShape: RoundedSquareIconButtonStyle.ButtonShape {
        #if os(macOS)
        .roundedSquare
        #else
        .circle
        #endif
    }

    private var immersiveTransportButtonSize: CGFloat {
        #if os(macOS)
        48
        #else
        56
        #endif
    }

    private var immersiveSecondarySymbolSize: CGFloat {
        #if os(macOS)
        14
        #else
        16
        #endif
    }

    private var immersiveTransportControls: some View {
        HStack(spacing: 0) {
            let shuffleTitle = store.playMode.isShuffleEnabled ? String(localized: "关闭随机播放") : String(localized: "开启随机播放")
            let shuffleHelpText = store.playMode.isShuffleEnabled
                ? String(localized: "随机播放：开（⌥⌘S）")
                : String(localized: "随机播放：关（⌥⌘S）")
            Button(shuffleTitle, systemImage: "shuffle") {
                store.toggleShuffle()
            }
            .buttonStyle(
                .roundedSquareIcon(
                    tone: .immersive,
                    shape: immersiveButtonShape,
                    symbolSize: immersiveSecondarySymbolSize,
                    isSelected: store.playMode.isShuffleEnabled
                )
            )
            .disabled(store.selectedSpeaker == nil)
            #if os(macOS)
            .help(shuffleHelpText)
            #endif

            Spacer()

            HStack(spacing: 24) {
                Button("上一首", systemImage: "backward.fill") {
                    store.previousTrack()
                }
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: immersiveButtonShape,
                        containerSize: immersiveTransportButtonSize,
                        symbolSize: 20
                    )
                )
                .disabled(!store.canSkipToPreviousTrack)
                #if os(macOS)
                .help(String(localized: "上一首（⌘←）"))
                #endif

                let playPauseTitle = store.playbackState.isPlaying ? String(localized: "暂停") : String(localized: "播放")
                Button(
                    playPauseTitle,
                    systemImage: store.playbackState.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    store.togglePlayPause()
                }
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                .animation(.default, value: store.playbackState.isPlaying)
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: immersiveButtonShape,
                        containerSize: immersiveTransportButtonSize,
                        symbolSize: 28
                    )
                )
                .disabled(!store.canTogglePlayPause)
                #if os(macOS)
                .help(store.playbackState.isPlaying ? String(localized: "暂停（空格）") : String(localized: "播放（空格）"))
                #endif

                Button("下一首", systemImage: "forward.fill") {
                    store.nextTrack()
                }
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: immersiveButtonShape,
                        containerSize: immersiveTransportButtonSize,
                        symbolSize: 20
                    )
                )
                .disabled(!store.canSkipToNextTrack)
                #if os(macOS)
                .help(String(localized: "下一首（⌘→）"))
                #endif
            }

            Spacer()

            let repeatTitle = store.playMode.repeatMode.displayText
            Button(repeatTitle, systemImage: store.playMode.repeatMode.systemImage) {
                store.cycleRepeatMode()
            }
            .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
            .animation(.default, value: store.playMode.repeatMode)
            .buttonStyle(
                .roundedSquareIcon(
                    tone: .immersive,
                    shape: immersiveButtonShape,
                    symbolSize: immersiveSecondarySymbolSize,
                    isSelected: store.playMode.repeatMode.isActive
                )
            )
            .disabled(store.selectedSpeaker == nil)
            #if os(macOS)
            .help(repeatHelpText)
            #endif
        }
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

    private var immersiveSpeakerLabel: some View {
        ImmersiveSpeakerLabel(
            speakerName: store.selectedSpeaker?.name ?? "Sonos",
            speakerIPAddress: store.selectedSpeaker?.host
        )
    }

    #if !os(macOS)
    private func immersiveUtilityRow(
        isQueueSelected: Bool,
        isLyricsSelected: Bool,
        onToggleQueue: @escaping () -> Void,
        onToggleLyrics: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            let playlistTitle = isQueueSelected ? String(localized: "收起播放队列") : String(localized: "显示播放队列")
            Button(playlistTitle, systemImage: "list.bullet", action: onToggleQueue)
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: .circle,
                        symbolSize: immersiveSecondarySymbolSize,
                        isSelected: isQueueSelected
                    )
                )
                .help(playlistTitle)

            Spacer()

            immersiveSpeakerLabel

            Spacer()

            let lyricsTitle = isLyricsSelected ? String(localized: "收起歌词") : String(localized: "显示歌词")
            Button(lyricsTitle, systemImage: "quote.bubble", action: onToggleLyrics)
                .buttonStyle(
                    .roundedSquareIcon(
                        tone: .immersive,
                        shape: .circle,
                        symbolSize: immersiveSecondarySymbolSize,
                        isSelected: isLyricsSelected
                    )
                )
                .help(lyricsTitle)
        }
    }
    #endif

    private var immersiveVolumeRow: some View {
        let isSpeakerConnected = store.selectedSpeaker != nil
        return ImmersiveVolumeSliderRow(
            volume: Binding(
                get: { store.volume },
                set: { store.updateVolume($0) }
            ),
            isMuted: store.isMuted,
            onToggleMute: {
                store.toggleMute()
            },
            onEditingChanged: { editing in
                if editing {
                    store.beginVolumeAdjustment()
                } else {
                    store.endVolumeAdjustment()
                }
            }
        )
        .disabled(!isSpeakerConnected)
        .opacity(isSpeakerConnected ? 1 : RoundedSquareIconButtonStyle.Metrics.disabledOpacity)
    }

    #if !os(macOS)
    private var iosImmersiveBody: some View {
        NavigationStack {
            GeometryReader { geometry in
                let horizontalInset: CGFloat = geometry.size.width < 375 ? 20 : 24
                let isShowingPanel = activePanel != .none
                let isCoverActive = !isShowingPanel
                let displayedPanel = resolvedRightPanel
                let isQueueDisplayed = displayedPanel == .playlist
                let isLyricsDisplayed = displayedPanel == .lyrics
                let isQueueActive = activePanel == .playlist
                let isLyricsActive = activePanel == .lyrics
                let horizontalAnimation = shouldAnimateHorizontalPanelSwitch ? panelTransitionAnimation : nil

                let controlSpacing: CGFloat = geometry.size.height < 700 ? 18 : 24

                VStack(spacing: controlSpacing) {
                    ZStack {
                        iosCoverSection(horizontalInset: horizontalInset)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .animation(panelTransitionAnimation) { view in
                                view
                                    .scaleEffect(isCoverActive || reduceMotion ? 1.0 : 0.92)
                                    .opacity(isCoverActive ? 1 : 0)
                            }
                            .allowsHitTesting(isCoverActive)
                            .accessibilityHidden(!isCoverActive)
                            .zIndex(0)

                        ZStack {
                            immersiveQueuePanel(horizontalInset: horizontalInset)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .geometryGroup()
                                .offset(x: isQueueDisplayed || reduceMotion ? 0 : -geometry.size.width)
                                .opacity(isQueueDisplayed ? 1 : 0)
                                .animation(horizontalAnimation, value: displayedPanel)
                                .allowsHitTesting(isQueueActive)
                                .accessibilityHidden(!isQueueActive)

                            immersiveLyricsPanel(isActive: isLyricsActive)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .geometryGroup()
                                .offset(x: isLyricsDisplayed || reduceMotion ? 0 : geometry.size.width)
                                .opacity(isLyricsDisplayed ? 1 : 0)
                                .animation(horizontalAnimation, value: displayedPanel)
                                .allowsHitTesting(isLyricsActive)
                                .accessibilityHidden(!isLyricsActive)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .animation(panelTransitionAnimation) { view in
                            view
                                .scaleEffect(isShowingPanel || reduceMotion ? 1.0 : 1.08)
                                .opacity(isShowingPanel ? 1 : 0)
                        }
                        .allowsHitTesting(isShowingPanel)
                        .accessibilityHidden(!isShowingPanel)
                        .zIndex(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    VStack(spacing: controlSpacing) {
                        PlaybackProgressBarView(store: store, style: .immersiveLight)

                        immersiveTransportControls

                        immersiveVolumeRow

                        immersiveUtilityRow(
                            isQueueSelected: activePanel == .playlist,
                            isLyricsSelected: activePanel == .lyrics,
                            onToggleQueue: {
                                toggleIOSPanel(.playlist)
                            },
                            onToggleLyrics: {
                                toggleIOSPanel(.lyrics)
                            }
                        )
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.bottom, 8)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .background {
                immersiveBackdrop
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button {
                        if let onDismiss {
                            onDismiss()
                        } else {
                            dismiss()
                        }
                    } label: {
                        Capsule()
                            .fill(.white.opacity(0.4))
                            .frame(width: 48, height: 6)
                            .frame(width: 120, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭正在播放")
                }

                if activePanel == .lyrics && store.lyricsState.hasTranslations {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(
                            showLyricsTranslation ? String(localized: "隐藏歌词翻译") : String(localized: "显示歌词翻译"),
                            systemImage: "character.bubble"
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showLyricsTranslation.toggle()
                            }
                        }
                        .buttonStyle(
                            .roundedSquareIcon(
                                tone: .immersive,
                                shape: .circle,
                                containerSize: 40,
                                symbolSize: immersiveSecondarySymbolSize,
                                isSelected: showLyricsTranslation
                            )
                        )
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    private func iosCoverSection(horizontalInset: CGFloat) -> some View {
        GeometryReader { sectionGeometry in
            let contentWidth = max(sectionGeometry.size.width - horizontalInset * 2, 200)
            let metadataReserve: CGFloat = 78
            let coverSize = min(
                contentWidth,
                max(180, sectionGeometry.size.height - metadataReserve)
            )
            let coverCornerRadius = Self.coverCornerRadius(for: coverSize)

            VStack(alignment: .leading, spacing: 24) {
                ArtworkView(
                    url: store.nowPlaying.artworkURL,
                    fallbackURL: store.nowPlayingFallbackArtworkURL,
                    cornerRadius: coverCornerRadius,
                    maxPixelSize: 960
                )
                .frame(width: coverSize, height: coverSize)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                immersiveTrackMetadata
            }
            .padding(.horizontal, horizontalInset)
            .frame(width: sectionGeometry.size.width, height: sectionGeometry.size.height)
        }
    }

    private func toggleIOSPanel(_ panel: RightPanel) {
        let nextPanel: RightPanel = activePanel == panel ? .none : panel
        shouldAnimateHorizontalPanelSwitch = activePanel != .none && nextPanel != .none
        if nextPanel != .none {
            lastNonEmptyPanel = nextPanel
        }
        activePanel = nextPanel
    }
    #endif
}

private struct ImmersiveFlowingBackdrop: View {
    let artworkURL: URL?
    let fallbackURL: URL?
    let isPlaying: Bool

    @State private var extractedPalette: ArtworkFlowingPalette?

    private struct PaletteLoadKey: Equatable {
        let artworkURL: URL?
        let fallbackURL: URL?
    }

    private var candidateURLs: [URL] {
        [artworkURL, fallbackURL].compactMap { $0 }
    }

    private var activePalette: ArtworkFlowingPalette {
        if let extractedPalette {
            return extractedPalette
        }
        if let cached = ArtworkCacheStore.shared.cachedFlowingPalette(from: candidateURLs) {
            return cached
        }
        return .defaultDark
    }

    var body: some View {
        FlowingGradientArtworkView(
            palette: activePalette,
            style: .orbs,
            isPaused: !isPlaying,
            speed: 1.6,
            renderDimension: 256
        )
        .overlay {
            LinearGradient(
                colors: [
                    .black.opacity(0.2 ),
                    .black.opacity(0.4)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
        .ignoresSafeArea()
        .task(id: PaletteLoadKey(artworkURL: artworkURL, fallbackURL: fallbackURL)) {
            let candidates = candidateURLs
            guard !candidates.isEmpty else {
                extractedPalette = .defaultDark
                return
            }

            if let cached = ArtworkCacheStore.shared.cachedFlowingPalette(from: candidates) {
                extractedPalette = cached
                return
            }

            let palette = await ArtworkCacheStore.shared.flowingPalette(from: candidates, maxPixelSize: 320)
            guard !Task.isCancelled else { return }
            extractedPalette = palette ?? .defaultDark
        }
    }
}

private struct ImmersiveSpeakerLabel: View {
    let speakerName: String
    let speakerIPAddress: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingIPAddress = false

    private var displayedText: String {
        if isShowingIPAddress, let speakerIPAddress, !speakerIPAddress.isEmpty {
            return speakerIPAddress
        }
        return speakerName
    }

    var body: some View {
        Button {
            guard let speakerIPAddress, !speakerIPAddress.isEmpty else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.1)) {
                isShowingIPAddress.toggle()
            }
        } label: {
            Label(displayedText, systemImage: "hifispeaker")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct ImmersiveVolumeSliderRow: View {
    @Binding var volume: Double
    let isMuted: Bool
    let onToggleMute: () -> Void
    let onEditingChanged: (Bool) -> Void

    private var rowSpacing: CGFloat {
        #if os(macOS)
        12
        #else
        8
        #endif
    }

    private var iconContainerSize: CGFloat {
        #if os(macOS)
        28
        #else
        40
        #endif
    }

    private var iconSymbolSize: CGFloat {
        #if os(macOS)
        14
        #else
        16
        #endif
    }

    var body: some View {
        HStack(spacing: rowSpacing) {
            Button {
                onToggleMute()
            } label: {
                let showsMutedIcon = isMuted || volume <= 0
                Label(isMuted ? String(localized: "取消静音") : String(localized: "静音"), systemImage: showsMutedIcon ? "speaker.slash.fill" : "speaker.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: iconSymbolSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp), options: .speed(2.0)))
                    .animation(.default, value: showsMutedIcon)
                    .frame(width: iconContainerSize, height: iconContainerSize)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .help(isMuted ? String(localized: "静音：开（⌥⌘↓）") : String(localized: "静音：关（⌥⌘↓）"))
            #endif

            Slider(value: $volume, in: 0...100) { editing in
                onEditingChanged(editing)
            }
            .sliderThumbVisibility(.hidden)
            .tint(.white)
            .accessibilityLabel("音量")
            .accessibilityValue(Int(volume.rounded()).formatted(.percent))

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: iconSymbolSize, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: iconContainerSize, height: iconContainerSize)
        }
    }
}

#if DEBUG
@MainActor
private func makePreviewPlayerStore() -> PlayerStore {
    let previewArtworkURL = Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg")
    let speaker = SonosSpeaker(
        id: "uuid:preview-speaker",
        name: "客厅 Sonos",
        host: "192.168.1.20"
    )
    let store = PlayerStore()
    store.speakers = [speaker]
    store.selectedSpeakerID = speaker.id
    store.playbackState = .playing
    store.playMode = .sequential
    store.volume = 42
    store.nowPlaying = NowPlayingTrack(
        trackNumber: 2,
        title: "夜晚城市漫步",
        artist: "苏晚晴",
        album: "霓虹信件",
        artworkURL: previewArtworkURL,
        durationSeconds: 228,
        resourceURI: "x-sonos-http:SONG%3A20260002.mp3?sid=165&flags=8232&sn=1"
    )
    store.queue = [
        QueueTrack(
            id: "1",
            position: 1,
            title: "晴天微风",
            artist: "林屿",
            album: "夏末来信",
            artworkURL: nil,
            durationSeconds: 214,
            resourceURI: "x-sonos-http:SONG%3A20260001.mp3?sid=165&flags=8232&sn=1"
        ),
        QueueTrack(
            id: "2",
            position: 2,
            title: "夜晚城市漫步",
            artist: "苏晚晴",
            album: "霓虹信件",
            artworkURL: previewArtworkURL,
            durationSeconds: 228,
            resourceURI: "x-sonos-http:SONG%3A20260002.mp3?sid=165&flags=8232&sn=1"
        ),
        QueueTrack(
            id: "3",
            position: 3,
            title: "海风与吉他",
            artist: "陈默",
            album: "海岸线",
            artworkURL: nil,
            durationSeconds: 196,
            resourceURI: "x-sonos-http:SONG%3A20260003.mp3?sid=165&flags=8232&sn=1"
        )
    ]
    store.queueTotalCount = store.queue.count
    store.configurePreviewPlayback(
        elapsedSeconds: 87,
        lyricsDocument: LyricsDocument(
            lines: [
                LyricLine(id: 0, time: 72, text: "City lights drift softly in the rain", translation: "城市灯光在雨中轻轻流淌"),
                LyricLine(id: 1, time: 80, text: "Walking slow down avenues of neon", translation: "沿着霓虹大道缓缓漫步"),
                LyricLine(id: 2, time: 86, text: "Every echo carries back your name", translation: "每一道回声都唤回你的名字"),
                LyricLine(id: 3, time: 94, text: "Midnight hums a quiet melody", translation: "午夜哼着一首安静的旋律"),
                LyricLine(id: 4, time: 102, text: "Until the skyline fades to morning blue", translation: "直到天际线渐变成清晨的蓝")
            ],
            isSynced: true,
            source: "网易云音乐"
        )
    )
    return store
}

@MainActor
private func makePreviewNetEaseStore() -> NetEaseMusicStore {
    let previewArtworkURL = Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg")
    let mockWebAccount = NetEaseWebCredentials(
        userID: "preview-user-001",
        nickname: "一稿过大师团团",
        avatarURL: previewArtworkURL,
        cookie: "preview-cookie",
        musicU: "preview-music-u",
        updatedAt: Date()
    )
    let mockPlaylists = [
        NetEaseWebPlaylist(id: "preview-pl-1", name: "深夜单曲循环", trackCount: 28, isLikedSongs: false),
        NetEaseWebPlaylist(id: "preview-pl-2", name: "周末公路歌单", trackCount: 42, isLikedSongs: false)
    ]
    let netEaseStore = NetEaseMusicStore(
        webAccountStore: .preview(
            account: mockWebAccount,
            createdPlaylists: mockPlaylists
        )
    )
    netEaseStore.isAuthorized = true
    return netEaseStore
}

private struct NowPlayingPreviewContainer: View {
    @State private var store = makePreviewPlayerStore()
    @State private var netEaseStore = makePreviewNetEaseStore()
    @State private var toastStore = ToastStore()
    #if os(macOS)
    @State private var activePanel: NowPlayingView.RightPanel = .lyrics
    @AppStorage(AppStorageKey.showLyricsTranslation) private var showLyricsTranslation = true
    #else
    @State private var activePanel: NowPlayingView.RightPanel = .none
    #endif

    var body: some View {
        NowPlayingView(
            store: store,
            netEaseStore: netEaseStore,
            activePanel: $activePanel,
            onDismiss: {}
        )
        .environment(toastStore)
        #if os(macOS)
        .overlay(alignment: .top) {
            MacNowPlayingTopBar(
                activePanel: activePanel,
                hasLyricsTranslation: store.lyricsState.hasTranslations,
                showLyricsTranslation: $showLyricsTranslation,
                leadingSafeInset: 24,
                enablesWindowDrag: false,
                onClose: {},
                onTogglePanel: { panel in
                    withAnimation(NowPlayingView.panelTransitionAnimation(reduceMotion: false)) {
                        activePanel = activePanel == panel ? .none : panel
                    }
                }
            )
        }
        .frame(width: 1280, height: 820)
        #endif
    }
}

#Preview("正在播放") {
    NowPlayingPreviewContainer()
}
#endif
