#if os(iOS)
import SwiftUI
import UIKit

/// iOS 端沉浸式播放队列专用原生列表容器。
/// 使用 UITableView 承接长列表的向上/向下拖拽自动滚动、左滑移除与上下文菜单，
/// 规避 SwiftUI 27 LazyVStack 在向上拖拽懒加载回填时的空白错位问题，
/// 同时通过自定义预览路径避免原生 List 拖拽时的深色矩形底框。
struct ImmersiveQueueTableView: UIViewRepresentable {
    let tracks: [QueueTrack]
    let currentTrackNumber: Int
    let horizontalPadding: CGFloat
    let topContentMargin: CGFloat
    let bottomContentMargin: CGFloat
    let fallbackArtworkURL: ((QueueTrack) -> URL?)?
    let onSelectTrack: (QueueTrack) -> Void
    let onMoveTracks: ((IndexSet, Int) -> Void)?
    let onRemoveTrack: ((QueueTrack) -> Void)?
    let isTrackLiked: ((QueueTrack) -> Bool)?
    let canToggleLike: ((QueueTrack) -> Bool)?
    let onToggleLike: ((QueueTrack) -> Void)?
    let targetPlaylists: [NetEaseWebPlaylist]
    let onAddToPlaylist: ((QueueTrack, NetEaseWebPlaylist) -> Void)?
    let onPromptLoginForPlaylist: (() -> Void)?
    let onOpenAlbum: ((QueueTrack) -> Void)?
    let onOpenArtist: ((QueueTrack, String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITableView {
        let tableView = LayoutAwareTableView(frame: .zero, style: .plain)
        tableView.backgroundColor = .clear
        tableView.backgroundView = nil
        tableView.separatorStyle = .none
        tableView.showsVerticalScrollIndicator = false
        tableView.showsHorizontalScrollIndicator = false
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.contentInset = UIEdgeInsets(top: topContentMargin, left: 0, bottom: bottomContentMargin, right: 0)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.allowsSelection = true
        tableView.allowsMultipleSelection = false
        tableView.dragInteractionEnabled = onMoveTracks != nil
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Coordinator.cellReuseIdentifier)

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.dragDelegate = context.coordinator
        tableView.dropDelegate = context.coordinator

        context.coordinator.tableView = tableView
        tableView.onLayoutReady = { [weak coordinator = context.coordinator] in
            coordinator?.scrollToCurrentTrackIfNeededOnInitialLayout()
        }

        return tableView
    }

    func updateUIView(_ tableView: UITableView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        tableView.dragInteractionEnabled = onMoveTracks != nil

        let desiredInsets = UIEdgeInsets(top: topContentMargin, left: 0, bottom: bottomContentMargin, right: 0)
        if tableView.contentInset != desiredInsets {
            tableView.contentInset = desiredInsets
        }

        let tracksChanged = coordinator.tracks != tracks
        let currentTrackChanged = coordinator.currentTrackNumber != currentTrackNumber
        let paddingChanged = coordinator.horizontalPadding != horizontalPadding
        let newSignature = Self.playingTrackSignature(in: tracks, currentTrackNumber: currentTrackNumber)
        let playingSongActuallyChanged = newSignature != nil
            && coordinator.lastPlayingTrackSignature != nil
            && newSignature != coordinator.lastPlayingTrackSignature

        coordinator.horizontalPadding = horizontalPadding

        if !tableView.hasActiveDrag && !tableView.hasActiveDrop {
            if tracksChanged {
                coordinator.tracks = tracks
                coordinator.currentTrackNumber = currentTrackNumber
                tableView.reloadData()
            } else if currentTrackChanged || paddingChanged {
                coordinator.currentTrackNumber = currentTrackNumber
                coordinator.reconfigureVisibleCells(in: tableView)
            }
        } else {
            coordinator.pendingReloadAfterDrag = tracksChanged || currentTrackChanged || paddingChanged
        }

        if let newSignature {
            coordinator.lastPlayingTrackSignature = newSignature
        }

        if !coordinator.hasPerformedInitialScroll {
            coordinator.scrollToCurrentTrackIfNeededOnInitialLayout()
        } else if playingSongActuallyChanged, !tableView.hasActiveDrag, !tableView.hasActiveDrop {
            coordinator.scrollToCurrentTrack(animated: true)
        }
    }

    private static func playingTrackSignature(in tracks: [QueueTrack], currentTrackNumber: Int) -> String? {
        guard currentTrackNumber > 0,
              let track = tracks.first(where: { $0.position == currentTrackNumber }) else {
            return nil
        }
        return "\(track.title)\u{1F}\(track.artist)\u{1F}\(track.album)"
    }

    final class LayoutAwareTableView: UITableView {
        var onLayoutReady: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.height > 0 {
                onLayoutReady?()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate {
        static let cellReuseIdentifier = "ImmersiveQueueTrackCell"

        var parent: ImmersiveQueueTableView
        weak var tableView: UITableView?
        var tracks: [QueueTrack]
        var currentTrackNumber: Int
        var horizontalPadding: CGFloat
        var hasPerformedInitialScroll = false
        var lastPlayingTrackSignature: String?
        var pendingReloadAfterDrag = false

        init(parent: ImmersiveQueueTableView) {
            self.parent = parent
            self.tracks = parent.tracks
            self.currentTrackNumber = parent.currentTrackNumber
            self.horizontalPadding = parent.horizontalPadding
            self.lastPlayingTrackSignature = ImmersiveQueueTableView.playingTrackSignature(
                in: parent.tracks,
                currentTrackNumber: parent.currentTrackNumber
            )
        }

        func scrollToCurrentTrackIfNeededOnInitialLayout() {
            guard !hasPerformedInitialScroll,
                  let tableView,
                  tableView.bounds.height > 0,
                  !tracks.isEmpty else {
                return
            }
            hasPerformedInitialScroll = scrollToCurrentTrack(animated: false)
        }

        @discardableResult
        func scrollToCurrentTrack(animated: Bool) -> Bool {
            guard let tableView,
                  currentTrackNumber > 0,
                  let rowIndex = tracks.firstIndex(where: { $0.position == currentTrackNumber }),
                  rowIndex < tableView.numberOfRows(inSection: 0) else {
                return false
            }
            tableView.scrollToRow(at: IndexPath(row: rowIndex, section: 0), at: .top, animated: animated)
            return true
        }

        func reconfigureVisibleCells(in tableView: UITableView) {
            guard let visibleIndexPaths = tableView.indexPathsForVisibleRows else { return }
            for indexPath in visibleIndexPaths where indexPath.row < tracks.count {
                if let cell = tableView.cellForRow(at: indexPath) {
                    configure(cell: cell, with: tracks[indexPath.row])
                }
            }
        }

        // MARK: - UITableViewDataSource

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            tracks.count
        }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseIdentifier, for: indexPath)
            if indexPath.row < tracks.count {
                configure(cell: cell, with: tracks[indexPath.row])
            }
            return cell
        }

        private func configure(cell: UITableViewCell, with track: QueueTrack) {
            let isCurrent = track.position == currentTrackNumber
            let isHistory = currentTrackNumber > 0 && track.position < currentTrackNumber
            let compactSubtitle = [track.artist, track.album]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")

            cell.selectionStyle = .none
            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.backgroundConfiguration = .clear()

            cell.contentConfiguration = UIHostingConfiguration {
                TrackListRowView(
                    title: track.title,
                    subtitle: compactSubtitle,
                    album: track.album,
                    artist: track.artist,
                    artistNames: track.artistNames,
                    artworkURL: track.artworkURL,
                    fallbackArtworkURL: parent.fallbackArtworkURL?(track),
                    durationSeconds: track.durationSeconds,
                    hasAlbumLinkTarget: track.hasAlbumLinkTarget,
                    hasArtistLinkTarget: track.hasArtistLinkTarget,
                    appearance: .immersive(isCurrent: isCurrent, isHistory: isHistory),
                    showsReorderHandle: parent.onMoveTracks != nil,
                    embedsInteractiveGestures: false,
                    onPlay: {}
                )
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 2)
                .environment(\.colorScheme, .dark)
            }
            .margins(.all, 0)

            cell.accessibilityLabel = "\(track.title)，\(track.artist)"
            cell.accessibilityValue = isCurrent
                ? String(localized: "正在播放")
                : (isHistory ? String(localized: "已播放") : String(localized: "待播"))
        }

        // MARK: - UITableViewDelegate

        func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
            tableView.deselectRow(at: indexPath, animated: false)
            guard indexPath.row < tracks.count else { return }
            parent.onSelectTrack(tracks[indexPath.row])
        }

        func tableView(
            _ tableView: UITableView,
            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
        ) -> UISwipeActionsConfiguration? {
            guard let onRemoveTrack = parent.onRemoveTrack,
                  indexPath.row < tracks.count else {
                return nil
            }
            let track = tracks[indexPath.row]
            let deleteDescriptor = MediaAction.swipeRemoveFromQueue
            let deleteAction = UIContextualAction(
                style: .destructive,
                title: deleteDescriptor.title
            ) { _, _, completion in
                onRemoveTrack(track)
                completion(true)
            }
            deleteAction.image = UIImage(systemName: deleteDescriptor.systemImage)

            let configuration = UISwipeActionsConfiguration(actions: [deleteAction])
            configuration.performsFirstActionWithFullSwipe = true
            return configuration
        }

        func tableView(
            _ tableView: UITableView,
            contextMenuConfigurationForRowAt indexPath: IndexPath,
            point: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard indexPath.row < tracks.count else { return nil }
            let track = tracks[indexPath.row]
            let menu = makeContextMenu(for: track)
            guard !menu.children.isEmpty else { return nil }

            return UIContextMenuConfiguration(
                identifier: NSNumber(value: indexPath.row),
                previewProvider: nil
            ) { _ in
                menu
            }
        }

        func tableView(
            _ tableView: UITableView,
            previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            makeContextMenuTargetedPreview(in: tableView, configuration: configuration)
        }

        func tableView(
            _ tableView: UITableView,
            previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            makeContextMenuTargetedPreview(in: tableView, configuration: configuration)
        }

        // MARK: - UITableViewDragDelegate

        func tableView(
            _ tableView: UITableView,
            itemsForBeginning session: any UIDragSession,
            at indexPath: IndexPath
        ) -> [UIDragItem] {
            guard parent.onMoveTracks != nil,
                  indexPath.row < tracks.count else {
                return []
            }
            let track = tracks[indexPath.row]
            let provider = NSItemProvider(object: track.id as NSString)
            let dragItem = UIDragItem(itemProvider: provider)
            dragItem.localObject = track
            return [dragItem]
        }

        func tableView(
            _ tableView: UITableView,
            dragPreviewParametersForRowAt indexPath: IndexPath
        ) -> UIDragPreviewParameters? {
            makeDragPreviewParameters(in: tableView, at: indexPath)
        }

        func tableView(_ tableView: UITableView, dragSessionDidEnd session: any UIDragSession) {
            flushPendingReloadIfNeeded(in: tableView)
        }

        // MARK: - UITableViewDropDelegate

        func tableView(
            _ tableView: UITableView,
            dropSessionDidUpdate session: any UIDropSession,
            withDestinationIndexPath destinationIndexPath: IndexPath?
        ) -> UITableViewDropProposal {
            guard session.localDragSession != nil, parent.onMoveTracks != nil else {
                return UITableViewDropProposal(operation: .cancel)
            }
            return UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
        }

        func tableView(
            _ tableView: UITableView,
            dropPreviewParametersForRowAt indexPath: IndexPath
        ) -> UIDragPreviewParameters? {
            makeDragPreviewParameters(in: tableView, at: indexPath)
        }

        func tableView(_ tableView: UITableView, performDropWith coordinator: any UITableViewDropCoordinator) {
            guard let item = coordinator.items.first,
                  let sourceIndexPath = item.sourceIndexPath,
                  sourceIndexPath.row < tracks.count else {
                return
            }

            let destinationRow: Int
            if let destinationIndexPath = coordinator.destinationIndexPath {
                destinationRow = min(max(destinationIndexPath.row, 0), max(0, tracks.count - 1))
            } else {
                destinationRow = max(0, tracks.count - 1)
            }
            let destinationIndexPath = IndexPath(row: destinationRow, section: 0)

            guard sourceIndexPath.row != destinationRow else {
                coordinator.drop(item.dragItem, toRowAt: sourceIndexPath)
                return
            }

            let movedTrack = tracks.remove(at: sourceIndexPath.row)
            tracks.insert(movedTrack, at: destinationRow)
            tracks = tracks.enumerated().map { index, track in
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

            tableView.moveRow(at: sourceIndexPath, to: destinationIndexPath)
            coordinator.drop(item.dragItem, toRowAt: destinationIndexPath)

            let moveDestination = destinationRow > sourceIndexPath.row ? destinationRow + 1 : destinationRow
            parent.onMoveTracks?(IndexSet(integer: sourceIndexPath.row), moveDestination)
        }

        func tableView(_ tableView: UITableView, dropSessionDidEnd session: any UIDropSession) {
            flushPendingReloadIfNeeded(in: tableView)
        }

        // MARK: - Helpers

        private func flushPendingReloadIfNeeded(in tableView: UITableView) {
            guard pendingReloadAfterDrag,
                  !tableView.hasActiveDrag,
                  !tableView.hasActiveDrop else {
                return
            }
            pendingReloadAfterDrag = false
            tracks = parent.tracks
            currentTrackNumber = parent.currentTrackNumber
            tableView.reloadData()
        }

        private func rowVisibleRect(in cell: UITableViewCell) -> CGRect {
            cell.bounds.inset(
                by: UIEdgeInsets(
                    top: 2,
                    left: horizontalPadding,
                    bottom: 2,
                    right: horizontalPadding
                )
            )
        }

        private func makeDragPreviewParameters(in tableView: UITableView, at indexPath: IndexPath) -> UIDragPreviewParameters? {
            guard let cell = tableView.cellForRow(at: indexPath) else { return nil }
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: rowVisibleRect(in: cell), cornerRadius: 14)
            return parameters
        }

        private func makeContextMenuTargetedPreview(
            in tableView: UITableView,
            configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            guard let rowNumber = configuration.identifier as? NSNumber else { return nil }
            let indexPath = IndexPath(row: rowNumber.intValue, section: 0)
            guard let cell = tableView.cellForRow(at: indexPath), cell.window != nil else { return nil }

            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .black
            parameters.visiblePath = UIBezierPath(roundedRect: rowVisibleRect(in: cell), cornerRadius: 14)
            return UITargetedPreview(view: cell, parameters: parameters)
        }

        private func makeContextMenu(for track: QueueTrack) -> UIMenu {
            TrackContextMenuBuilder.makeItems(
                canPlay: true,
                onPlay: { [weak self] in
                    self?.parent.onSelectTrack(track)
                },
                onRemoveFromQueue: parent.onRemoveTrack.map { handler in { handler(track) } },
                isLiked: parent.isTrackLiked?(track) ?? false,
                onToggleLike: (parent.canToggleLike?(track) ?? false)
                    ? parent.onToggleLike.map { handler in { handler(track) } }
                    : nil,
                targetPlaylists: parent.targetPlaylists,
                onAddToPlaylist: parent.onAddToPlaylist.map { handler in { playlist in handler(track, playlist) } },
                onPromptLoginForPlaylist: parent.onPromptLoginForPlaylist,
                canOpenAlbum: track.hasAlbumLinkTarget,
                onOpenAlbum: parent.onOpenAlbum.map { handler in { handler(track) } },
                canOpenArtist: track.hasArtistLinkTarget,
                artist: track.artist,
                artistNames: track.artistNames,
                onOpenArtist: parent.onOpenArtist.map { handler in { artistName in handler(track, artistName) } }
            )
            .asUIMenu()
        }
    }
}
#endif
