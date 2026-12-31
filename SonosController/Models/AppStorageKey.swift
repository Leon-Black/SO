import Foundation

/// 视图级 `@AppStorage` 持久化键名集中常量（存量已上线键名保持不变，仅收拢跨文件硬编码）。
enum AppStorageKey {
    static let showLyricsTranslation = "showLyricsTranslation"
    static let exploreSectionDisplayMode = "exploreSectionDisplayMode"
    static let librarySectionDisplayMode = "librarySectionDisplayMode"
    static let homePlaylistSectionDisplayMode = "homePlaylistSectionDisplayMode"
}
