import Observation
import SwiftUI

/// 统一管理歌单详情、本地搜索与云端搜索页共用的曲目操作（喜爱、加入/移出歌单、解析专辑或艺人跳转与会话过期错误提示）。
@MainActor
@Observable
final class NetEaseTrackActionCoordinator {
    var isShowingActionError = false
    var actionErrorMessage = ""
    var actionErrorNeedsWebLogin = false

    @ObservationIgnored private var resolvingLinkTask: Task<Void, Never>?
    @ObservationIgnored private var resolvingLinkToastID: UUID?

    func toggleLike(
        for track: MusicServiceItem,
        inFolder folder: MusicServiceBreadcrumb? = nil,
        netEaseStore: NetEaseMusicStore,
        speaker: SonosSpeaker,
        toastStore: ToastStore?,
        onUnliked: (() -> Void)? = nil
    ) {
        let isCurrentlyLiked: Bool
        if let folder {
            isCurrentlyLiked = netEaseStore.isTrackLiked(track, inFolder: folder)
        } else {
            isCurrentlyLiked = netEaseStore.isTrackLiked(track)
        }
        let targetLiked = !isCurrentlyLiked

        let toastID = toastStore?.showLoading(
            targetLiked
                ? String(localized: "正在将「\(track.title)」加入“我喜爱的歌曲”…")
                : String(localized: "正在将「\(track.title)」移出“我喜爱的歌曲”…")
        )

        Task {
            do {
                try await netEaseStore.setTrackLiked(targetLiked, track: track, using: speaker)
                if !targetLiked {
                    onUnliked?()
                }
                toastStore?.finishLoading(
                    id: toastID,
                    message: targetLiked
                        ? String(localized: "已将「\(track.title)」加入“我喜爱的歌曲”")
                        : String(localized: "已将「\(track.title)」移出“我喜爱的歌曲”"),
                    style: .favorite
                )
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
                return
            } catch {
                toastStore?.finishLoadingError(id: toastID, error.localizedDescription)
            }
        }
    }

    func addTrackToWebPlaylist(
        _ track: MusicServiceItem,
        playlist: NetEaseWebPlaylist,
        netEaseStore: NetEaseMusicStore,
        toastStore: ToastStore?
    ) {
        let toastID = toastStore?.showLoading(
            String(localized: "正在将「\(track.title)」添加到「\(playlist.name)」…")
        )

        Task {
            do {
                try await netEaseStore.addTrack(track, toWebPlaylist: playlist)
                toastStore?.finishLoadingSuccess(
                    id: toastID,
                    String(localized: "已将「\(track.title)」添加到「\(playlist.name)」")
                )
            } catch NetEaseWebClientError.trackAlreadyInPlaylist {
                toastStore?.finishLoadingInfo(
                    id: toastID,
                    NetEaseWebClientError.trackAlreadyInPlaylist.localizedDescription
                )
            } catch NetEaseWebClientError.sessionExpired {
                toastStore?.dismiss(id: toastID)
                presentSessionExpiredError()
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
            } catch {
                toastStore?.finishLoadingError(id: toastID, error.localizedDescription)
            }
        }
    }

    func removeTrackFromWebPlaylist(
        _ track: MusicServiceItem,
        playlist: NetEaseWebPlaylist,
        inFolder folder: MusicServiceBreadcrumb,
        netEaseStore: NetEaseMusicStore,
        toastStore: ToastStore?,
        onRemoved: @escaping () -> Void
    ) {
        let toastID = toastStore?.showLoading(
            String(localized: "正在将「\(track.title)」从「\(playlist.name)」移除…")
        )

        Task {
            do {
                try await netEaseStore.removeTrack(track, fromWebPlaylist: playlist, inFolder: folder)
                onRemoved()
                toastStore?.finishLoadingSuccess(
                    id: toastID,
                    String(localized: "已将「\(track.title)」从「\(playlist.name)」移除")
                )
            } catch NetEaseWebClientError.sessionExpired {
                toastStore?.dismiss(id: toastID)
                presentSessionExpiredError()
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
            } catch {
                toastStore?.finishLoadingError(id: toastID, error.localizedDescription)
            }
        }
    }

    func openMetadataLink(
        for track: MusicServiceItem,
        target: MusicServiceLinkTarget,
        currentFolderID: String? = nil,
        netEaseStore: NetEaseMusicStore,
        speaker: SonosSpeaker,
        toastStore: ToastStore?,
        onOpenItem: @escaping (MusicServiceItem) -> Void
    ) {
        if let direct = netEaseStore.directDestinationItem(for: track, target: target) {
            if direct.id != currentFolderID {
                onOpenItem(direct)
            }
            return
        }

        cancelPendingLinkResolution(toastStore: toastStore)

        let label = target.displayLabel
        let displayName: String = switch target {
        case .album: track.album
        case .artist(let name): name
        }
        let loadingMessage = displayName.isEmpty
            ? String(localized: "正在查找\(label)…")
            : String(localized: "正在查找\(label)「\(displayName)」…")
        let toastID = toastStore?.showLoading(loadingMessage)
        resolvingLinkToastID = toastID

        resolvingLinkTask = Task {
            do {
                let destination = try await netEaseStore.resolveDestinationItem(
                    for: track,
                    target: target,
                    using: speaker
                )
                guard !Task.isCancelled else {
                    toastStore?.dismiss(id: toastID)
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    return
                }
                if let destination {
                    toastStore?.dismiss(id: toastID)
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    if destination.id != currentFolderID {
                        onOpenItem(destination)
                    }
                } else {
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    toastStore?.finishLoadingInfo(
                        id: toastID,
                        displayName.isEmpty
                            ? String(localized: "未找到对应的\(label)页面。")
                            : String(localized: "未找到\(label)「\(displayName)」。")
                    )
                }
            } catch where error.isCancellation {
                toastStore?.dismiss(id: toastID)
                if resolvingLinkToastID == toastID {
                    resolvingLinkToastID = nil
                }
                return
            } catch {
                guard !Task.isCancelled else {
                    toastStore?.dismiss(id: toastID)
                    if resolvingLinkToastID == toastID {
                        resolvingLinkToastID = nil
                    }
                    return
                }
                if resolvingLinkToastID == toastID {
                    resolvingLinkToastID = nil
                }
                toastStore?.finishLoadingError(id: toastID, error.localizedDescription)
            }
        }
    }

    func cancelPendingLinkResolution(toastStore: ToastStore?) {
        resolvingLinkTask?.cancel()
        resolvingLinkTask = nil
        if let resolvingLinkToastID {
            toastStore?.dismiss(id: resolvingLinkToastID)
            self.resolvingLinkToastID = nil
        }
    }

    private func presentSessionExpiredError() {
        actionErrorNeedsWebLogin = true
        actionErrorMessage = NetEaseWebClientError.sessionExpired.localizedDescription
        isShowingActionError = true
    }
}
