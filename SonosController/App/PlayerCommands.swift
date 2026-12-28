import SwiftUI

struct PlayerCommands: Commands {
    let store: PlayerStore
    let router: KeyboardCommandRouter

    private let seekStepSeconds: Double = 15
    private let volumeStep: Double = 5

    var body: some Commands {
        #if os(macOS)
        CommandGroup(replacing: .sidebar) {
            Button(router.isSidebarVisible ? String(localized: "收起侧边栏") : String(localized: "展开侧边栏")) {
                router.toggleSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)
            .disabled(!router.canToggleSidebar)
        }
        #endif

        CommandMenu("控制") {
            playPauseButton

            Button("上一首") {
                store.previousTrack()
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(!store.canSkipToPreviousTrack)

            Button("下一首") {
                store.nextTrack()
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(!store.canSkipToNextTrack)

            Button("快退 15 秒") {
                store.seek(by: -seekStepSeconds)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!store.canSeekPlayback)

            Button("快进 15 秒") {
                store.seek(by: seekStepSeconds)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!store.canSeekPlayback)

            Divider()

            Button("调高音量") {
                store.adjustVolume(by: volumeStep)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(store.selectedSpeaker == nil)

            Button("调低音量") {
                store.adjustVolume(by: -volumeStep)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(store.selectedSpeaker == nil)

            Button(store.volume <= 0 ? String(localized: "取消静音") : String(localized: "静音")) {
                store.toggleMute()
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(store.selectedSpeaker == nil)

            Divider()

            Button(store.playMode.isShuffleEnabled ? String(localized: "关闭随机播放") : String(localized: "开启随机播放")) {
                store.toggleShuffle()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(store.selectedSpeaker == nil)

            Button("切换循环模式（当前：\(store.playMode.repeatMode.displayText)）") {
                store.cycleRepeatMode()
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(store.selectedSpeaker == nil)

            Divider()

            Button("刷新") {
                router.refreshCurrentPage()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(router.isRefreshing)
        }

        CommandMenu("前往") {
            Button(SidebarSection.home.title) {
                router.selectSection(.home)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button(SidebarSection.library.title) {
                router.selectSection(.library)
            }
            .keyboardShortcut("2", modifiers: .command)

            Button(SidebarSection.explore.title) {
                router.selectSection(.explore)
            }
            .keyboardShortcut("3", modifiers: .command)

            Divider()

            Button("搜索") {
                router.focusSearch()
            }
            .keyboardShortcut("f", modifiers: .command)

            Divider()

            Button(router.isShowingNowPlaying ? String(localized: "收起正在播放") : String(localized: "显示正在播放")) {
                router.toggleNowPlaying()
            }
            .keyboardShortcut("p", modifiers: .command)

            Button(router.isShowingQueuePanel ? String(localized: "收起播放队列") : String(localized: "显示播放队列")) {
                router.toggleQueuePanel()
            }
            .keyboardShortcut("u", modifiers: [.command, .option])

            Button(router.isShowingLyricsPanel ? String(localized: "收起歌词") : String(localized: "显示歌词")) {
                router.toggleLyricsPanel()
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
        }
    }

    @ViewBuilder
    private var playPauseButton: some View {
        let title = store.playbackState.isPlaying ? String(localized: "暂停") : String(localized: "播放")
        #if os(macOS)
        // macOS 上空格键由窗口级事件监听处理，避免在搜索框等文本框输入时拦截空格。
        Button(title) {
            store.togglePlayPause()
        }
        .disabled(!store.canTogglePlayPause)
        #else
        Button(title) {
            store.togglePlayPause()
        }
        .keyboardShortcut(.space, modifiers: [])
        .disabled(!store.canTogglePlayPause)
        #endif
    }
}
