import Foundation
import Observation

@MainActor
@Observable
final class KeyboardCommandRouter {
    var isShowingNowPlaying = false
    var isShowingQueuePanel = false
    var isShowingLyricsPanel = false
    var isRefreshing = false
    var isSidebarVisible = true
    var canToggleSidebar = true

    private var selectSectionHandler: ((SidebarSection) -> Void)?
    private var focusSearchHandler: (() -> Void)?
    private var toggleNowPlayingHandler: (() -> Void)?
    private var toggleQueueHandler: (() -> Void)?
    private var toggleLyricsHandler: (() -> Void)?
    private var toggleSidebarHandler: (() -> Void)?
    private var refreshHandler: (() async -> Void)?
    private var refreshTask: Task<Void, Never>?
    private var folderRefreshHandlers: [String: () async -> Void] = [:]

    func register(
        onSelectSection: @escaping (SidebarSection) -> Void,
        onFocusSearch: @escaping () -> Void,
        onToggleNowPlaying: (() -> Void)? = nil,
        onToggleQueue: @escaping () -> Void,
        onToggleLyrics: @escaping () -> Void,
        onToggleSidebar: (() -> Void)? = nil,
        onRefresh: @escaping () async -> Void
    ) {
        selectSectionHandler = onSelectSection
        focusSearchHandler = onFocusSearch
        toggleNowPlayingHandler = onToggleNowPlaying
        toggleQueueHandler = onToggleQueue
        toggleLyricsHandler = onToggleLyrics
        toggleSidebarHandler = onToggleSidebar
        refreshHandler = onRefresh
    }

    func unregister() {
        selectSectionHandler = nil
        focusSearchHandler = nil
        toggleNowPlayingHandler = nil
        toggleQueueHandler = nil
        toggleLyricsHandler = nil
        toggleSidebarHandler = nil
        refreshHandler = nil
        refreshTask?.cancel()
        refreshTask = nil
        folderRefreshHandlers.removeAll()
        isShowingNowPlaying = false
        isShowingQueuePanel = false
        isShowingLyricsPanel = false
        isRefreshing = false
        isSidebarVisible = true
        canToggleSidebar = true
    }

    func registerFolderRefresh(id: String, handler: @escaping () async -> Void) {
        folderRefreshHandlers[id] = handler
    }

    func unregisterFolderRefresh(id: String) {
        folderRefreshHandlers.removeValue(forKey: id)
    }

    func refreshFolder(id: String) async {
        await folderRefreshHandlers[id]?()
    }

    func selectSection(_ section: SidebarSection) {
        selectSectionHandler?(section)
    }

    func focusSearch() {
        focusSearchHandler?()
    }

    func toggleNowPlaying() {
        toggleNowPlayingHandler?()
    }

    func toggleQueuePanel() {
        toggleQueueHandler?()
    }

    func toggleLyricsPanel() {
        toggleLyricsHandler?()
    }

    func toggleSidebar() {
        guard canToggleSidebar else { return }
        toggleSidebarHandler?()
    }

    func refreshCurrentPage() {
        guard !isRefreshing, let refreshHandler else { return }
        isRefreshing = true
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            defer {
                self?.isRefreshing = false
                self?.refreshTask = nil
            }
            await refreshHandler()
        }
    }
}
