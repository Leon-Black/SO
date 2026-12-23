import Foundation

struct NowPlayingTrack: Equatable, Sendable {
    let trackNumber: Int
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let elapsedSeconds: Double
    let durationSeconds: Double
    let resourceURI: String

    static var emptyTitle: String {
        String(localized: "暂无播放内容")
    }

    static var empty: NowPlayingTrack {
        NowPlayingTrack(
            trackNumber: 0,
            title: emptyTitle,
            artist: "",
            album: "",
            artworkURL: nil,
            elapsedSeconds: 0,
            durationSeconds: 0,
            resourceURI: ""
        )
    }

    var hasPlayableTrack: Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != Self.emptyTitle && trimmed != "暂无播放内容"
    }

    var lyricsIdentity: String {
        "\(title)|\(artist)|\(Int(durationSeconds.rounded()))|\(resourceURI)"
    }

    var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(elapsedSeconds / durationSeconds, 0), 1)
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainingSeconds = total % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    static func formatRemainingTime(elapsed: Double, duration: Double) -> String {
        guard duration.isFinite, duration > 0 else { return "-0:00" }
        let clampedElapsed = elapsed.isFinite ? max(0, min(elapsed, duration)) : 0
        let remaining = max(0, duration - clampedElapsed)
        let total = Int(remaining.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "-%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "-%d:%02d", minutes, seconds)
    }
}
