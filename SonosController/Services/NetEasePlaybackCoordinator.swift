import Foundation

/// 负责将网易云音乐条目与歌单推送至 Sonos 音箱播放或加入队列，并管理后台逐首追加任务的生命周期与请求代数。
@MainActor
final class NetEasePlaybackCoordinator {
    private let speakerController: SonosSpeakerController
    private var backgroundQueueAppendTask: Task<Void, Never>?
    private var playbackRequestGeneration: UInt64 = 0

    init(speakerController: SonosSpeakerController) {
        self.speakerController = speakerController
    }

    func cancelBackgroundQueueAppend() {
        backgroundQueueAppendTask?.cancel()
        backgroundQueueAppendTask = nil
    }

    func playItem(
        _ item: MusicServiceItem,
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker,
        resolveService: @escaping @MainActor () async throws -> MusicServiceDescriptor,
        resolvePlayableItem: @escaping @MainActor (MusicServiceItem, MusicServiceDescriptor) async throws -> MusicServiceItem,
        resolveContainerTracks: @escaping @MainActor (MusicServiceItem) async -> [MusicServiceItem],
        onQueueUpdated: (@MainActor () async -> Void)? = nil
    ) async -> Result<Bool, Error> {
        playbackRequestGeneration &+= 1
        let generation = playbackRequestGeneration
        cancelBackgroundQueueAppend()

        do {
            let service = try await resolveService()
            guard playbackRequestGeneration == generation else { return .success(false) }
            let targetItem = try await resolvePlayableItem(item, service)
            guard playbackRequestGeneration == generation else { return .success(false) }
            let account = speakerController.resolvePlaybackAccount(
                for: service,
                favorites: favorites
            )
            do {
                try await speakerController.playMusicServiceItem(
                    targetItem,
                    service: service,
                    account: account,
                    on: speaker
                )
            } catch let containerError where targetItem.isContainer && !targetItem.isProgrammedRadio && !Self.isTimeoutError(containerError) {
                let playableTracks = await resolveContainerTracks(targetItem)
                guard playbackRequestGeneration == generation else { return .success(false) }
                guard !playableTracks.isEmpty else { throw containerError }
                try await startPlaylistPlayback(
                    playableTracks,
                    service: service,
                    account: account,
                    on: speaker,
                    generation: generation,
                    onBackgroundAppendFinished: onQueueUpdated
                )
            }
            return .success(playbackRequestGeneration == generation)
        } catch where error.isCancellation {
            return .success(false)
        } catch {
            if playbackRequestGeneration == generation {
                return .failure(error)
            }
            return .success(false)
        }
    }

    func playItems(
        _ items: [MusicServiceItem],
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker,
        resolveService: @escaping @MainActor () async throws -> MusicServiceDescriptor,
        onQueueUpdated: (@MainActor () async -> Void)? = nil
    ) async -> Result<Bool, Error> {
        guard !items.isEmpty else { return .success(false) }
        playbackRequestGeneration &+= 1
        let generation = playbackRequestGeneration
        cancelBackgroundQueueAppend()

        do {
            let service = try await resolveService()
            guard playbackRequestGeneration == generation else { return .success(false) }
            let account = speakerController.resolvePlaybackAccount(
                for: service,
                favorites: favorites
            )
            try await startPlaylistPlayback(
                items,
                service: service,
                account: account,
                on: speaker,
                generation: generation,
                onBackgroundAppendFinished: onQueueUpdated
            )
            return .success(playbackRequestGeneration == generation)
        } catch where error.isCancellation {
            return .success(false)
        } catch {
            if playbackRequestGeneration == generation {
                return .failure(error)
            }
            return .success(false)
        }
    }

    func enqueueItem(
        _ item: MusicServiceItem,
        favorites: [SonosFavorite],
        asNext: Bool,
        currentTrackNumber: Int,
        queueTotalCount: Int,
        isShuffleEnabled: Bool,
        on speaker: SonosSpeaker,
        resolveService: @escaping @MainActor () async throws -> MusicServiceDescriptor,
        resolvePlayableItem: @escaping @MainActor (MusicServiceItem, MusicServiceDescriptor) async throws -> MusicServiceItem,
        resolveContainerTracks: @escaping @MainActor (MusicServiceItem) async -> [MusicServiceItem]
    ) async -> Result<Bool, Error> {
        guard item.supportsQueueInsertion else { return .success(false) }
        do {
            let service = try await resolveService()
            let targetItem = try await resolvePlayableItem(item, service)
            let account = speakerController.resolvePlaybackAccount(
                for: service,
                favorites: favorites
            )
            do {
                try await speakerController.enqueueMusicServiceItem(
                    targetItem,
                    service: service,
                    account: account,
                    asNext: asNext,
                    fallbackTrackNumber: currentTrackNumber,
                    fallbackQueueCount: queueTotalCount,
                    fallbackIsShuffleEnabled: isShuffleEnabled,
                    on: speaker
                )
            } catch let containerError where targetItem.isContainer && !asNext && !Self.isTimeoutError(containerError) {
                let playableTracks = await resolveContainerTracks(targetItem)
                guard !playableTracks.isEmpty else { throw containerError }
                try await speakerController.enqueueMusicServiceItems(
                    playableTracks,
                    service: service,
                    account: account,
                    on: speaker
                )
            }
            return .success(true)
        } catch where error.isCancellation {
            return .success(false)
        } catch {
            return .failure(error)
        }
    }

    func enqueueItems(
        _ items: [MusicServiceItem],
        favorites: [SonosFavorite],
        on speaker: SonosSpeaker,
        resolveService: @escaping @MainActor () async throws -> MusicServiceDescriptor
    ) async -> Result<Bool, Error> {
        guard !items.isEmpty else { return .success(false) }
        do {
            let service = try await resolveService()
            let account = speakerController.resolvePlaybackAccount(
                for: service,
                favorites: favorites
            )
            try await speakerController.enqueueMusicServiceItems(
                items,
                service: service,
                account: account,
                on: speaker
            )
            return .success(true)
        } catch where error.isCancellation {
            return .success(false)
        } catch {
            return .failure(error)
        }
    }

    private func startPlaylistPlayback(
        _ items: [MusicServiceItem],
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount,
        on speaker: SonosSpeaker,
        generation: UInt64,
        onBackgroundAppendFinished: (@MainActor () async -> Void)? = nil
    ) async throws {
        guard let firstItem = items.first else { return }
        try await speakerController.startMusicServiceItemsPlayback(
            firstItem: firstItem,
            service: service,
            account: account,
            on: speaker
        )
        guard playbackRequestGeneration == generation else {
            throw CancellationError()
        }
        let remainingItems = Array(items.dropFirst())
        guard !remainingItems.isEmpty else { return }

        let controller = speakerController
        backgroundQueueAppendTask = Task { [weak self] in
            do {
                try await controller.appendMusicServiceItems(
                    remainingItems,
                    service: service,
                    account: account,
                    on: speaker
                )
                guard !Task.isCancelled, let self, self.playbackRequestGeneration == generation else {
                    return
                }
                self.backgroundQueueAppendTask = nil
                await onBackgroundAppendFinished?()
            } catch {
                return
            }
        }
    }

    private static func isTimeoutError(_ error: Error) -> Bool {
        if let urlError = error as? URLError, urlError.code == .timedOut {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorTimedOut
    }
}
