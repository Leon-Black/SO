import Foundation
import Observation

@MainActor
@Observable
final class PlayerStore {
    var speakers: [SonosSpeaker] = []
    var selectedSpeakerID: String?
    var playbackState: PlaybackState = .unknown
    var playMode: PlayMode = .sequential
    var nowPlaying: NowPlayingTrack = .empty
    var queue: [QueueTrack] = []
    var queueTotalCount: Int = 0
    var favorites: [SonosFavorite] = []
    var volume: Double = 0
    var isMuted = false
    var speakerSettingsSpeakerID: String?
    var isLoadingSpeakerSettings = false
    var speakerSettingsError: String?
    var bass: Double = 0
    var treble: Double = 0
    var loudness = true
    var ledEnabled = true
    var buttonLockEnabled = false
    var crossfadeEnabled = false
    var availableTransportActions: Set<String>?
    var isScanning = false
    var statusMessage: String?
    @ObservationIgnored var onOperationError: ((String) -> Void)?
    var lyricsState: LyricsLoadState = .idle

    private let cacheStore = SpeakerCacheStore()
    private let discoveryService = SonosDiscoveryService()
    private let controller = SonosSpeakerController()

    private var startupTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var volumeDebounceTask: Task<Void, Never>?
    private var bassDebounceTask: Task<Void, Never>?
    private var trebleDebounceTask: Task<Void, Never>?
    private var bassRequestGeneration: UInt64 = 0
    private var trebleRequestGeneration: UInt64 = 0
    private var loudnessRequestGeneration: UInt64 = 0
    private var ledRequestGeneration: UInt64 = 0
    private var buttonLockRequestGeneration: UInt64 = 0
    private var crossfadeRequestGeneration: UInt64 = 0
    private var speakerSettingsLoadGeneration: UInt64 = 0
    private var lyricsTask: Task<Void, Never>?
    private var anchorCalibrationTask: Task<Void, Never>?
    private var queuePaginationTask: Task<Void, Never>?
    private var queueRefreshGeneration: UInt64 = 0
    private var progressSeekGeneration: UInt64 = 0
    private var volumeRequestGeneration: UInt64 = 0
    private var isDraggingVolumeSlider = false
    private var lastAutoRescanDate: Date?
    private var autoRescanBackoffSeconds: TimeInterval = 30
    private var isRefreshingQueueOnly = false
    private var lastMismatchSyncKey: String?
    private var isAdjustingVolume = false
    private var isUpdatingMute = false
    private var muteRequestGeneration: UInt64 = 0
    private var isSeekingProgress = false
    private var isUpdatingPlayMode = false
    private var playbackAnchorElapsed: Double = 0
    private var playbackAnchorDate: Date = .now
    private var currentLyricsTrackIdentity: String?
    private var trackFallbackArtworksByTitleAndArtist: [String: URL] = [:]
    private var trackFallbackArtworksByTitle: [String: URL] = [:]
    private let maxFallbackArtworkEntries = 400

    var nowPlayingFallbackArtworkURL: URL? {
        if let mapped = fallbackArtworkURL(title: nowPlaying.title, artist: nowPlaying.artist),
           mapped != nowPlaying.artworkURL {
            return mapped
        }
        let normalizedTitle = Self.normalizedArtworkKey(nowPlaying.title)
        if nowPlaying.trackNumber > 0,
           !normalizedTitle.isEmpty,
           let matchedByPosition = queue.first(where: { $0.position == nowPlaying.trackNumber }),
           Self.normalizedArtworkKey(matchedByPosition.title) == normalizedTitle,
           let queueArtwork = matchedByPosition.artworkURL,
           queueArtwork != nowPlaying.artworkURL {
            return queueArtwork
        }
        if !normalizedTitle.isEmpty,
           let matchedByTitle = queue.first(where: {
               Self.normalizedArtworkKey($0.title) == normalizedTitle && $0.artworkURL != nil
           }),
           let queueArtwork = matchedByTitle.artworkURL,
           queueArtwork != nowPlaying.artworkURL {
            return queueArtwork
        }
        return nil
    }

    func fallbackArtworkURL(title: String, artist: String = "") -> URL? {
        let normalizedTitle = Self.normalizedArtworkKey(title)
        guard !normalizedTitle.isEmpty else { return nil }

        let normalizedArtist = Self.normalizedArtworkKey(artist)
        if !normalizedArtist.isEmpty,
           let exact = trackFallbackArtworksByTitleAndArtist[Self.compositeArtworkKey(title: normalizedTitle, artist: normalizedArtist)] {
            return exact
        }
        return trackFallbackArtworksByTitle[normalizedTitle]
    }

    func fallbackArtworkURL(for track: QueueTrack) -> URL? {
        if let mapped = fallbackArtworkURL(title: track.title, artist: track.artist),
           mapped != track.artworkURL {
            return mapped
        }
        let normalizedTrackTitle = Self.normalizedArtworkKey(track.title)
        if track.position == nowPlaying.trackNumber,
           !normalizedTrackTitle.isEmpty,
           normalizedTrackTitle == Self.normalizedArtworkKey(nowPlaying.title),
           let nowPlayingArtwork = nowPlaying.artworkURL,
           nowPlayingArtwork != track.artworkURL {
            return nowPlayingArtwork
        }
        return nil
    }

    var selectedSpeaker: SonosSpeaker? {
        guard let selectedSpeakerID else { return nil }
        return speakers.first { $0.id == selectedSpeakerID }
    }

    var canControlPlayback: Bool {
        selectedSpeaker != nil && playbackState != .transitioning
    }

    var canTogglePlayPause: Bool {
        canControlPlayback && nowPlaying.hasPlayableTrack
    }

    var canSkipToPreviousTrack: Bool {
        guard canControlPlayback, nowPlaying.hasPlayableTrack else { return false }
        if let availableTransportActions {
            return availableTransportActions.contains("PREVIOUS")
        }
        let totalTracks = max(queueTotalCount, queue.count)
        guard totalTracks > 0, nowPlaying.trackNumber > 0 else { return false }
        if playMode.repeatMode == .all {
            return totalTracks > 1
        }
        return nowPlaying.trackNumber > 1
    }

    var canSkipToNextTrack: Bool {
        guard canControlPlayback, nowPlaying.hasPlayableTrack else { return false }
        if let availableTransportActions {
            return availableTransportActions.contains("NEXT")
        }
        let totalTracks = max(queueTotalCount, queue.count)
        guard totalTracks > 0, nowPlaying.trackNumber > 0 else { return false }
        if playMode.repeatMode == .all {
            return totalTracks > 1
        }
        return nowPlaying.trackNumber < totalTracks
    }

    var canSeekPlayback: Bool {
        selectedSpeaker != nil && nowPlaying.hasPlayableTrack && nowPlaying.durationSeconds > 0
    }

    func start() {
        let cachedSpeakers = cacheStore.loadSpeakers()
        if !cachedSpeakers.isEmpty {
            speakers = cachedSpeakers
            let cachedSelectedID = cacheStore.loadSelectedSpeakerID()
            selectedSpeakerID = cachedSpeakers.first { $0.id == cachedSelectedID }?.id
                ?? cachedSpeakers.first?.id
        }

        startupTask?.cancel()
        startupTask = Task {
            var initialSpeakerRefreshed: (id: String, host: String)?
            if let initialSpeaker = selectedSpeaker {
                await refreshCurrentSpeaker(includeQueue: true)
                if statusMessage == nil, selectedSpeaker?.id == initialSpeaker.id {
                    initialSpeakerRefreshed = (initialSpeaker.id, initialSpeaker.host)
                }
            }
            guard !Task.isCancelled else { return }
            await scanSpeakers(skipRefreshIfMatching: initialSpeakerRefreshed)
            guard !Task.isCancelled else { return }
            startPolling()
        }
    }

    func stop() {
        startupTask?.cancel()
        startupTask = nil
        pollingTask?.cancel()
        pollingTask = nil
        volumeDebounceTask?.cancel()
        volumeDebounceTask = nil
        bassDebounceTask?.cancel()
        bassDebounceTask = nil
        trebleDebounceTask?.cancel()
        trebleDebounceTask = nil
        lyricsTask?.cancel()
        lyricsTask = nil
        anchorCalibrationTask?.cancel()
        anchorCalibrationTask = nil
        cancelQueuePagination()
    }

    func selectSpeaker(_ speaker: SonosSpeaker) {
        selectedSpeakerID = speaker.id
        cacheStore.saveSelectedSpeakerID(speaker.id)
        statusMessage = nil
        cancelQueuePagination()
        queue = []
        queueTotalCount = 0
        availableTransportActions = nil
        lastMismatchSyncKey = nil
        Task {
            await refreshCurrentSpeaker(includeQueue: true)
        }
    }

    func scanSpeakers(skipRefreshIfMatching refreshedSpeaker: (id: String, host: String)? = nil) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let discovered = await discoveryService.discoverSpeakers()
        if !discovered.isEmpty {
            speakers = discovered
            cacheStore.saveSpeakers(discovered)

            if let currentID = selectedSpeakerID,
               discovered.contains(where: { $0.id == currentID }) {
                selectedSpeakerID = currentID
            } else {
                selectedSpeakerID = discovered.first?.id
            }
            cacheStore.saveSelectedSpeakerID(selectedSpeakerID)
            statusMessage = nil
            if let refreshedSpeaker,
               let current = selectedSpeaker,
               current.id == refreshedSpeaker.id,
               current.host == refreshedSpeaker.host {
                return
            }
            await refreshCurrentSpeaker(includeQueue: true)
        } else if speakers.isEmpty {
            statusMessage = String(localized: "未在当前局域网发现 Sonos 音箱，请确认设备与本机在同一无线网内。")
        }
    }

    func refreshCurrentSpeaker(includeQueue: Bool) async {
        guard let speaker = selectedSpeaker else { return }
        let expectedQueueGeneration: UInt64?
        if includeQueue {
            expectedQueueGeneration = beginNewQueueRefreshGeneration()
        } else {
            expectedQueueGeneration = nil
        }

        do {
            let snapshot = try await controller.fetchSnapshot(for: speaker, includeQueue: includeQueue)
            guard selectedSpeaker?.id == speaker.id else { return }
            let previousIdentity = nowPlaying.lyricsIdentity
            let wasPlaying = playbackState.isPlaying
            let previousShuffleEnabled = playMode.isShuffleEnabled
            if playbackState != snapshot.playbackState {
                playbackState = snapshot.playbackState
            }
            if let actions = snapshot.availableTransportActions,
               availableTransportActions != actions {
                availableTransportActions = actions
            }
            let shuffleToggledExternally: Bool
            if !isUpdatingPlayMode {
                shuffleToggledExternally = previousShuffleEnabled != snapshot.playMode.isShuffleEnabled
                if playMode != snapshot.playMode {
                    playMode = snapshot.playMode
                }
            } else {
                shuffleToggledExternally = false
            }
            if !isSeekingProgress {
                if nowPlaying != snapshot.nowPlaying {
                    nowPlaying = snapshot.nowPlaying
                }
                let trackChanged = previousIdentity != snapshot.nowPlaying.lyricsIdentity
                let stateChanged = wasPlaying != snapshot.playbackState.isPlaying
                syncPlaybackAnchor(
                    elapsed: snapshot.elapsedSeconds,
                    isPlaying: snapshot.playbackState.isPlaying,
                    force: trackChanged || stateChanged,
                    fromSpeakerIntegerReport: true
                )
                refreshLyricsIfNeeded()
            }
            if !isAdjustingVolume {
                let newVolume = Double(snapshot.volume)
                if volume != newVolume {
                    volume = newVolume
                }
            }
            if !isUpdatingMute, isMuted != snapshot.isMuted {
                isMuted = snapshot.isMuted
            }
            if includeQueue,
               let queuePage = snapshot.queuePage,
               let expectedQueueGeneration,
               expectedQueueGeneration == queueRefreshGeneration {
                lastMismatchSyncKey = nil
                applyInitialQueuePage(queuePage, for: speaker, generation: expectedQueueGeneration)
                await refreshFavorites(for: speaker)
            } else if !includeQueue {
                if shuffleToggledExternally {
                    lastMismatchSyncKey = nil
                    Task { [weak self] in
                        await self?.refreshQueue()
                    }
                } else {
                    syncQueueIfMismatchedWithNowPlaying(for: speaker)
                }
            }
            statusMessage = nil
            lastAutoRescanDate = nil
            autoRescanBackoffSeconds = 30
        } catch {
            guard !error.isCancellation, !Task.isCancelled else { return }
            statusMessage = String(localized: "无法连接「\(speaker.name)」，正在尝试通过局域网重新获取地址…")
            let now = Date()
            let canAutoRescan: Bool
            if let lastAutoRescanDate {
                canAutoRescan = now.timeIntervalSince(lastAutoRescanDate) >= autoRescanBackoffSeconds
            } else {
                canAutoRescan = true
            }
            if !isScanning && canAutoRescan {
                lastAutoRescanDate = now
                autoRescanBackoffSeconds = min(autoRescanBackoffSeconds * 2, 60)
                await scanSpeakers()
            }
        }
    }

    /// 轻量刷新当前音箱的播放队列（首屏 100 首 + 后台自动分批补齐），不阻塞主状态轮询与收藏夹。
    func refreshQueue() async {
        guard !ProcessInfo.processInfo.isRunningForXcodePreviews else { return }
        guard let speaker = selectedSpeaker, !isRefreshingQueueOnly else { return }
        isRefreshingQueueOnly = true
        let generation = beginNewQueueRefreshGeneration()
        defer { isRefreshingQueueOnly = false }

        do {
            let firstPage = try await controller.fetchQueuePage(for: speaker, startingIndex: 0, limit: 100)
            guard selectedSpeaker?.id == speaker.id, generation == queueRefreshGeneration else { return }
            applyInitialQueuePage(firstPage, for: speaker, generation: generation)
        } catch {
            // 静默刷新失败时不覆盖主播放状态提示，待下次交互或轮询再试。
        }
    }

    private func beginNewQueueRefreshGeneration() -> UInt64 {
        queuePaginationTask?.cancel()
        queuePaginationTask = nil
        queueRefreshGeneration &+= 1
        return queueRefreshGeneration
    }

    private func cancelQueuePagination() {
        queuePaginationTask?.cancel()
        queuePaginationTask = nil
        queueRefreshGeneration &+= 1
    }

    private func applyInitialQueuePage(
        _ firstPage: SonosQueuePage,
        for speaker: SonosSpeaker,
        generation: UInt64
    ) {
        queue = firstPage.tracks
        queueTotalCount = firstPage.totalCount

        guard firstPage.hasMore else { return }

        let targetSpeakerID = speaker.id
        var nextIndex = firstPage.nextStartingIndex
        let batchSize = 200

        queuePaginationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.queueRefreshGeneration == generation {
                    self.queuePaginationTask = nil
                }
            }

            while !Task.isCancelled {
                guard self.selectedSpeaker?.id == targetSpeakerID,
                      self.queueRefreshGeneration == generation else {
                    return
                }

                guard let page = try? await self.controller.fetchQueuePage(
                    for: speaker,
                    startingIndex: nextIndex,
                    limit: batchSize
                ) else {
                    return
                }

                guard !Task.isCancelled,
                      self.selectedSpeaker?.id == targetSpeakerID,
                      self.queueRefreshGeneration == generation else {
                    return
                }

                if !page.tracks.isEmpty {
                    self.queue.append(contentsOf: page.tracks)
                }
                self.queueTotalCount = max(page.totalCount, self.queue.count)

                guard page.hasMore else { return }
                nextIndex = page.nextStartingIndex
            }
        }
    }

    private func syncQueueIfMismatchedWithNowPlaying(for speaker: SonosSpeaker) {
        guard nowPlaying.hasPlayableTrack,
              nowPlaying.trackNumber > 0,
              queuePaginationTask == nil,
              !isRefreshingQueueOnly else {
            return
        }

        let normalizedNowPlayingTitle = Self.normalizedArtworkKey(nowPlaying.title)
        guard !normalizedNowPlayingTitle.isEmpty else { return }

        let isMismatched: Bool
        if let matched = queue.first(where: { $0.position == nowPlaying.trackNumber }) {
            isMismatched = Self.normalizedArtworkKey(matched.title) != normalizedNowPlayingTitle
        } else {
            isMismatched = !queue.isEmpty || nowPlaying.trackNumber > queue.count
        }

        guard isMismatched else {
            lastMismatchSyncKey = nil
            return
        }

        let mismatchKey = "\(speaker.id)|\(nowPlaying.trackNumber)|\(nowPlaying.lyricsIdentity)"
        guard lastMismatchSyncKey != mismatchKey else { return }
        lastMismatchSyncKey = mismatchKey

        Task { [weak self] in
            await self?.refreshQueue()
        }
    }

    func togglePlayPause() {
        guard canTogglePlayPause, let speaker = selectedSpeaker else { return }
        let shouldPause = playbackState.isPlaying
        let currentEstimate = estimatedElapsedSeconds(at: .now)
        playbackState = shouldPause ? .paused : .playing
        syncPlaybackAnchor(elapsed: currentEstimate, isPlaying: !shouldPause, force: true)

        Task {
            do {
                if shouldPause {
                    try await controller.pause(on: speaker)
                } else {
                    try await controller.play(on: speaker)
                }
                await refreshCurrentSpeaker(includeQueue: false)
                if !shouldPause, playbackState.isPlaying {
                    startPlaybackAnchorCalibration(initialSecond: nil)
                }
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(error.localizedDescription)
                await refreshCurrentSpeaker(includeQueue: false)
            }
        }
    }

    func nextTrack() {
        guard canSkipToNextTrack, let speaker = selectedSpeaker else { return }
        Task {
            do {
                try await controller.nextTrack(on: speaker)
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(error.localizedDescription)
            }
        }
    }

    func previousTrack() {
        guard canSkipToPreviousTrack, let speaker = selectedSpeaker else { return }
        Task {
            do {
                try await controller.previousTrack(on: speaker)
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(error.localizedDescription)
            }
        }
    }

    func setPlayMode(_ mode: PlayMode) {
        guard let speaker = selectedSpeaker, mode != playMode else { return }
        let previousMode = playMode
        let shuffleChanged = previousMode.isShuffleEnabled != mode.isShuffleEnabled
        playMode = mode
        isUpdatingPlayMode = true

        Task {
            do {
                try await controller.setPlayMode(mode, on: speaker)
                isUpdatingPlayMode = false
                await refreshCurrentSpeaker(includeQueue: shuffleChanged)
            } catch {
                playMode = previousMode
                isUpdatingPlayMode = false
                guard !error.isCancellation else { return }
                reportOperationError(String(localized: "切换播放模式失败：\(error.localizedDescription)"))
            }
        }
    }

    func toggleShuffle() {
        setPlayMode(playMode.togglingShuffle())
    }

    func cycleRepeatMode() {
        setPlayMode(playMode.cyclingRepeatMode())
    }

    func toggleMute() {
        guard let speaker = selectedSpeaker else { return }
        let previousMuted = isMuted
        let targetMuted = !previousMuted
        isMuted = targetMuted
        isUpdatingMute = true
        muteRequestGeneration &+= 1
        let generation = muteRequestGeneration
        Task {
            do {
                try await controller.setMute(targetMuted, on: speaker)
            } catch {
                if muteRequestGeneration == generation {
                    isMuted = previousMuted
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
            if muteRequestGeneration == generation {
                isUpdatingMute = false
            }
        }
    }

    func adjustVolume(by delta: Double) {
        let clamped = min(max(volume + delta, 0), 100)
        isAdjustingVolume = true
        updateVolume(clamped)
    }

    private func unmuteIfNeeded(on speaker: SonosSpeaker) {
        guard isMuted else { return }
        isMuted = false
        isUpdatingMute = true
        muteRequestGeneration &+= 1
        let generation = muteRequestGeneration
        Task {
            do {
                try await controller.setMute(false, on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
            if muteRequestGeneration == generation {
                isUpdatingMute = false
            }
        }
    }

    private func reportOperationError(_ message: String) {
        statusMessage = message
        onOperationError?(message)
    }

    func registerFallbackArtwork(
        title: String,
        artist: String = "",
        artworkURL: URL?,
        overwrite: Bool = true
    ) {
        registerFallbackArtworks(
            [(title: title, artist: artist, artworkURL: artworkURL)],
            overwrite: overwrite
        )
    }

    func registerFallbackArtworks(
        _ entries: [(title: String, artist: String, artworkURL: URL?)],
        overwrite: Bool = true
    ) {
        let validEntries = entries.compactMap { entry -> (titleKey: String, artistKey: String, url: URL)? in
            guard let url = entry.artworkURL else { return nil }
            let titleKey = Self.normalizedArtworkKey(entry.title)
            guard !titleKey.isEmpty else { return nil }
            return (titleKey, Self.normalizedArtworkKey(entry.artist), url)
        }
        guard !validEntries.isEmpty else { return }

        let pendingEntries = validEntries.filter { entry in
            let needsTitleUpdate = overwrite
                ? trackFallbackArtworksByTitle[entry.titleKey] != entry.url
                : trackFallbackArtworksByTitle[entry.titleKey] == nil
            let needsCompositeUpdate: Bool
            if !entry.artistKey.isEmpty {
                let compositeKey = Self.compositeArtworkKey(title: entry.titleKey, artist: entry.artistKey)
                needsCompositeUpdate = overwrite
                    ? trackFallbackArtworksByTitleAndArtist[compositeKey] != entry.url
                    : trackFallbackArtworksByTitleAndArtist[compositeKey] == nil
            } else {
                needsCompositeUpdate = false
            }
            return needsTitleUpdate || needsCompositeUpdate
        }
        guard !pendingEntries.isEmpty else { return }

        var updatedByTitle = trackFallbackArtworksByTitle
        var updatedByComposite = trackFallbackArtworksByTitleAndArtist

        if updatedByTitle.count + pendingEntries.count > maxFallbackArtworkEntries {
            updatedByTitle.removeAll(keepingCapacity: true)
            updatedByComposite.removeAll(keepingCapacity: true)
        }

        for entry in pendingEntries {
            if overwrite || updatedByTitle[entry.titleKey] == nil {
                updatedByTitle[entry.titleKey] = entry.url
            }
            if !entry.artistKey.isEmpty {
                let compositeKey = Self.compositeArtworkKey(title: entry.titleKey, artist: entry.artistKey)
                if overwrite || updatedByComposite[compositeKey] == nil {
                    updatedByComposite[compositeKey] = entry.url
                }
            }
        }

        trackFallbackArtworksByTitle = updatedByTitle
        trackFallbackArtworksByTitleAndArtist = updatedByComposite
    }

    private static func normalizedArtworkKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func compositeArtworkKey(title: String, artist: String) -> String {
        "\(title)\u{1F}\(artist)"
    }

    func playQueueTrack(_ track: QueueTrack) {
        guard let speaker = selectedSpeaker else { return }
        registerFallbackArtwork(
            title: track.title,
            artist: track.artist,
            artworkURL: track.artworkURL,
            overwrite: false
        )
        Task {
            do {
                try await controller.selectQueueTrack(at: track.position, on: speaker)
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(error.localizedDescription)
            }
        }
    }

    func clearQueue() {
        guard let speaker = selectedSpeaker, !queue.isEmpty || queueTotalCount > 0 else { return }
        cancelQueuePagination()
        lastMismatchSyncKey = nil
        queue = []
        queueTotalCount = 0

        Task {
            do {
                try await controller.clearQueue(on: speaker)
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(String(localized: "清除播放队列失败：\(error.localizedDescription)"))
                await refreshCurrentSpeaker(includeQueue: true)
            }
        }
    }

    func moveQueueTracks(from source: IndexSet, to destination: Int) {
        guard let speaker = selectedSpeaker,
              !source.isEmpty,
              let firstIndex = source.min(),
              let lastIndex = source.max(),
              firstIndex >= 0,
              lastIndex < queue.count,
              destination >= 0,
              destination <= queue.count else {
            return
        }

        let isContiguous = lastIndex - firstIndex + 1 == source.count
        guard isContiguous else { return }

        if destination >= firstIndex && destination <= lastIndex + 1 {
            return
        }

        cancelQueuePagination()

        let startingPosition = queue[firstIndex].position
        let trackCount = source.count
        let insertBeforePosition: Int = if destination < queue.count {
            queue[destination].position
        } else {
            (queue.last?.position ?? queue.count) + 1
        }

        let currentTrackID = nowPlaying.trackNumber > 0
            ? queue.first(where: { $0.position == nowPlaying.trackNumber })?.id
            : nil

        var reordered = queue
        let movedItems = (firstIndex...lastIndex).map { reordered[$0] }
        reordered.removeSubrange(firstIndex...lastIndex)
        let adjustedInsertionIndex = destination > lastIndex ? destination - trackCount : destination
        reordered.insert(contentsOf: movedItems, at: min(max(adjustedInsertionIndex, 0), reordered.count))

        queue = reordered.enumerated().map { index, track in
            QueueTrack(
                id: track.id,
                position: index + 1,
                title: track.title,
                artist: track.artist,
                album: track.album,
                artworkURL: track.artworkURL,
                durationSeconds: track.durationSeconds,
                resourceURI: track.resourceURI
            )
        }

        if let currentTrackID,
           let updatedCurrent = queue.first(where: { $0.id == currentTrackID }),
           updatedCurrent.position != nowPlaying.trackNumber {
            updateNowPlayingTrackNumber(updatedCurrent.position)
        }

        lastMismatchSyncKey = nil

        Task {
            do {
                try await controller.reorderTracksInQueue(
                    startingIndex: startingPosition,
                    numberOfTracks: trackCount,
                    insertBefore: insertBeforePosition,
                    on: speaker
                )
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(String(localized: "调整播放队列顺序失败：\(error.localizedDescription)"))
                await refreshCurrentSpeaker(includeQueue: true)
            }
        }
    }

    func removeQueueTrack(_ track: QueueTrack) {
        guard let speaker = selectedSpeaker else { return }
        cancelQueuePagination()
        let removedPosition = track.position

        if let existingIndex = queue.firstIndex(where: { $0.id == track.id }) {
            var updated = queue
            updated.remove(at: existingIndex)
            queue = updated.enumerated().map { index, item in
                QueueTrack(
                    id: item.id,
                    position: index + 1,
                    title: item.title,
                    artist: item.artist,
                    album: item.album,
                    artworkURL: item.artworkURL,
                    durationSeconds: item.durationSeconds,
                    resourceURI: item.resourceURI
                )
            }
            queueTotalCount = max(queue.count, queueTotalCount - 1)
            if removedPosition > 0 && removedPosition < nowPlaying.trackNumber {
                updateNowPlayingTrackNumber(nowPlaying.trackNumber - 1)
            }
        }

        lastMismatchSyncKey = nil

        Task {
            do {
                try await controller.removeTrackFromQueue(at: removedPosition, on: speaker)
                await refreshCurrentSpeaker(includeQueue: true)
            } catch {
                guard !error.isCancellation else { return }
                reportOperationError(String(localized: "从播放队列移除失败：\(error.localizedDescription)"))
                await refreshCurrentSpeaker(includeQueue: true)
            }
        }
    }

    private func updateNowPlayingTrackNumber(_ newTrackNumber: Int) {
        nowPlaying = NowPlayingTrack(
            trackNumber: newTrackNumber,
            title: nowPlaying.title,
            artist: nowPlaying.artist,
            album: nowPlaying.album,
            artworkURL: nowPlaying.artworkURL,
            durationSeconds: nowPlaying.durationSeconds,
            resourceURI: nowPlaying.resourceURI
        )
    }

    private func refreshFavorites(for speaker: SonosSpeaker) async {
        do {
            favorites = try await controller.fetchFavorites(for: speaker)
        } catch {
            guard !error.isCancellation, !Task.isCancelled else { return }
            // 收藏夹读取失败时不覆盖主播放状态错误，仅在首次为空时提示。
            if favorites.isEmpty {
                statusMessage = String(localized: "无法读取收藏夹：\(error.localizedDescription)")
            }
        }
    }

    func beginVolumeAdjustment() {
        isDraggingVolumeSlider = true
        isAdjustingVolume = true
    }

    func updateVolume(_ newVolume: Double) {
        let clamped = min(max(newVolume, 0), 100)
        volume = clamped
        guard let speaker = selectedSpeaker else {
            if !isDraggingVolumeSlider {
                isAdjustingVolume = false
            }
            return
        }
        if clamped > 0 {
            unmuteIfNeeded(on: speaker)
        }
        volumeRequestGeneration &+= 1
        let generation = volumeRequestGeneration
        volumeDebounceTask?.cancel()
        volumeDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            do {
                try await controller.setVolume(Int(clamped.rounded()), on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
            if !isDraggingVolumeSlider && volumeRequestGeneration == generation {
                isAdjustingVolume = false
            }
        }
    }

    func endVolumeAdjustment() {
        isDraggingVolumeSlider = false
        guard let speaker = selectedSpeaker else {
            isAdjustingVolume = false
            return
        }
        let targetVolume = Int(volume.rounded())
        volumeRequestGeneration &+= 1
        let generation = volumeRequestGeneration
        volumeDebounceTask?.cancel()
        Task {
            do {
                try await controller.setVolume(targetVolume, on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
            if !isDraggingVolumeSlider && volumeRequestGeneration == generation {
                isAdjustingVolume = false
            }
        }
    }

    func beginProgressSeek() {
        progressSeekGeneration &+= 1
        isSeekingProgress = true
    }

    func cancelProgressSeek() {
        progressSeekGeneration &+= 1
        isSeekingProgress = false
    }

    func commitProgressSeek(to seconds: Double) {
        progressSeekGeneration &+= 1
        let generation = progressSeekGeneration
        guard let speaker = selectedSpeaker else {
            isSeekingProgress = false
            return
        }
        syncPlaybackAnchor(elapsed: seconds, isPlaying: playbackState.isPlaying, force: true)
        Task {
            do {
                try await controller.seek(to: seconds, on: speaker)
                if progressSeekGeneration == generation {
                    isSeekingProgress = false
                }
                await refreshCurrentSpeaker(includeQueue: false)
            } catch {
                if progressSeekGeneration == generation {
                    isSeekingProgress = false
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
            if progressSeekGeneration == generation, playbackState.isPlaying {
                startPlaybackAnchorCalibration(initialSecond: nil)
            }
        }
    }

    func seek(to seconds: Double) {
        beginProgressSeek()
        commitProgressSeek(to: seconds)
    }

    func seek(by delta: Double) {
        guard canSeekPlayback else { return }
        let target = clampElapsed(estimatedElapsedSeconds(at: .now) + delta)
        seek(to: target)
    }

    func estimatedElapsedSeconds(at date: Date) -> Double {
        guard playbackState.isPlaying, !isSeekingProgress else {
            return clampElapsed(playbackAnchorElapsed)
        }
        let delta = max(0, date.timeIntervalSince(playbackAnchorDate))
        return clampElapsed(playbackAnchorElapsed + delta)
    }

    func refreshLyricsIfNeeded(force: Bool = false) {
        guard nowPlaying.hasPlayableTrack else {
            lyricsTask?.cancel()
            lyricsTask = nil
            currentLyricsTrackIdentity = nil
            lyricsState = .idle
            return
        }

        let track = nowPlaying
        let identity = track.lyricsIdentity
        if !force, currentLyricsTrackIdentity == identity {
            return
        }

        lyricsTask?.cancel()
        currentLyricsTrackIdentity = identity
        lyricsState = .loading

        lyricsTask = Task { [weak self] in
            do {
                let document = try await LyricsService.shared.fetchLyrics(for: track)
                guard !Task.isCancelled, let self, self.currentLyricsTrackIdentity == identity else {
                    return
                }
                if let document {
                    self.lyricsState = .loaded(document)
                } else {
                    self.lyricsState = .empty
                }
            } catch {
                guard !error.isCancellation, !Task.isCancelled, let self, self.currentLyricsTrackIdentity == identity else {
                    return
                }
                self.lyricsState = .failed(String(localized: "歌词加载失败，请稍后重试"))
            }
        }
    }

    private func syncPlaybackAnchor(
        elapsed: Double,
        isPlaying: Bool,
        force: Bool,
        fromSpeakerIntegerReport: Bool = false
    ) {
        let clamped = clampElapsed(elapsed)
        if !isPlaying {
            anchorCalibrationTask?.cancel()
            anchorCalibrationTask = nil
            playbackAnchorElapsed = clamped
            playbackAnchorDate = .now
            return
        }

        if force {
            // 来自音箱的整秒上报存在 0~1 秒向下截断，先以 +0.45 秒粗对齐，随后通过整秒跳变边沿精准锁定
            let initialEstimate = fromSpeakerIntegerReport
                ? clampElapsed(clamped + 0.45)
                : clamped
            playbackAnchorElapsed = initialEstimate
            playbackAnchorDate = .now
            if fromSpeakerIntegerReport {
                startPlaybackAnchorCalibration(initialSecond: Int(clamped.rounded(.down)))
            }
            return
        }

        let currentEstimate = estimatedElapsedSeconds(at: .now)
        if abs(currentEstimate - clamped) >= 1.5 {
            playbackAnchorElapsed = fromSpeakerIntegerReport
                ? clampElapsed(clamped + 0.45)
                : clamped
            playbackAnchorDate = .now
            if fromSpeakerIntegerReport {
                startPlaybackAnchorCalibration(initialSecond: Int(clamped.rounded(.down)))
            }
        }
    }

    /// 整秒跳变边沿校准：
    /// 切歌、恢复播放或拖动进度条后，在约 1.4 秒内以 75ms 间隔轻量查询播放位置，
    /// 一旦捕捉到音箱汇报秒数从 N 跳变至 N + 1，即锁定该时刻为精确的 (N + 1).00 秒锚点，
    /// 将整秒截断误差从 0~1 秒压缩至 ±0.05 秒以内。
    private func startPlaybackAnchorCalibration(initialSecond: Int?) {
        guard let speaker = selectedSpeaker, playbackState.isPlaying else { return }
        let targetSpeakerID = speaker.id
        let targetTrackIdentity = nowPlaying.lyricsIdentity

        anchorCalibrationTask?.cancel()
        anchorCalibrationTask = Task { [weak self] in
            guard let self else { return }
            var baselineSecond = initialSecond

            for _ in 0..<18 {
                guard !Task.isCancelled else { return }
                guard self.selectedSpeaker?.id == targetSpeakerID,
                      self.nowPlaying.lyricsIdentity == targetTrackIdentity,
                      self.playbackState.isPlaying,
                      !self.isSeekingProgress else {
                    return
                }

                if let sample = try? await self.controller.fetchElapsedSeconds(for: speaker) {
                    guard !Task.isCancelled,
                          self.selectedSpeaker?.id == targetSpeakerID,
                          self.nowPlaying.lyricsIdentity == targetTrackIdentity,
                          self.playbackState.isPlaying,
                          !self.isSeekingProgress else {
                        return
                    }

                    let sampledSecond = Int(sample.elapsed.rounded(.down))
                    if let baseline = baselineSecond {
                        if sampledSecond == baseline + 1 {
                            self.playbackAnchorElapsed = self.clampElapsed(Double(sampledSecond))
                            self.playbackAnchorDate = sample.midpointDate
                            return
                        } else if sampledSecond != baseline {
                            baselineSecond = sampledSecond
                        }
                    } else {
                        baselineSecond = sampledSecond
                    }
                }

                try? await Task.sleep(for: .milliseconds(75))
            }
        }
    }

    private func clampElapsed(_ seconds: Double) -> Double {
        guard seconds.isFinite, seconds >= 0 else { return 0 }
        if nowPlaying.durationSeconds > 0 {
            return min(seconds, nowPlaying.durationSeconds)
        }
        return seconds
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                if selectedSpeaker != nil {
                    await refreshCurrentSpeaker(includeQueue: false)
                }
            }
        }
    }

    // MARK: - 音箱硬件与播放设置

    func loadSpeakerSettings(for targetSpeaker: SonosSpeaker? = nil) async {
        guard let speaker = targetSpeaker ?? selectedSpeaker else {
            speakerSettingsSpeakerID = nil
            speakerSettingsError = nil
            isLoadingSpeakerSettings = false
            return
        }

        speakerSettingsLoadGeneration &+= 1
        let generation = speakerSettingsLoadGeneration
        speakerSettingsSpeakerID = speaker.id
        isLoadingSpeakerSettings = true
        speakerSettingsError = nil

        do {
            let snapshot = try await controller.fetchSpeakerSettings(for: speaker)
            guard speakerSettingsLoadGeneration == generation else { return }
            bass = Double(snapshot.bass)
            treble = Double(snapshot.treble)
            loudness = snapshot.loudness
            ledEnabled = snapshot.ledEnabled
            buttonLockEnabled = snapshot.buttonLockEnabled
            crossfadeEnabled = snapshot.crossfadeEnabled
            isLoadingSpeakerSettings = false
        } catch {
            guard speakerSettingsLoadGeneration == generation else { return }
            isLoadingSpeakerSettings = false
            if !error.isCancellation {
                speakerSettingsError = error.localizedDescription
            }
        }
    }

    func updateBass(_ newValue: Double, for targetSpeaker: SonosSpeaker? = nil) {
        let clamped = min(max(newValue.rounded(), -10), 10)
        bass = clamped
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        bassRequestGeneration &+= 1
        let generation = bassRequestGeneration
        bassDebounceTask?.cancel()
        bassDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, bassRequestGeneration == generation else { return }
            do {
                try await controller.setBass(Int(clamped), on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func commitBass(_ newValue: Double, for targetSpeaker: SonosSpeaker? = nil) {
        let clamped = min(max(newValue.rounded(), -10), 10)
        bass = clamped
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        bassRequestGeneration &+= 1
        bassDebounceTask?.cancel()
        Task {
            do {
                try await controller.setBass(Int(clamped), on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func updateTreble(_ newValue: Double, for targetSpeaker: SonosSpeaker? = nil) {
        let clamped = min(max(newValue.rounded(), -10), 10)
        treble = clamped
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        trebleRequestGeneration &+= 1
        let generation = trebleRequestGeneration
        trebleDebounceTask?.cancel()
        trebleDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, trebleRequestGeneration == generation else { return }
            do {
                try await controller.setTreble(Int(clamped), on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func commitTreble(_ newValue: Double, for targetSpeaker: SonosSpeaker? = nil) {
        let clamped = min(max(newValue.rounded(), -10), 10)
        treble = clamped
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        trebleRequestGeneration &+= 1
        trebleDebounceTask?.cancel()
        Task {
            do {
                try await controller.setTreble(Int(clamped), on: speaker)
            } catch {
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func setLoudness(_ enabled: Bool, for targetSpeaker: SonosSpeaker? = nil) {
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        let previous = loudness
        loudness = enabled
        loudnessRequestGeneration &+= 1
        let generation = loudnessRequestGeneration
        Task {
            do {
                try await controller.setLoudness(enabled, on: speaker)
            } catch {
                if loudnessRequestGeneration == generation, speakerSettingsSpeakerID == speaker.id {
                    loudness = previous
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func resetEqualizer(for targetSpeaker: SonosSpeaker? = nil) {
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        let previousBass = bass
        let previousTreble = treble
        let previousLoudness = loudness
        bassDebounceTask?.cancel()
        trebleDebounceTask?.cancel()
        bassRequestGeneration &+= 1
        trebleRequestGeneration &+= 1
        loudnessRequestGeneration &+= 1
        let bassGen = bassRequestGeneration
        let trebleGen = trebleRequestGeneration
        let loudnessGen = loudnessRequestGeneration
        bass = 0
        treble = 0
        loudness = true
        Task {
            do {
                async let resetBass: Void = controller.setBass(0, on: speaker)
                async let resetTreble: Void = controller.setTreble(0, on: speaker)
                async let resetLoudness: Void = controller.setLoudness(true, on: speaker)
                _ = try await (resetBass, resetTreble, resetLoudness)
            } catch {
                if speakerSettingsSpeakerID == speaker.id {
                    if bassRequestGeneration == bassGen { bass = previousBass }
                    if trebleRequestGeneration == trebleGen { treble = previousTreble }
                    if loudnessRequestGeneration == loudnessGen { loudness = previousLoudness }
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func setLEDEnabled(_ enabled: Bool, for targetSpeaker: SonosSpeaker? = nil) {
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        let previous = ledEnabled
        ledEnabled = enabled
        ledRequestGeneration &+= 1
        let generation = ledRequestGeneration
        Task {
            do {
                try await controller.setLEDState(enabled, on: speaker)
            } catch {
                if ledRequestGeneration == generation, speakerSettingsSpeakerID == speaker.id {
                    ledEnabled = previous
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func setButtonLockEnabled(_ locked: Bool, for targetSpeaker: SonosSpeaker? = nil) {
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        let previous = buttonLockEnabled
        buttonLockEnabled = locked
        buttonLockRequestGeneration &+= 1
        let generation = buttonLockRequestGeneration
        Task {
            do {
                try await controller.setButtonLockState(locked, on: speaker)
            } catch {
                if buttonLockRequestGeneration == generation, speakerSettingsSpeakerID == speaker.id {
                    buttonLockEnabled = previous
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    func setCrossfadeEnabled(_ enabled: Bool, for targetSpeaker: SonosSpeaker? = nil) {
        guard let speaker = targetSpeaker ?? selectedSpeaker else { return }
        let previous = crossfadeEnabled
        crossfadeEnabled = enabled
        crossfadeRequestGeneration &+= 1
        let generation = crossfadeRequestGeneration
        Task {
            do {
                try await controller.setCrossfadeMode(enabled, on: speaker)
            } catch {
                if crossfadeRequestGeneration == generation, speakerSettingsSpeakerID == speaker.id {
                    crossfadeEnabled = previous
                }
                if !error.isCancellation {
                    reportOperationError(error.localizedDescription)
                }
            }
        }
    }

    #if DEBUG
    /// 仅供 Xcode 预览使用：设置播放进度锚点并锁定当前模拟歌词，避免视图出现时触发真实网络拉取。
    func configurePreviewPlayback(
        elapsedSeconds: Double,
        lyricsDocument: LyricsDocument? = nil
    ) {
        syncPlaybackAnchor(elapsed: elapsedSeconds, isPlaying: playbackState.isPlaying, force: true)
        if let lyricsDocument {
            currentLyricsTrackIdentity = nowPlaying.lyricsIdentity
            lyricsState = .loaded(lyricsDocument)
        }
    }
    #endif
}
