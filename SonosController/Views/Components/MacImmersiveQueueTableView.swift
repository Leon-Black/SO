#if os(macOS)
import AppKit
import SwiftUI

/// macOS 端沉浸式播放队列专用原生表格容器。
/// 使用 AppKit NSTableView（空隙让位拖放反馈）承接长列表拖拽排序、自动边缘滚动与双指左滑移除，
/// 避免 SwiftUI 27 自由容器排序在松手落位时底层条目提前现身导致的双影。
struct MacImmersiveQueueTableView: NSViewRepresentable {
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
    let contextMenuStateSignature: Int
    let onOpenAlbum: ((QueueTrack) -> Void)?
    let onOpenArtist: ((QueueTrack, String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(
            top: topContentMargin,
            left: 0,
            bottom: bottomContentMargin,
            right: 0
        )

        let tableView = LayoutAwareTableView()
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.headerView = nil
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.intercellSpacing = NSSize(width: 0, height: 4)
        tableView.rowHeight = 64
        tableView.usesAutomaticRowHeights = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.draggingDestinationFeedbackStyle = .none
        tableView.registerForDraggedTypes([Coordinator.trackDragType])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.setDraggingSourceOperationMask([], forLocal: false)

        let column = NSTableColumn(identifier: Coordinator.columnIdentifier)
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        scrollView.documentView = tableView

        context.coordinator.scrollView = scrollView
        context.coordinator.tableView = tableView
        tableView.onLayoutReady = { [weak coordinator = context.coordinator] in
            coordinator?.scrollToCurrentTrackIfNeededOnInitialLayout()
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        let desiredInsets = NSEdgeInsets(
            top: topContentMargin,
            left: 0,
            bottom: bottomContentMargin,
            right: 0
        )
        if scrollView.contentInsets.top != desiredInsets.top
            || scrollView.contentInsets.bottom != desiredInsets.bottom {
            scrollView.contentInsets = desiredInsets
        }

        guard let tableView = coordinator.tableView else { return }

        let tracksChanged = coordinator.tracks != tracks
        let currentTrackChanged = coordinator.currentTrackNumber != currentTrackNumber
        let paddingChanged = coordinator.horizontalPadding != horizontalPadding
        let menuStateChanged = coordinator.contextMenuStateSignature != contextMenuStateSignature
        let newSignature = Self.playingTrackSignature(in: tracks, currentTrackNumber: currentTrackNumber)
        let playingSongActuallyChanged = newSignature != nil
            && coordinator.lastPlayingTrackSignature != nil
            && newSignature != coordinator.lastPlayingTrackSignature

        coordinator.horizontalPadding = horizontalPadding

        if !coordinator.isDragging {
            if tracksChanged {
                coordinator.tracks = tracks
                coordinator.currentTrackNumber = currentTrackNumber
                coordinator.contextMenuStateSignature = contextMenuStateSignature
                tableView.reloadData()
            } else if currentTrackChanged || paddingChanged || menuStateChanged {
                coordinator.currentTrackNumber = currentTrackNumber
                coordinator.contextMenuStateSignature = contextMenuStateSignature
                coordinator.reconfigureVisibleRows(in: tableView)
            }
        } else {
            coordinator.pendingReloadAfterDrag = tracksChanged || currentTrackChanged || paddingChanged || menuStateChanged
        }

        if let newSignature {
            coordinator.lastPlayingTrackSignature = newSignature
        }

        if !coordinator.hasPerformedInitialScroll {
            coordinator.scrollToCurrentTrackIfNeededOnInitialLayout()
        } else if playingSongActuallyChanged, !coordinator.isDragging {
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

    final class LayoutAwareTableView: NSTableView {
        var onLayoutReady: (() -> Void)?
        private let dropIndicatorView: NSView = {
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.75).cgColor
            view.layer?.cornerRadius = 1
            view.isHidden = true
            return view
        }()

        override func layout() {
            super.layout()
            if bounds.height > 0 {
                onLayoutReady?()
            }
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            updateDropIndicator(atInsertionRow: nil, horizontalPadding: 0)
            super.draggingExited(sender)
        }

        func updateDropIndicator(atInsertionRow row: Int?, horizontalPadding: CGFloat) {
            guard let row, numberOfRows > 0 else {
                dropIndicatorView.isHidden = true
                return
            }

            let clampedRow = min(max(row, 0), numberOfRows)
            let indicatorY: CGFloat
            if clampedRow == 0 {
                indicatorY = max(0, rect(ofRow: 0).minY - 2)
            } else if clampedRow < numberOfRows {
                let prevMaxY = rect(ofRow: clampedRow - 1).maxY
                let nextMinY = rect(ofRow: clampedRow).minY
                indicatorY = (prevMaxY + nextMinY) * 0.5 - 1
            } else {
                indicatorY = rect(ofRow: numberOfRows - 1).maxY + 1
            }

            let horizontalInset = horizontalPadding + 8
            let indicatorWidth = max(0, bounds.width - horizontalInset * 2)
            dropIndicatorView.frame = NSRect(x: horizontalInset, y: indicatorY, width: indicatorWidth, height: 2)
            if dropIndicatorView.superview !== self {
                addSubview(dropIndicatorView)
            } else {
                addSubview(dropIndicatorView, positioned: .above, relativeTo: nil)
            }
            dropIndicatorView.isHidden = false
        }
    }

    final class HostingCellView: NSTableCellView {
        let hostingView: NSHostingView<AnyView>

        override init(frame frameRect: NSRect) {
            self.hostingView = NSHostingView(rootView: AnyView(EmptyView()))
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            hostingView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
                hostingView.topAnchor.constraint(equalTo: topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        static let columnIdentifier = NSUserInterfaceItemIdentifier("ImmersiveQueueColumn")
        static let cellIdentifier = NSUserInterfaceItemIdentifier("ImmersiveQueueCell")
        static let trackDragType = NSPasteboard.PasteboardType("com.sonoscontroller.queue-track-row")

        var parent: MacImmersiveQueueTableView
        weak var scrollView: NSScrollView?
        weak var tableView: NSTableView?
        var tracks: [QueueTrack]
        var currentTrackNumber: Int
        var horizontalPadding: CGFloat
        var contextMenuStateSignature: Int
        var hasPerformedInitialScroll = false
        var lastPlayingTrackSignature: String?
        var isDragging = false
        var draggingSourceRow: Int? = nil
        var pendingReloadAfterDrag = false

        init(parent: MacImmersiveQueueTableView) {
            self.parent = parent
            self.tracks = parent.tracks
            self.currentTrackNumber = parent.currentTrackNumber
            self.horizontalPadding = parent.horizontalPadding
            self.contextMenuStateSignature = parent.contextMenuStateSignature
            self.lastPlayingTrackSignature = MacImmersiveQueueTableView.playingTrackSignature(
                in: parent.tracks,
                currentTrackNumber: parent.currentTrackNumber
            )
        }

        func scrollToCurrentTrackIfNeededOnInitialLayout() {
            guard !hasPerformedInitialScroll,
                  let scrollView,
                  scrollView.bounds.height > 0,
                  !tracks.isEmpty else {
                return
            }
            hasPerformedInitialScroll = scrollToCurrentTrack(animated: false)
        }

        @discardableResult
        func scrollToCurrentTrack(animated: Bool) -> Bool {
            guard let scrollView,
                  let tableView,
                  currentTrackNumber > 0,
                  let rowIndex = tracks.firstIndex(where: { $0.position == currentTrackNumber }),
                  rowIndex < tableView.numberOfRows else {
                return false
            }

            let rowRect = tableView.rect(ofRow: rowIndex)
            let maxOriginY = max(
                -parent.topContentMargin,
                tableView.bounds.height - scrollView.contentView.bounds.height + parent.bottomContentMargin
            )
            let targetY = min(max(rowRect.minY - parent.topContentMargin, -parent.topContentMargin), maxOriginY)
            let targetPoint = NSPoint(x: 0, y: targetY)

            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.3
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    scrollView.contentView.animator().setBoundsOrigin(targetPoint)
                }
                scrollView.reflectScrolledClipView(scrollView.contentView)
            } else {
                scrollView.contentView.scroll(to: targetPoint)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            return true
        }

        func reconfigureVisibleRows(in tableView: NSTableView) {
            let visibleRange = tableView.rows(in: tableView.visibleRect)
            guard visibleRange.length > 0 else { return }
            let lower = max(0, visibleRange.location)
            let upper = min(tracks.count, visibleRange.location + visibleRange.length)
            for row in lower..<upper {
                if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HostingCellView {
                    configure(cell: cell, with: tracks[row])
                }
            }
        }

        private func configure(cell: HostingCellView, with track: QueueTrack) {
            let isCurrent = track.position == currentTrackNumber
            let isHistory = currentTrackNumber > 0 && track.position < currentTrackNumber
            let compactSubtitle = [track.artist, track.album]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")

            let rowView = TrackListRowView(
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
                onOpenAlbum: parent.onOpenAlbum.map { handler in { handler(track) } },
                onOpenArtist: parent.onOpenArtist.map { handler in { artistName in handler(track, artistName) } }
            )
            .padding(.horizontal, horizontalPadding)
            .accessibilityLabel("\(track.title)，\(track.artist)")
            .accessibilityValue(
                isCurrent
                    ? String(localized: "正在播放")
                    : (isHistory ? String(localized: "已播放") : String(localized: "待播"))
            )
            .environment(\.colorScheme, .dark)

            cell.hostingView.rootView = AnyView(rowView)
        }

        // MARK: - NSTableViewDataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            tracks.count
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard parent.onMoveTracks != nil, row < tracks.count else { return nil }
            let item = NSPasteboardItem()
            item.setString(String(row), forType: Self.trackDragType)
            return item
        }

        func tableView(
            _ tableView: NSTableView,
            draggingSession session: NSDraggingSession,
            willBeginAt screenPoint: NSPoint,
            forRowIndexes rowIndexes: IndexSet
        ) {
            isDragging = true
            draggingSourceRow = rowIndexes.first
            session.draggingFormation = .none

            guard let sourceRow = rowIndexes.first,
                  let cell = tableView.view(atColumn: 0, row: sourceRow, makeIfNecessary: false) else {
                return
            }

            let cardRectInTable = tableView.rect(ofRow: sourceRow).insetBy(dx: horizontalPadding, dy: 0)
            guard let snapshot = makeRoundedCardSnapshot(for: cell, horizontalInset: horizontalPadding) else {
                return
            }

            tableView.rowView(atRow: sourceRow, makeIfNecessary: false)?.alphaValue = 0.35

            session.enumerateDraggingItems(
                options: [],
                for: tableView,
                classes: [NSPasteboardItem.self],
                searchOptions: [:]
            ) { draggingItem, _, _ in
                draggingItem.setDraggingFrame(cardRectInTable, contents: snapshot)
            }
        }

        func tableView(
            _ tableView: NSTableView,
            draggingSession session: NSDraggingSession,
            endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            if let sourceRow = draggingSourceRow {
                tableView.rowView(atRow: sourceRow, makeIfNecessary: false)?.alphaValue = 1.0
            }
            (tableView as? LayoutAwareTableView)?.updateDropIndicator(atInsertionRow: nil, horizontalPadding: horizontalPadding)
            isDragging = false
            draggingSourceRow = nil
            flushPendingReloadIfNeeded(in: tableView)
        }

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: any NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            guard parent.onMoveTracks != nil,
                  info.draggingSource as? NSTableView === tableView else {
                (tableView as? LayoutAwareTableView)?.updateDropIndicator(atInsertionRow: nil, horizontalPadding: horizontalPadding)
                return []
            }

            if dropOperation == .on {
                tableView.setDropRow(row, dropOperation: .above)
            }

            let isNoOpSlot: Bool
            if let sourceRow = draggingSourceRow {
                isNoOpSlot = (row == sourceRow || row == sourceRow + 1)
            } else {
                isNoOpSlot = false
            }

            (tableView as? LayoutAwareTableView)?.updateDropIndicator(
                atInsertionRow: isNoOpSlot ? nil : row,
                horizontalPadding: horizontalPadding
            )
            return .move
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: any NSDraggingInfo,
            row targetRow: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            (tableView as? LayoutAwareTableView)?.updateDropIndicator(atInsertionRow: nil, horizontalPadding: horizontalPadding)
            guard parent.onMoveTracks != nil,
                  info.draggingSource as? NSTableView === tableView,
                  let rowString = info.draggingPasteboard.string(forType: Self.trackDragType),
                  let sourceRow = Int(rowString),
                  sourceRow >= 0,
                  sourceRow < tracks.count else {
                return false
            }

            let clampedTarget = min(max(targetRow, 0), tracks.count)
            if clampedTarget == sourceRow || clampedTarget == sourceRow + 1 {
                return false
            }

            let finalRow = clampedTarget > sourceRow ? clampedTarget - 1 : clampedTarget
            let movedTrack = tracks.remove(at: sourceRow)
            tracks.insert(movedTrack, at: finalRow)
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

            tableView.beginUpdates()
            tableView.moveRow(at: sourceRow, to: finalRow)
            tableView.endUpdates()
            tableView.rowView(atRow: finalRow, makeIfNecessary: false)?.alphaValue = 1.0

            parent.onMoveTracks?(IndexSet(integer: sourceRow), clampedTarget)
            return true
        }

        // MARK: - NSTableViewDelegate

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let cell = (tableView.makeView(withIdentifier: Self.cellIdentifier, owner: self) as? HostingCellView)
                ?? {
                    let created = HostingCellView(frame: .zero)
                    created.identifier = Self.cellIdentifier
                    return created
                }()
            if row < tracks.count {
                configure(cell: cell, with: tracks[row])
            }
            return cell
        }

        func tableView(
            _ tableView: NSTableView,
            rowActionsForRow row: Int,
            edge: NSTableView.RowActionEdge
        ) -> [NSTableViewRowAction] {
            guard edge == .trailing,
                  parent.onRemoveTrack != nil,
                  row < tracks.count else {
                return []
            }
            let removeAction = NSTableViewRowAction(
                style: .destructive,
                title: MediaAction.swipeRemoveFromQueue.title
            ) { [weak self] _, targetRow in
                guard let self, targetRow < self.tracks.count else { return }
                self.parent.onRemoveTrack?(self.tracks[targetRow])
            }
            return [removeAction]
        }

        private func makeRoundedCardSnapshot(for cell: NSView, horizontalInset: CGFloat) -> NSImage? {
            let cardRect = cell.bounds.insetBy(dx: horizontalInset, dy: 0)
            guard cardRect.width > 0,
                  cardRect.height > 0,
                  let bitmapRep = cell.bitmapImageRepForCachingDisplay(in: cardRect) else {
                return nil
            }
            cell.cacheDisplay(in: cardRect, to: bitmapRep)

            let rawImage = NSImage(size: cardRect.size)
            rawImage.addRepresentation(bitmapRep)

            return NSImage(size: cardRect.size, flipped: false) { drawRect in
                let path = NSBezierPath(roundedRect: drawRect, xRadius: 14, yRadius: 14)
                path.addClip()
                rawImage.draw(
                    in: drawRect,
                    from: NSRect(origin: .zero, size: cardRect.size),
                    operation: .sourceOver,
                    fraction: 1.0
                )
                return true
            }
        }

        private func flushPendingReloadIfNeeded(in tableView: NSTableView) {
            guard pendingReloadAfterDrag, !isDragging else { return }
            pendingReloadAfterDrag = false
            tracks = parent.tracks
            currentTrackNumber = parent.currentTrackNumber
            contextMenuStateSignature = parent.contextMenuStateSignature
            tableView.reloadData()
        }
    }
}
#endif
