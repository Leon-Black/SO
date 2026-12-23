import Foundation

enum RepeatMode: String, CaseIterable, Equatable, Sendable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off:
            .all
        case .all:
            .one
        case .one:
            .off
        }
    }

    var isActive: Bool {
        self != .off
    }

    var systemImage: String {
        switch self {
        case .off:
            "repeat.badge.xmark"
        case .all:
            "repeat"
        case .one:
            "repeat.1"
        }
    }

    var displayText: String {
        switch self {
        case .off:
            String(localized: "关闭循环")
        case .all:
            String(localized: "列表循环")
        case .one:
            String(localized: "单曲循环")
        }
    }
}

enum PlayMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case sequential = "NORMAL"
    case repeatAll = "REPEAT_ALL"
    case repeatOne = "REPEAT_ONE"
    case shuffleNoRepeat = "SHUFFLE_NOREPEAT"
    case shuffle = "SHUFFLE"
    case shuffleRepeatOne = "SHUFFLE_REPEAT_ONE"

    var id: String { rawValue }

    var sonosValue: String { rawValue }

    var isShuffleEnabled: Bool {
        switch self {
        case .shuffleNoRepeat, .shuffle, .shuffleRepeatOne:
            true
        case .sequential, .repeatAll, .repeatOne:
            false
        }
    }

    var repeatMode: RepeatMode {
        switch self {
        case .sequential, .shuffleNoRepeat:
            .off
        case .repeatAll, .shuffle:
            .all
        case .repeatOne, .shuffleRepeatOne:
            .one
        }
    }

    var displayText: String {
        switch self {
        case .sequential:
            String(localized: "顺序播放")
        case .repeatAll:
            String(localized: "列表循环")
        case .repeatOne:
            String(localized: "单曲循环")
        case .shuffleNoRepeat:
            String(localized: "随机播放")
        case .shuffle:
            String(localized: "随机列表循环")
        case .shuffleRepeatOne:
            String(localized: "随机单曲循环")
        }
    }

    var systemImage: String {
        switch self {
        case .sequential:
            "arrow.right"
        case .repeatAll:
            "repeat"
        case .repeatOne:
            "repeat.1"
        case .shuffleNoRepeat, .shuffle, .shuffleRepeatOne:
            "shuffle"
        }
    }

    init(isShuffleEnabled: Bool, repeatMode: RepeatMode) {
        switch (isShuffleEnabled, repeatMode) {
        case (false, .off):
            self = .sequential
        case (false, .all):
            self = .repeatAll
        case (false, .one):
            self = .repeatOne
        case (true, .off):
            self = .shuffleNoRepeat
        case (true, .all):
            self = .shuffle
        case (true, .one):
            self = .shuffleRepeatOne
        }
    }

    init(sonosRawValue: String) {
        switch sonosRawValue.uppercased() {
        case "REPEAT_ALL":
            self = .repeatAll
        case "REPEAT_ONE":
            self = .repeatOne
        case "SHUFFLE_NOREPEAT":
            self = .shuffleNoRepeat
        case "SHUFFLE":
            self = .shuffle
        case "SHUFFLE_REPEAT_ONE":
            self = .shuffleRepeatOne
        default:
            self = .sequential
        }
    }

    func togglingShuffle() -> PlayMode {
        PlayMode(isShuffleEnabled: !isShuffleEnabled, repeatMode: repeatMode)
    }

    func cyclingRepeatMode() -> PlayMode {
        PlayMode(isShuffleEnabled: isShuffleEnabled, repeatMode: repeatMode.next)
    }
}
