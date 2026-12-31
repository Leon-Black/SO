import SwiftUI

/// 点击“添加到歌单”瞬间锁定的歌曲快照，避免选歌单期间自动切歌导致误加新歌。
struct PlaylistPickerTarget: Identifiable, Equatable {
    let id = UUID()
    let item: MusicServiceItem
    let title: String
    let artist: String

    var displaySubtitle: String {
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedArtist.isEmpty {
            return title
        }
        return "\(title) — \(trimmedArtist)"
    }
}

struct PlaylistPickerPopoverView: View {
    let target: PlaylistPickerTarget
    let playlists: [NetEaseWebPlaylist]
    let isLoading: Bool
    var sheetColorScheme: ColorScheme? = nil
    let onSelectPlaylist: (NetEaseWebPlaylist) -> Void

    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var usesPopoverLayout: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass != .compact
        #endif
    }

    var body: some View {
        Group {
            if usesPopoverLayout {
                popoverContent
            } else {
                sheetContent
            }
        }
    }

    // MARK: - macOS / iPad 气泡浮层

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("添加到歌单")
                    .font(.headline)
                Text(target.displaySubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            if isLoading && playlists.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if playlists.isEmpty {
                Text("暂无自建歌单")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(playlists) { playlist in
                            PopoverPlaylistRow(playlist: playlist) {
                                onSelectPlaylist(playlist)
                            }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: playlists.count <= 6)
            }
        }
        .frame(width: 280)
        .environment(\.colorScheme, .dark)
        .presentationBackground {
            Rectangle()
				.fill(.ultraThinMaterial)
//                .overlay(Color.black.opacity(0.62))
        }
    }

    // MARK: - iPhone 半屏面板

    private var sheetContent: some View {
        NavigationStack {
            Group {
                if isLoading && playlists.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if playlists.isEmpty {
                    ContentUnavailableView(
                        "暂无自建歌单",
                        systemImage: "music.note.list"
                    )
                } else {
                    List {
                        Section {
                            ForEach(playlists) { playlist in
                                Button {
                                    onSelectPlaylist(playlist)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "music.note.list")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22)

                                        Text(playlist.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Spacer(minLength: 8)

                                        if playlist.trackCount > 0 {
                                            Text("\(playlist.trackCount) 首歌曲")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text(target.displaySubtitle)
                                .textCase(nil)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .navigationTitle("添加到歌单")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, sheetColorScheme ?? .light)
        .preferredColorScheme(sheetColorScheme)
        #endif
    }
}

private struct PopoverPlaylistRow: View {
    let playlist: NetEaseWebPlaylist
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "music.note.list")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)

                Text(playlist.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if playlist.trackCount > 0 {
                    Text("\(playlist.trackCount) 首歌曲")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.12) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

#if DEBUG
#Preview("歌单选择浮层") {
    let target = PlaylistPickerTarget(
        item: MusicServiceItem(
            id: "SONG:20260002",
            title: "夜晚城市漫步",
            subtitle: "苏晚晴",
            artist: "苏晚晴",
            album: "霓虹信件",
            artistID: nil,
            albumID: nil,
            artworkURL: nil,
            itemType: "track",
            isContainer: false,
            canPlay: true,
            canEnumerate: false,
            durationSeconds: 228,
            mimeType: "",
            isFavorite: false
        ),
        title: "夜晚城市漫步",
        artist: "苏晚晴"
    )
    let playlists = [
        NetEaseWebPlaylist(id: "pl-1", name: "深夜单曲循环", trackCount: 28, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-2", name: "周末公路歌单", trackCount: 42, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-3", name: "专注工作背景乐", trackCount: 15, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-4", name: "华语不流行", trackCount: 167, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-5", name: "人声爵士", trackCount: 563, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-6", name: "散懒情绪", trackCount: 7, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-7", name: "慢拍慢慢拍", trackCount: 14, isLikedSongs: false),
        NetEaseWebPlaylist(id: "pl-8", name: "清纯恋歌", trackCount: 13, isLikedSongs: false)
    ]

    ZStack {
        LinearGradient(
            colors: [
                Color(red: 0.42, green: 0.25, blue: 0.14),
                Color(red: 0.16, green: 0.13, blue: 0.18)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()

        PlaylistPickerPopoverView(
            target: target,
            playlists: playlists,
            isLoading: false,
            onSelectPlaylist: { _ in }
        )
        #if os(macOS)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
        .padding(32)
        #endif
    }
    .environment(\.colorScheme, .dark)
    #if os(macOS)
    .frame(width: 360, height: 420)
    #endif
}
#endif
