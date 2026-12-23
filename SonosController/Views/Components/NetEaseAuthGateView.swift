import SwiftUI

/// 统一的音箱连接与网易云音乐登录守卫容器，供 Home、Library 等一级页面复用。
struct NetEaseAuthGateView<Content: View>: View {
    @Bindable var playerStore: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let unauthorizedDescription: String
    @ViewBuilder let content: (SonosSpeaker) -> Content

    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let speaker = playerStore.selectedSpeaker {
                if !netEaseStore.isAuthorized {
                    unauthorizedView(using: speaker)
                } else {
                    content(speaker)
                }
            } else {
                noSpeakerView
            }
        }
    }

    private var noSpeakerView: some View {
        EmptyStateView(
            String(localized: "未连接音箱"),
            systemImage: "hifispeaker.2",
            description: playerStore.statusMessage ?? String(localized: "请确认本机与 Sonos 音箱在同一局域网内。")
        ) {
            Button("扫描局域网音箱") {
                Task {
                    await playerStore.scanSpeakers()
                }
            }
            .disabled(playerStore.isScanning)
        }
    }

    private func unauthorizedView(using speaker: SonosSpeaker) -> some View {
        Group {
            if netEaseStore.isAuthorizing {
                #if os(iOS)
                let authDescription = String(localized: "请在刚打开的网易云音乐官方授权页面中选择一键授权或扫码确认，确认后返回本应用即可自动同步内容。")
                #else
                let authDescription = String(localized: "请在刚打开的网易云音乐官方授权页面中点击“获取二维码”，使用手机网易云音乐扫码确认，确认后本应用会自动同步内容。")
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
                    String(localized: "尚未登录网易云音乐"),
                    systemImage: "music.note.house",
                    description: netEaseStore.errorMessage ?? unauthorizedDescription
                ) {
                    Button("登录网易云音乐") {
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
}

#if DEBUG
#Preview("未连接音箱") {
    let playerStore = PlayerStore()
    let netEaseStore = NetEaseMusicStore()

    NetEaseAuthGateView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        unauthorizedDescription: "登录后即可浏览网易云音乐内容并推送到 Sonos 音箱播放。"
    ) { _ in
        Text("已授权内容")
    }
    #if os(macOS)
    .frame(width: 560, height: 360)
    #endif
}

#Preview("尚未登录网易云") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = false
    netEaseStore.isAuthorizing = false

    return NetEaseAuthGateView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        unauthorizedDescription: "登录后即可浏览网易云音乐内容并推送到 Sonos 音箱播放。"
    ) { _ in
        Text("已授权内容")
    }
    #if os(macOS)
    .frame(width: 560, height: 360)
    #endif
}

#Preview("等待授权确认") {
    let speaker = SonosSpeaker(id: "uuid:preview-speaker", name: "客厅 Sonos", host: "192.168.1.20")
    let playerStore = PlayerStore()
    playerStore.speakers = [speaker]
    playerStore.selectedSpeakerID = speaker.id

    let netEaseStore = NetEaseMusicStore()
    netEaseStore.isAuthorized = false
    netEaseStore.isAuthorizing = true
    netEaseStore.pendingAuthorizationURL = URL(string: "https://music.163.com")

    return NetEaseAuthGateView(
        playerStore: playerStore,
        netEaseStore: netEaseStore,
        unauthorizedDescription: "登录后即可浏览网易云音乐内容并推送到 Sonos 音箱播放。"
    ) { _ in
        Text("已授权内容")
    }
    #if os(macOS)
    .frame(width: 560, height: 360)
    #endif
}
#endif
