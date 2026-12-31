import SwiftUI

enum SettingsTab: String, Hashable, CaseIterable, Identifiable {
    case account
    case speaker
    case playback

    var id: String { rawValue }
}

@MainActor
@Observable
final class SettingsCoordinator {
    var selectedTab: SettingsTab = .account
}

struct SettingsView: View {
    @Bindable var store: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    @Bindable var coordinator: SettingsCoordinator

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var targetSpeakerID: String?
    @State private var isShowingQRLoginSheet = false
    @State private var qrLoginStartsInSwitchMode = false
    @State private var isShowingSignOutWebAlert = false
    @State private var isShowingDisconnectSonosAlert = false
    @ScaledMetric(relativeTo: .body) private var equalizerValueWidth: CGFloat = 32

    private var activeSpeaker: SonosSpeaker? {
        if let targetSpeakerID,
           let matched = store.speakers.first(where: { $0.id == targetSpeakerID }) {
            return matched
        }
        return store.selectedSpeaker ?? store.speakers.first
    }

    private var isEqualizerDefault: Bool {
        Int(store.bass.rounded()) == 0
            && Int(store.treble.rounded()) == 0
            && store.loudness
    }

    private var appVersionText: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }

    var body: some View {
        #if os(macOS)
        macSettingsBody
        #else
        iosSettingsBody
        #endif
    }

    // MARK: - macOS 原生设置窗口

    #if os(macOS)
    private var macSettingsBody: some View {
        TabView(selection: $coordinator.selectedTab) {
            Tab("账号", systemImage: "person.crop.circle", value: SettingsTab.account) {
                if coordinator.selectedTab == .account {
                    Form {
                        sonosMusicServiceSection
                        netEaseWebAccountSection
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Tab("音箱", systemImage: "hifispeaker", value: SettingsTab.speaker) {
                if coordinator.selectedTab == .speaker {
                    Form {
                        speakerPickerSection
                        equalizerSection
                        hardwareControlSection
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Tab(
                String(localized: "settings.tab.playback", defaultValue: "播放"),
                systemImage: "music.note",
                value: SettingsTab.playback
            ) {
                if coordinator.selectedTab == .playback {
                    Form {
                        streamQualitySection
                        playbackExperienceSection
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(settingsLifecycleModifier)
    }
    #endif

    // MARK: - iOS 原生设置页

    #if !os(macOS)
    private var iosSettingsBody: some View {
        NavigationStack {
            Form {
                sonosMusicServiceSection
                netEaseWebAccountSection
                speakerPickerSection
                equalizerSection
                hardwareControlSection
                streamQualitySection
                playbackExperienceSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
        .modifier(settingsLifecycleModifier)
    }
    #endif

    private var settingsLifecycleModifier: some ViewModifier {
        SettingsLifecycleModifier(
            targetSpeakerID: $targetSpeakerID,
            isShowingQRLoginSheet: $isShowingQRLoginSheet,
            qrLoginStartsInSwitchMode: $qrLoginStartsInSwitchMode,
            isShowingSignOutWebAlert: $isShowingSignOutWebAlert,
            isShowingDisconnectSonosAlert: $isShowingDisconnectSonosAlert,
            store: store,
            netEaseStore: netEaseStore,
            activeSpeaker: activeSpeaker
        )
    }

    // MARK: - 账号管理

    @ViewBuilder
    private var netEaseWebAccountSection: some View {
        if netEaseStore.isAuthorized {
            Section {
                if let account = netEaseStore.webAccountStore.account {
                    HStack(spacing: 12) {
                        if let avatarURL = account.avatarURL {
                            ArtworkView(
                                url: avatarURL,
                                cornerRadius: 16,
                                maxPixelSize: 128,
                                isCircular: true,
                                placeholderSymbol: "person.fill"
                            )
                            .id(avatarURL)
                            .frame(width: 32, height: 32)
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.nickname)
                                .font(.headline)
                                .lineLimit(1)
                            webSessionStatusLabel
                        }

                        Spacer()

                        #if os(macOS)
                        HStack(spacing: 8) {
                            Button("切换账号") {
                                qrLoginStartsInSwitchMode = true
                                isShowingQRLoginSheet = true
                            }

                            Button("退出登录", role: .destructive) {
                                isShowingSignOutWebAlert = true
                            }
                        }
                        #endif
                    }
                    .padding(.vertical, 2)

                    #if !os(macOS)
                    HStack(spacing: 12) {
                        Button("切换账号") {
                            qrLoginStartsInSwitchMode = true
                            isShowingQRLoginSheet = true
                        }
                        .frame(maxWidth: .infinity)

                        Divider()
                            .frame(height: 18)

                        Button("退出登录", role: .destructive) {
                            isShowingSignOutWebAlert = true
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                    #endif
                } else {
                    HStack(spacing: 12) {
                        netEaseServiceBadge

                        Text("网易云音乐")
                            .font(.body.weight(.medium))

                        Spacer()

                        Button("登录") {
                            qrLoginStartsInSwitchMode = false
                            isShowingQRLoginSheet = true
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("扩展功能授权")
            } footer: {
                if netEaseStore.webAccountStore.isSignedIn {
                    Text("用于管理歌单与喜爱的专辑。")
                } else {
                    Text("登录音乐服务账号，管理歌单与喜爱的专辑。")
                }
            }
        }
    }

    private var netEaseServiceBadge: some View {
        ZStack {
            Circle()
                .fill(Color(red: 0.90, green: 0.13, blue: 0.13))
            Image(.logoNeteaseCloudMusic)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .padding(3)
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var webSessionStatusLabel: some View {
        switch netEaseStore.webAccountStore.sessionValidity {
        case .valid, .unknown:
            EmptyView()
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在校验会话…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .invalid(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var sonosServiceDisplayUsername: String? {
        if let sonosNickname = netEaseStore.sonosServiceAccountNickname, !sonosNickname.isEmpty {
            return sonosNickname
        }
        if let webNickname = netEaseStore.webAccountStore.account?.nickname, !webNickname.isEmpty {
            return webNickname
        }
        return nil
    }

    private var sonosMusicServiceSection: some View {
        Section {
            HStack(spacing: 12) {
                netEaseServiceBadge

                VStack(alignment: .leading, spacing: 2) {
                    Text("网易云音乐")
                        .font(.body.weight(.medium))
                    if netEaseStore.isAuthorized, let username = sonosServiceDisplayUsername {
                        Text(username)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if netEaseStore.isAuthorized {
                        Text("已授权")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if netEaseStore.isAuthorizing {
                        Text("等待浏览器确认授权")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if netEaseStore.isAuthorized {
                    Button("退出授权", role: .destructive) {
                        isShowingDisconnectSonosAlert = true
                    }
                } else if netEaseStore.isAuthorizing {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Button("取消", role: .cancel) {
                            netEaseStore.cancelAuthorization()
                        }
                    }
                } else {
                    Button("连接") {
                        guard let speaker = activeSpeaker else { return }
                        Task {
                            await netEaseStore.startAuthorization(using: speaker) { url in
                                openURL(url)
                            }
                        }
                    }
                    .disabled(activeSpeaker == nil)
                }
            }
            .padding(.vertical, 2)

            if !netEaseStore.isAuthorized,
               let errorMessage = netEaseStore.errorMessage,
               !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Sonos 音乐服务")
        } footer: {
            if netEaseStore.isAuthorized {
                Text("用于通过 Sonos 内置音乐服务浏览音乐并直接在音箱上播放。")
            } else {
                Text("连接 Sonos 内置音乐服务，浏览音乐并直接在音箱上播放。")
            }
        }
    }

    // MARK: - 音箱设置

    @ViewBuilder
    private var speakerPickerSection: some View {
        Section {
            if store.speakers.isEmpty {
                LabeledContent("当前音箱") {
                    Text("未发现音箱")
                        .foregroundStyle(.secondary)
                }
            } else if store.speakers.count == 1, let onlySpeaker = activeSpeaker {
                LabeledContent("当前音箱") {
                    Text(onlySpeaker.name)
                }
            } else {
                Picker("目标音箱", selection: Binding(
                    get: { activeSpeaker?.id ?? "" },
                    set: { newID in
                        targetSpeakerID = newID
                    }
                )) {
                    ForEach(store.speakers) { speaker in
                        Text(speaker.name).tag(speaker.id)
                    }
                }
            }

            if let error = store.speakerSettingsError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") {
                        Task {
                            await store.loadSpeakerSettings(for: activeSpeaker)
                        }
                    }
                    .controlSize(.small)
                }
            }
        } header: {
            Text("音箱")
        }
    }

    private var equalizerSection: some View {
        Section {
            equalizerSliderRow(
                title: String(localized: "低频"),
                value: Binding(
                    get: { store.bass },
                    set: { store.updateBass($0, for: activeSpeaker) }
                ),
                onCommit: {
                    store.commitBass(store.bass, for: activeSpeaker)
                }
            )
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)

            equalizerSliderRow(
                title: String(localized: "高频"),
                value: Binding(
                    get: { store.treble },
                    set: { store.updateTreble($0, for: activeSpeaker) }
                ),
                onCommit: {
                    store.commitTreble(store.treble, for: activeSpeaker)
                }
            )
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)

            Toggle(isOn: Binding(
                get: { store.loudness },
                set: { store.setLoudness($0, for: activeSpeaker) }
            )) {
                Text("响度")
                Text("在低音量下自动增强低频与高频")
            }
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)
        } header: {
            HStack {
                Text("均衡器")
                if store.isLoadingSpeakerSettings {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer()
                Button("重置") {
                    store.resetEqualizer(for: activeSpeaker)
                }
                .buttonStyle(.borderless)
				.font(.callout.weight(.medium))
                .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings || isEqualizerDefault)
            }
        }
    }

    private var hardwareControlSection: some View {
        Section {
            Toggle("状态指示灯", isOn: Binding(
                get: { store.ledEnabled },
                set: { store.setLEDEnabled($0, for: activeSpeaker) }
            ))
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)

            Toggle("锁定机身触控按键", isOn: Binding(
                get: { store.buttonLockEnabled },
                set: { store.setButtonLockEnabled($0, for: activeSpeaker) }
            ))
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)
        } header: {
            Text("硬件控制")
        }
    }

    // MARK: - 播放与音质

    private var streamQualitySection: some View {
        Section {
            if !netEaseStore.isAuthorized {
                LabeledContent("网易云音质") {
                    Text("需先授权 Sonos 音乐服务")
                        .foregroundStyle(.secondary)
                }
            } else if activeSpeaker == nil {
                LabeledContent("网易云音质") {
                    Text("未连接音箱")
                        .foregroundStyle(.secondary)
                }
            } else if netEaseStore.isLoadingStreamQuality && netEaseStore.streamQuality == nil && netEaseStore.streamQualityActionTitle == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取当前音质设置…")
                        .foregroundStyle(.secondary)
                }
            } else if let currentQuality = netEaseStore.streamQuality {
                Toggle(isOn: Binding(
                    get: { currentQuality == .high },
                    set: { isHigh in
                        guard let speaker = activeSpeaker else { return }
                        let target: NetEaseStreamQuality = isHigh ? .high : .standard
                        Task {
                            await netEaseStore.switchStreamQuality(
                                to: target,
                                using: speaker,
                                nowPlayingResourceURI: store.nowPlaying.resourceURI
                            )
                        }
                    }
                )) {
                    Text("高品质音频")
                        .padding(.trailing, 20)
                        .overlay(alignment: .trailing) {
                            if netEaseStore.isSwitchingStreamQuality {
                                ProgressView()
									.controlSize(.small)
                                    .frame(width: 12, height: 12)
                            }
                        }
                }
                .disabled(netEaseStore.isSwitchingStreamQuality || netEaseStore.isLoadingStreamQuality)
            } else if let rawTitle = netEaseStore.streamQualityActionTitle, !rawTitle.isEmpty {
                LabeledContent("当前状态") {
                    Text(rawTitle)
                        .foregroundStyle(.secondary)
                }
                Button("切换音质") {
                    guard let speaker = activeSpeaker else { return }
                    Task {
                        await netEaseStore.switchStreamQuality(
                            using: speaker,
                            nowPlayingResourceURI: store.nowPlaying.resourceURI
                        )
                    }
                }
                .disabled(netEaseStore.isSwitchingStreamQuality || netEaseStore.isLoadingStreamQuality)
            } else {
                HStack(spacing: 8) {
                    Text(netEaseStore.streamQualityError ?? String(localized: "暂未获取到音质切换选项"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重新加载") {
                        guard let speaker = activeSpeaker else { return }
                        Task {
                            await netEaseStore.loadStreamQuality(
                                using: speaker,
                                nowPlayingResourceURI: store.nowPlaying.resourceURI
                            )
                        }
                    }
                    .controlSize(.small)
                }
            }

            if let error = netEaseStore.streamQualityError,
               netEaseStore.streamQuality != nil || netEaseStore.streamQualityActionTitle != nil {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("流媒体音质")
        } footer: {
            Text("音质偏好保存在网易云 Sonos 服务中，切换后将在下次切歌时生效。")
        }
    }

    private var playbackExperienceSection: some View {
        Section {
            Toggle("曲目交叉淡入淡出", isOn: Binding(
                get: { store.crossfadeEnabled },
                set: { store.setCrossfadeEnabled($0, for: activeSpeaker) }
            ))
            .disabled(activeSpeaker == nil || store.isLoadingSpeakerSettings)
        } header: {
            Text("播放体验")
        }
    }

    #if !os(macOS)
    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("应用名称", value: "SO!")
            LabeledContent("版本", value: appVersionText)
        }
    }
    #endif

    private func equalizerSliderRow(
        title: String,
        value: Binding<Double>,
        onCommit: @escaping () -> Void
    ) -> some View {
        let formattedValue = Self.formatEQValue(value.wrappedValue)
        return LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(
                    value: value,
                    in: -10...10,
                    neutralValue: 0,
                    label: {
                        Text(title)
                    },
                    ticks: {
                        SliderTick(0.0)
                    },
                    onEditingChanged: { editing in
                        if !editing {
                            value.wrappedValue = value.wrappedValue.rounded()
                            onCommit()
                        }
                    }
                )
                .labelsHidden()
                #if os(macOS)
                .frame(width: 180)
                #else
                .frame(maxWidth: 180)
                #endif
                .accessibilityLabel(title)
                .accessibilityValue(formattedValue)

                Text(formattedValue)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: equalizerValueWidth, alignment: .trailing)
            }
        }
    }

    private static func formatEQValue(_ value: Double) -> String {
        let intValue = Int(value.rounded())
        if intValue > 0 {
            return "+\(intValue)"
        }
        return "\(intValue)"
    }
}

private struct SettingsLifecycleModifier: ViewModifier {
    @Binding var targetSpeakerID: String?
    @Binding var isShowingQRLoginSheet: Bool
    @Binding var qrLoginStartsInSwitchMode: Bool
    @Binding var isShowingSignOutWebAlert: Bool
    @Binding var isShowingDisconnectSonosAlert: Bool
    @Bindable var store: PlayerStore
    @Bindable var netEaseStore: NetEaseMusicStore
    let activeSpeaker: SonosSpeaker?

    func body(content: Content) -> some View {
        content
            .task {
                if targetSpeakerID == nil {
                    targetSpeakerID = store.selectedSpeaker?.id ?? store.speakers.first?.id
                }
                guard !ProcessInfo.processInfo.isRunningForXcodePreviews else {
                    return
                }
                if netEaseStore.isAuthorized,
                   netEaseStore.webAccountStore.isSignedIn,
                   netEaseStore.webAccountStore.sessionValidity == .unknown {
                    netEaseStore.webAccountStore.validateSession()
                }
                await refreshAllSettings()
            }
            .onChange(of: activeSpeaker?.id) { _, _ in
                guard !ProcessInfo.processInfo.isRunningForXcodePreviews else {
                    return
                }
                Task {
                    await refreshAllSettings()
                }
            }
            .onChange(of: netEaseStore.isAuthorized) { _, isAuthorized in
                if isAuthorized {
                    if netEaseStore.webAccountStore.isSignedIn,
                       netEaseStore.webAccountStore.sessionValidity == .unknown {
                        netEaseStore.webAccountStore.validateSession()
                    }
                    Task {
                        if let speaker = activeSpeaker {
                            await netEaseStore.loadSonosServiceAccountNickname(using: speaker)
                            await netEaseStore.loadStreamQuality(
                                using: speaker,
                                nowPlayingResourceURI: store.nowPlaying.resourceURI
                            )
                        }
                    }
                }
            }
            .sheet(isPresented: $isShowingQRLoginSheet) {
                NetEaseQRLoginSheet(
                    webAccountStore: netEaseStore.webAccountStore,
                    isPresentedAsSheet: true,
                    startsInSwitchAccountMode: qrLoginStartsInSwitchMode
                )
            }
            .alert("退出网易云账号？", isPresented: $isShowingSignOutWebAlert) {
                Button("取消", role: .cancel) {}
                Button("退出登录", role: .destructive) {
                    netEaseStore.webAccountStore.signOut()
                }
            } message: {
                Text("退出后将无法在应用内向歌单添加或移除歌曲，已授权的 Sonos 播放不受影响。")
            }
            .alert("退出 Sonos 音乐服务授权？", isPresented: $isShowingDisconnectSonosAlert) {
                Button("取消", role: .cancel) {}
                Button("退出授权", role: .destructive) {
                    netEaseStore.disconnect()
                }
            } message: {
                Text("退出后需要重新完成网易云 Sonos 授权才能浏览和播放曲库。")
            }
    }

    private func refreshAllSettings() async {
        guard let speaker = activeSpeaker else { return }
        async let speakerTask: Void = store.loadSpeakerSettings(for: speaker)
        async let nicknameTask: Void = netEaseStore.loadSonosServiceAccountNickname(using: speaker)
        async let qualityTask: Void = netEaseStore.loadStreamQuality(
            using: speaker,
            nowPlayingResourceURI: store.nowPlaying.resourceURI
        )
        _ = await (speakerTask, nicknameTask, qualityTask)
    }
}

#if DEBUG
@MainActor
private func makePreviewSettingsPlayerStore() -> PlayerStore {
    let store = PlayerStore()
    let speaker = SonosSpeaker(id: "uuid:preview-sonos-one", name: "客厅 Sonos One", host: "192.168.1.20")
    store.speakers = [speaker]
    store.selectedSpeakerID = speaker.id
    store.bass = 2
    store.treble = -1
    store.loudness = true
    store.ledEnabled = true
    store.buttonLockEnabled = false
    store.crossfadeEnabled = true
    return store
}

#Preview("设置页（已授权与扩展授权）") {
    let store = makePreviewSettingsPlayerStore()
    let mockWebAccount = NetEaseWebCredentials(
        userID: "preview-user-001",
        nickname: "一稿过大师团团",
        avatarURL: Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg"),
        cookie: "preview-cookie",
        musicU: "preview-music-u",
        updatedAt: Date()
    )
    let netEaseStore = NetEaseMusicStore(
        webAccountStore: .preview(account: mockWebAccount)
    )
    netEaseStore.isAuthorized = true
    netEaseStore.sonosServiceAccountNickname = "一稿过大师团团"
    netEaseStore.streamQuality = .high

    let coordinator = SettingsCoordinator()
    return SettingsView(store: store, netEaseStore: netEaseStore, coordinator: coordinator)
}

#Preview("设置页（已授权未扩展授权）") {
    let store = makePreviewSettingsPlayerStore()
    let netEaseStore = NetEaseMusicStore(
        webAccountStore: .preview()
    )
    netEaseStore.isAuthorized = true
    netEaseStore.sonosServiceAccountNickname = "一稿过大师团团"
    netEaseStore.streamQuality = .high

    let coordinator = SettingsCoordinator()
    return SettingsView(store: store, netEaseStore: netEaseStore, coordinator: coordinator)
}

#Preview("设置页（未授权音乐服务）") {
    let store = makePreviewSettingsPlayerStore()
    let netEaseStore = NetEaseMusicStore(
        webAccountStore: .preview()
    )
    netEaseStore.isAuthorized = false

    let coordinator = SettingsCoordinator()
    return SettingsView(store: store, netEaseStore: netEaseStore, coordinator: coordinator)
}
#endif
