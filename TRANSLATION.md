# Translation Guidance for Sonos Controller

This file provides localization context, terminology, and style guidelines for Xcode's built-in localization workflow and coding agents when updating `Localizable.xcstrings` and `InfoPlist.xcstrings`.

## Supported Languages

- **Simplified Chinese (`zh-Hans`)**: Source / development language (`developmentRegion = "zh-Hans"`).
- **English (`en`)**: Target language.
- Do not add other languages unless explicitly requested.

## Tone & Style

- Follow Apple Human Interface Guidelines and Apple Music terminology for macOS and iOS.
- Keep labels, buttons, menu items, and tooltips concise and action-oriented.
- Use Title Case for English navigation titles, section headers, buttons, and menu items (e.g., `Play All`, `Add to Queue`, `Pin to Sidebar`).
- Use sentence case for English descriptions, empty-state explanations, error messages, and accessibility hints.
- Use natural, idiomatic Simplified Chinese without literal machine-translation phrasing.

## Glossary

| Simplified Chinese (`zh-Hans`) | English (`en`) | Context |
| --- | --- | --- |
| 首页 | Home | Primary navigation section |
| 资料库 / 音乐库 | Library | User's personal music library |
| 发现 | Explore | Browse podcasts, radio, charts, and categories |
| 搜索 | Search | Search tab and menu command |
| 专属推荐 | Made for You | Personalized recommendations on Home |
| 私人电台 | Private FM | Personal FM flowing-gradient card and detail view |
| 精选推荐 | Featured | Featured playlists section on Home |
| 播放队列 | Queue | Playback queue panel title |
| 当前队列 | Up Next | Segmented tab in media library panel |
| 待播 | Up Next | Track status in queue |
| 收藏夹 | Favorites | Sonos favorites ("My Sonos") |
| 歌单 | Playlist / Playlists | Use plural in category/scope labels, singular for a single playlist |
| 单曲 / 歌曲 | Songs | Track category |
| 专辑 | Album / Albums | Music album |
| 艺人 / 艺术家 | Artist / Artists | Music artist |
| 播客 | Podcasts | Podcast section or category |
| 电台 | Radio | Radio section or category |
| 排行榜 | Charts | Charts section |
| 分类 | Categories | Categories section |
| 网易云音乐 | NetEase Cloud Music | Third-party music service name |
| 网易云 | NetEase | Short label where space is constrained (e.g., segmented control) |
| 固定到侧边栏 | Pin to Sidebar | macOS sidebar pinning action |
| 从侧边栏取消固定 | Unpin from Sidebar | macOS sidebar unpinning action |
| 局域网音箱 | Local Network Speakers | Sidebar section for discovered Sonos speakers |
| 暂无播放内容 | Not Playing | Empty now-playing placeholder |

## Do Not Translate

- Brand and product names: `Sonos`, `My Sonos`, `Wi-Fi`
- Keyboard shortcut labels: `Esc`, `⌘1`, `⌘2`, `⌘3`
- Format specifiers and placeholders: `%@`, `%lld`, `%d`, `%1$@`, `%2$@`, `%2$lld`, `%%`
- Protocol constants, UPnP/SOAP identifiers, SF Symbol names, and internal debug log strings
- Keywords used solely for matching upstream NetEase Cloud Music / Sonos API container titles

## Punctuation & Plurals

- **Quotation marks**: Convert Chinese quotes (`「…」`, `“…”`) to standard English curly quotes (`“…”`).
- **Colons and parentheses**: Convert full-width punctuation (`：`, `（`, `）`, `，`) to standard ASCII punctuation (`:`, `(`, `)`, `,`) with appropriate spacing in English.
- **Ellipses**: Use the typographic ellipsis character `…` (`U+2026`).
- **Plurals**: Use String Catalog plural variations (`variations.plural`) for countable English nouns (e.g., `%lld song` for `one`, `%lld songs` for `other`).
