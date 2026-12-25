import SwiftUI

struct NetEaseMusicView: View {
    @Bindable var netEaseStore: NetEaseMusicStore
    let speaker: SonosSpeaker
    let favorites: [SonosFavorite]
    let onPlaybackStarted: (MusicServiceItem) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if !netEaseStore.isAuthorized {
                authorizationView
            } else {
                browserView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(speaker.id)-\(speaker.host)") {
            await netEaseStore.loadRootIfNeeded(using: speaker)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task {
                    await netEaseStore.pollAuthorizationImmediatelyIfNeeded()
                }
            }
        }
    }

    private var authorizationView: some View {
        VStack(spacing: 16) {
            if netEaseStore.isAuthorizing {
                #if os(iOS)
                let authDescription = String(localized: "请在刚打开的网易云音乐官方授权页面中选择一键授权或扫码确认，确认后返回本应用即可自动同步歌单。")
                #else
                let authDescription = String(localized: "请在刚打开的网易云音乐官方授权页面中点击“获取二维码”，使用手机网易云音乐扫码确认，确认后本应用会自动同步歌单。")
                #endif
                EmptyStateView(
                    String(localized: "等待浏览器确认授权"),
                    systemImage: "safari",
                    description: authDescription
                ) {
                    HStack(spacing: 12) {
                        if let url = netEaseStore.pendingAuthorizationURL {
                            Button("重新打开授权页") {
                                openURL(url)
                            }
                        }
                        Button("取消", role: .cancel) {
                            netEaseStore.cancelAuthorization()
                        }
                    }
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 4)
                }
            } else {
                EmptyStateView(
                    String(localized: "尚未关联网易云音乐"),
                    systemImage: "music.note.house",
                    description: netEaseStore.errorMessage ?? String(localized: "关联后即可直接浏览网易云音乐个人歌单与每日推荐，并一键推送给 Sonos 音箱播放。")
                ) {
                    Button("关联网易云音乐") {
                        Task {
                            await netEaseStore.startAuthorization(using: speaker) { url in
                                openURL(url)
                            }
                        }
                    }
                }
            }
        }
        .padding()
    }

    private var browserView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if netEaseStore.canNavigateBack {
                    Button {
                        Task {
                            await netEaseStore.navigateBack(using: speaker)
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .help("返回上一级")
                }

                Text(netEaseStore.currentFolderTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer()

                Button {
                    Task {
                        await netEaseStore.refreshCurrentFolder(using: speaker)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(netEaseStore.itemsLoadPhase.isLoading)
                .help("刷新当前目录")

                Menu {
                    if netEaseStore.canNavigateBack {
                        Button("返回根目录") {
                            Task {
                                await netEaseStore.navigateToRoot(using: speaker)
                            }
                        }
                    }
                    Button("解除网易云关联", role: .destructive) {
                        netEaseStore.disconnect()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if let errorMessage = netEaseStore.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                Divider()
            }

            if netEaseStore.items.isEmpty && netEaseStore.itemsLoadPhase.showsSkeletonWhenEmpty {
                List(MusicServiceItem.skeletonTracks(prefix: "skeleton-netease", count: 8)) { item in
                    rowView(for: item, isSkeleton: true)
                }
                .scrollDisabled(true)
                .skeletonLoading(accessibilityLabel: String(localized: "正在加载网易云目录"))
            } else if netEaseStore.items.isEmpty {
                EmptyStateView(
                    String(localized: "暂无内容"),
                    systemImage: "music.note.list",
                    description: String(localized: "当前目录下没有可显示的歌单或曲目。")
                )
            } else {
                List(netEaseStore.items) { item in
                    rowView(for: item)
                }
            }
        }
    }

    private func rowView(for item: MusicServiceItem, isSkeleton: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button {
                handlePrimaryTap(item)
            } label: {
                HStack(spacing: 12) {
                    if isSkeleton {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.quaternary)
                            .frame(width: 44, height: 44)
                    } else if item.artworkURL != nil {
                        ArtworkView(url: item.artworkURL, cornerRadius: 6, maxPixelSize: 132)
                            .frame(width: 44, height: 44)
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.quaternary)
                            .frame(width: 44, height: 44)
                            .overlay {
                                Image(systemName: item.isContainer ? "folder" : "music.note")
                                    .foregroundStyle(.secondary)
                            }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if !item.subtitle.isEmpty {
                            Text(item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if item.canPlay {
                Button {
                    triggerPlayback(for: item)
                } label: {
                    Image(systemName: "play.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在音箱上播放")
            }

            if item.isBrowsable {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func handlePrimaryTap(_ item: MusicServiceItem) {
        if item.isBrowsable {
            Task {
                await netEaseStore.openContainer(item, using: speaker)
            }
        } else if item.canPlay {
            triggerPlayback(for: item)
        }
    }

    private func triggerPlayback(for item: MusicServiceItem) {
        Task {
            let started = await netEaseStore.playItem(
                item,
                favorites: favorites,
                on: speaker
            )
            if started {
                onPlaybackStarted(item)
            }
        }
    }
}

#if DEBUG
#Preview("网易云目录浏览") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = true
    netEaseStore.items = [
        MusicServiceItem(
            id: "preview-ne-1",
            title: "每日歌曲推荐",
            subtitle: "根据你的听歌口味生成",
            artworkURL: nil,
            itemType: "playlist",
            isContainer: true,
            canPlay: true,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        ),
        MusicServiceItem(
            id: "preview-ne-2",
            title: "我创建的歌单",
            subtitle: "12 个歌单",
            artworkURL: nil,
            itemType: "collection",
            isContainer: true,
            canPlay: false,
            canEnumerate: true,
            durationSeconds: 0,
            mimeType: ""
        )
    ]

    return NetEaseMusicView(
        netEaseStore: netEaseStore,
        speaker: speaker,
        favorites: [],
        onPlaybackStarted: { _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 480)
    #endif
}

#Preview("尚未关联网易云") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = false
    netEaseStore.isAuthorizing = false

    return NetEaseMusicView(
        netEaseStore: netEaseStore,
        speaker: speaker,
        favorites: [],
        onPlaybackStarted: { _ in }
    )
    #if os(macOS)
    .frame(width: 420, height: 360)
    #endif
}
#endif
