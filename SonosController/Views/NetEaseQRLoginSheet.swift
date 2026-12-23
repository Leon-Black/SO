import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct NetEaseQRLoginSheet: View {
    @Bindable var webAccountStore: NetEaseWebAccountStore
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var isSwitchingAccount = false
    @State private var qrCGImage: CGImage?

    private var shouldShowQRFlow: Bool {
        !webAccountStore.isSignedIn || isSwitchingAccount
    }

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
                accountContent
                    .padding(20)
                    .frame(width: 320)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                NavigationStack {
                    accountContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(24)
                        .navigationTitle("网易云账号")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") {
                                    dismiss()
                                }
                            }
                        }
                }
            }
        }
        .onAppear {
            if !webAccountStore.isSignedIn {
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
                .font(.footnote)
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
            Label("正在生成二维码…", systemImage: "ellipsis.circle")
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

    private func signedInContent(account: NetEaseWebCredentials) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                ArtworkView(
                    url: account.avatarURL,
                    cornerRadius: 40,
                    maxPixelSize: 200,
                    isCircular: true,
                    placeholderSymbol: "person.fill"
                )
                .frame(width: 80, height: 80)

                VStack(spacing: 4) {
                    Text(account.nickname)
                        .font(.title3.weight(.semibold))
                    Text("用户编号：\(account.userID)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                sessionValidityBadge
            }
            .padding(.top, 8)

            Text("该账号用于直连网易云音乐服务，与 Sonos 播放授权相互独立，退出不会影响当前音箱播放。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            if !usesPopoverLayout {
                Spacer(minLength: 0)
            }

            VStack(spacing: 10) {
                Button {
                    webAccountStore.validateSession()
                } label: {
                    Label("检查登录状态", systemImage: "checkmark.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(webAccountStore.sessionValidity == .checking)

                Button {
                    isSwitchingAccount = true
                    webAccountStore.startQRLogin()
                } label: {
                    Label("重新扫码切换账号", systemImage: "qrcode")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    webAccountStore.signOut()
                    webAccountStore.startQRLogin()
                } label: {
                    Label("退出当前账号", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var sessionValidityBadge: some View {
        switch webAccountStore.sessionValidity {
        case .unknown:
            Label("已保存在系统钥匙串", systemImage: "key.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)

        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在检查登录状态…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

        case .valid:
            Label("登录状态有效", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.green)

        case .invalid(let message):
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        }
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

#if DEBUG
#Preview("扫码登录") {
    NetEaseQRLoginSheet(webAccountStore: NetEaseWebAccountStore())
}
#endif
