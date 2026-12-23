import Foundation

enum PlaybackState: String, Equatable, Sendable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case stopped = "STOPPED"
    case transitioning = "TRANSITIONING"
    case unknown

    var isPlaying: Bool {
        self == .playing || self == .transitioning
    }

    var displayText: String {
        switch self {
        case .playing:
            String(localized: "正在播放")
        case .paused:
            String(localized: "已暂停")
        case .stopped:
            String(localized: "已停止")
        case .transitioning:
            String(localized: "缓冲中")
        case .unknown:
            String(localized: "未连接")
        }
    }
}
