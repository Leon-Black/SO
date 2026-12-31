import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct NetEaseQRLoginSheet: View {
    @Bindable var webAccountStore: NetEaseWebAccountStore
    var isPresentedAsSheet: Bool = false
    var startsInSwitchAccountMode: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var isSwitchingAccount: Bool
    @State private var qrCGImage: CGImage?

    init(
        webAccountStore: NetEaseWebAccountStore,
        isPresentedAsSheet: Bool = false,
        startsInSwitchAccountMode: Bool = false
    ) {
        self.webAccountStore = webAccountStore
        self.isPresentedAsSheet = isPresentedAsSheet
        self.startsInSwitchAccountMode = startsInSwitchAccountMode
        self._isSwitchingAccount = State(initialValue: startsInSwitchAccountMode)
    }

    private var shouldShowQRFlow: Bool {
        !webAccountStore.isSignedIn || isSwitchingAccount
    }

    private var usesPopoverLayout: Bool {
        #if os(macOS)
        !isPresentedAsSheet
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if usesPopoverLayout {
                accountContent
                    .padding(shouldShowQRFlow ? 20 : 16)
                    .frame(width: shouldShowQRFlow ? 260 : 280)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                NavigationStack {
                    accountContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentMargins(.horizontal, 24, for: .scrollContent)
                        .contentMargins(.vertical, 16, for: .scrollContent)
                        .navigationTitle("账号")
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
                .presentationDetents(shouldShowQRFlow ? [.large] : [.medium])
//                .presentationDragIndicator(.invisible)
                #else
                .frame(width: 340, height: shouldShowQRFlow ? 420 : 320)
                #endif
            }
        }
        .onAppear {
            if !webAccountStore.isSignedIn || isSwitchingAccount {
                webAccountStore.startQRLogin()
            } else if webAccountStore.sessionValidity == .unknown {
                webAccountStore.validateSession()
            }
        }
        .onDisappear {
            webAccountStore.cancelQRLogin()
            if webAccountStore.isShowingLoginSheet {
                webAccountStore.isShowingLoginSheet = false
            }
        }
        .onChange(of: webAccountStore.qrURL, initial: true) { _, newURL in
            if let urlString = newURL?.absoluteString {
                qrCGImage = QRCodeImageRenderer.makeCGImage(from: urlString)
            } else {
                qrCGImage = nil
            }
        }
        .onChange(of: webAccountStore.account?.updatedAt) { oldDate, newDate in
            if isSwitchingAccount, newDate != nil, newDate != oldDate {
                isSwitchingAccount = false
            }
        }
    }

    @ViewBuilder
    private var accountContent: some View {
        if shouldShowQRFlow {
            qrLoginContent
        } else if let account = webAccountStore.account {
            signedInContent(account: account)
        }
    }

    // MARK: - 扫码登录视图

    @ViewBuilder
    private var qrLoginContent: some View {
        if usesPopoverLayout {
            qrLoginStack
        } else {
            ScrollView(.vertical) {
                qrLoginStack
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var qrLoginStack: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("扫码登录网易云音乐")
                    .font(.title3.weight(.semibold))
                Text("打开网易云音乐手机应用扫描下方二维码")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            qrCodeCard

            qrStatusSection

            #if os(iOS)
            Text("若仅使用当前手机，可先截屏保存二维码，在网易云音乐扫码确认后切回本应用。")
				.font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            #endif

            VStack(spacing: 10) {
                if case .expired = webAccountStore.qrStatus {
                    Button {
                        webAccountStore.startQRLogin()
                    } label: {
                        Label("刷新二维码", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else if case .failed = webAccountStore.qrStatus {
                    Button {
                        webAccountStore.startQRLogin()
                    } label: {
                        Label("重新获取二维码", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isSwitchingAccount, webAccountStore.account != nil {
                    Button("返回当前账号") {
                        isSwitchingAccount = false
                        webAccountStore.cancelQRLogin()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var qrCodeCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white)
                .shadow(color: .black.opacity(0.08), radius: 10, y: 4)

            if let qrCGImage {
                Image(decorative: qrCGImage, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .opacity(isQRDimmed ? 0.16 : 1)
            } else if case .failed = webAccountStore.qrStatus {
                Image(systemName: "qrcode")
                    .font(.system(size: 56))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
					.controlSize(.large)
            }

            if case .expired = webAccountStore.qrStatus {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title2)
                    Text("二维码已过期")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if case .verifying = webAccountStore.qrStatus {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在验证账号")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(width: 212, height: 212)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("网易云音乐登录二维码")
        .accessibilityValue(qrAccessibilityValue)
    }

    private var qrAccessibilityValue: String {
        switch webAccountStore.qrStatus {
        case .idle, .loading:
            String(localized: "正在生成二维码…")
        case .waiting:
            String(localized: "等待扫码…")
        case .scanned:
            String(localized: "已扫码，请在手机上确认登录")
        case .verifying:
            String(localized: "正在验证账号")
        case .expired:
            String(localized: "二维码已过期")
        case .failed(let message):
            message
        }
    }

    private var isQRDimmed: Bool {
        switch webAccountStore.qrStatus {
        case .expired, .verifying:
            true
        default:
            false
        }
    }

    @ViewBuilder
    private var qrStatusSection: some View {
        switch webAccountStore.qrStatus {
        case .idle, .loading:
            Text("正在生成二维码…")
                .font(.subheadline)
                .foregroundStyle(.secondary)

        case .waiting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("等待扫码…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .scanned(let nickname, let avatarURL):
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if avatarURL != nil {
                        ArtworkView(
                            url: avatarURL,
                            cornerRadius: 16,
                            maxPixelSize: 96,
                            isCircular: true,
                            placeholderSymbol: "person.fill"
                        )
                        .frame(width: 32, height: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let nickname, !nickname.isEmpty {
                            Text(nickname)
                                .font(.subheadline.weight(.semibold))
                        }
                        Text("已扫码，请在手机上点击确认登录")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

        case .verifying:
            Text("已确认扫码，正在获取账号资料…")
                .font(.subheadline)
                .foregroundStyle(.secondary)

        case .expired:
            Text("点击下方按钮获取新的登录二维码")
                .font(.subheadline)
                .foregroundStyle(.secondary)

        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - 已登录账号视图

    @ViewBuilder
    private func signedInContent(account: NetEaseWebCredentials) -> some View {
        if usesPopoverLayout {
            signedInStack(account: account)
        } else {
            ScrollView(.vertical) {
                signedInStack(account: account)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func signedInStack(account: NetEaseWebCredentials) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 4) {
                Image(.logoNeteaseCloudMusic)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)

                Text("网易云音乐")
                    .font(.callout)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                ArtworkView(
                    url: account.avatarURL,
                    cornerRadius: 32,
                    maxPixelSize: 200,
                    isCircular: true,
                    placeholderSymbol: "person.fill"
                )
                .frame(width: 64, height: 64)

                Text(account.nickname)
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .invalid(let message) = webAccountStore.sessionValidity {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("该账号用于直连网易云音乐服务，与 Sonos 播放授权相互独立，退出不会影响当前音箱播放。")
                .font(.body)
				.foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                Button {
                    isSwitchingAccount = true
                    webAccountStore.startQRLogin()
                } label: {
                    if case .invalid = webAccountStore.sessionValidity {
                        Label("重新扫码登录", systemImage: "qrcode")
                            .foregroundStyle(Color.primary)
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                    } else {
                        Label("切换账号", systemImage: "arrow.2.squarepath")
                            .foregroundStyle(Color.primary)
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                    }
                }

                Button {
                    webAccountStore.signOut()
                    webAccountStore.startQRLogin()
                } label: {
                    Label("退出当前账号", systemImage: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(Color.primary)
						.fontWeight(.medium)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum QRCodeImageRenderer {
    private static let context = CIContext()

    static func makeCGImage(from string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        return context.createCGImage(scaled, from: scaled.extent)
    }
}

extension View {
    /// 统一处理歌单详情、搜索结果与正在播放页的网易云操作报错弹窗（会话过期时引导重新扫码登录）。
    func netEaseActionErrorAlert(
        isPresented: Binding<Bool>,
        message: String,
        needsWebLogin: Binding<Bool>,
        webAccountStore: NetEaseWebAccountStore?,
        onBeforePromptLogin: (() -> Void)? = nil
    ) -> some View {
        alert("操作失败", isPresented: isPresented) {
            if needsWebLogin.wrappedValue, let webAccountStore {
                Button("重新扫码登录") {
                    needsWebLogin.wrappedValue = false
                    onBeforePromptLogin?()
                    webAccountStore.isShowingLoginSheet = true
                }
            }
            Button("确定", role: .cancel) {
                needsWebLogin.wrappedValue = false
            }
        } message: {
            Text(message)
        }
    }
}

#if DEBUG
#Preview("已授权账号") {
    let mockAccount = NetEaseWebCredentials(
        userID: "preview-user-001",
        nickname: "林屿",
        avatarURL: Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg"),
        cookie: "preview-cookie",
        musicU: "preview-music-u",
        updatedAt: Date()
    )
    #if os(iOS)
    Color.clear
        .sheet(isPresented: .constant(true)) {
            NetEaseQRLoginSheet(
                webAccountStore: .preview(account: mockAccount)
            )
        }
    #else
    NetEaseQRLoginSheet(
        webAccountStore: .preview(account: mockAccount)
    )
    #endif
}

#Preview("会话已失效") {
    let mockAccount = NetEaseWebCredentials(
        userID: "preview-user-001",
        nickname: "林屿",
        avatarURL: Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg"),
        cookie: "preview-cookie",
        musicU: "preview-music-u",
        updatedAt: Date()
    )
    let expiredMessage = NetEaseWebClientError.sessionExpired.localizedDescription
    #if os(iOS)
    Color.clear
        .sheet(isPresented: .constant(true)) {
            NetEaseQRLoginSheet(
                webAccountStore: .preview(
                    account: mockAccount,
                    sessionValidity: .invalid(expiredMessage)
                )
            )
        }
    #else
    NetEaseQRLoginSheet(
        webAccountStore: .preview(
            account: mockAccount,
            sessionValidity: .invalid(expiredMessage)
        )
    )
    #endif
}

#Preview("扫码登录") {
    #if os(iOS)
    Color.clear
        .sheet(isPresented: .constant(true)) {
            NetEaseQRLoginSheet(
                webAccountStore: .preview(
                    qrURL: URL(string: "https://music.163.com/login?codekey=preview-mock-key"),
                    qrStatus: .waiting
                )
            )
        }
    #else
    NetEaseQRLoginSheet(
        webAccountStore: .preview(
            qrURL: URL(string: "https://music.163.com/login?codekey=preview-mock-key"),
            qrStatus: .waiting
        )
    )
    #endif
}
#endif
