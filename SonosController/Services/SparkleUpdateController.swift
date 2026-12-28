#if os(macOS)
import AppKit
import Foundation
import Observation
import OSLog
#if canImport(Sparkle)
import Sparkle
#endif

/// 在主更新源与可选的中国大陆镜像源之间自动选择，并在网络出错时回退切换。
struct SparkleFeedRouter: Sendable {
    let primaryFeedURL: String?
    let mirrorFeedURL: String?
    private(set) var prefersMirror: Bool
    private(set) var hasRetriedAlternateFeed = false
    private(set) var hasPendingAlternateRetry = false

    init(
        primaryFeedURL: String? = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
        mirrorFeedURL: String? = Bundle.main.object(forInfoDictionaryKey: "SUChinaMirrorFeedURL") as? String,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) {
        self.primaryFeedURL = Self.normalizedHTTPSURL(primaryFeedURL)
        self.mirrorFeedURL = Self.normalizedHTTPSURL(mirrorFeedURL)
        self.prefersMirror = self.mirrorFeedURL != nil && Self.isChinaMainland(locale: locale, timeZone: timeZone)
    }

    var hasAlternateFeed: Bool {
        primaryFeedURL != nil && mirrorFeedURL != nil
    }

    var activeFeedURL: String? {
        if prefersMirror, let mirrorFeedURL {
            return mirrorFeedURL
        }
        return primaryFeedURL ?? mirrorFeedURL
    }

    mutating func beginManualCheck() {
        hasRetriedAlternateFeed = false
        hasPendingAlternateRetry = false
    }

    mutating func shouldSuppressErrorAndRetry(for error: Error) -> Bool {
        guard !hasRetriedAlternateFeed, fallbackOnNetworkError(error) else {
            return false
        }
        hasRetriedAlternateFeed = true
        hasPendingAlternateRetry = true
        return true
    }

    mutating func consumePendingAlternateRetry() -> Bool {
        if hasPendingAlternateRetry {
            hasPendingAlternateRetry = false
            return true
        }
        hasRetriedAlternateFeed = false
        return false
    }

    mutating func fallbackOnNetworkError(_ error: Error) -> Bool {
        guard Self.isNetworkError(error) else { return false }
        if !prefersMirror, mirrorFeedURL != nil {
            prefersMirror = true
            return true
        }
        if prefersMirror, primaryFeedURL != nil {
            prefersMirror = false
            return true
        }
        return false
    }

    private static func isNetworkError(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        var depth = 0
        while let nsError = current, depth < 8 {
            if nsError.domain == NSURLErrorDomain {
                return true
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return false
    }

    private static func normalizedHTTPSURL(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              url.host() != nil else {
            return nil
        }
        return trimmed
    }

    private static func isChinaMainland(locale: Locale, timeZone: TimeZone) -> Bool {
        if locale.region?.identifier.uppercased() == "CN" {
            return true
        }
        return ["Asia/Shanghai", "Asia/Chongqing", "Asia/Urumqi", "Asia/Harbin"].contains(timeZone.identifier)
    }
}

#if canImport(Sparkle)
private let sparkleUpdatesLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.leon.sonoscontroller",
    category: "Updates"
)

@MainActor
private final class SOStandardUserDriver: SPUStandardUserDriver {
    var onStartManualInstall: (() -> Void)?
    var shouldSuppressErrorAndRetry: ((any Error) -> Bool)?
    var onBeforeModalAlert: (() -> Void)?
    private var updateAvailableWindowController: UpdateAvailableWindowController?

    override func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        dismissUpdateInstallation()
        onBeforeModalAlert?()

        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let presentation = UpdateAvailablePresentation(
            latestVersion: appcastItem.displayVersionString,
            currentVersion: currentVersion,
            releaseNotesHTML: appcastItem.itemDescription,
            releaseNotesURL: appcastItem.releaseNotesURL,
            isDownloaded: state.stage != .notDownloaded,
            allowsSkip: !appcastItem.isCriticalUpdate
        )

        let controller = UpdateAvailableWindowController(presentation: presentation) { [weak self] decision in
            self?.updateAvailableWindowController = nil
            let choice: SPUUserUpdateChoice = switch decision {
            case .install: .install
            case .skip: .skip
            case .dismiss: .dismiss
            }
            reply(choice)
            guard choice == .install,
                  state.userInitiated,
                  state.stage == .notDownloaded else {
                return
            }
            let callback = self?.onStartManualInstall
            Task { @MainActor in
                callback?()
            }
        }
        updateAvailableWindowController = controller
        controller.present()
    }

    override func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        dismissUpdateInstallation()
        onBeforeModalAlert?()
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "已是最新版本")
        alert.informativeText = String(localized: "当前已是最新版本，无需更新。")
        alert.addButton(withTitle: String(localized: "好"))
        alert.runModal()
        acknowledgement()
    }

    override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let nsError = error as NSError
        sparkleUpdatesLogger.error("Sparkle update error: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) description=\(nsError.localizedDescription, privacy: .public)")
        if shouldSuppressErrorAndRetry?(error) == true {
            acknowledgement()
            return
        }
        dismissUpdateInstallation()
        onBeforeModalAlert?()
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "无法检查更新")
        alert.informativeText = String(localized: "暂时无法获取更新信息，请稍后再试。")
        alert.addButton(withTitle: String(localized: "好"))
        alert.runModal()
        acknowledgement()
    }

    override func showUpdateInFocus() {
        if let updateAvailableWindowController {
            updateAvailableWindowController.present()
            return
        }
        super.showUpdateInFocus()
    }

    override func dismissUpdateInstallation() {
        updateAvailableWindowController?.dismissWithoutCallback()
        updateAvailableWindowController = nil
        super.dismissUpdateInstallation()
    }
}

@MainActor
@Observable
final class SparkleUpdateController: NSObject, SPUUpdaterDelegate, @MainActor SPUStandardUserDriverDelegate {
    private static let fallbackReleasesURL = URL(string: "https://github.com/Leon-Black/SO/releases")!

    @ObservationIgnored private let onBeforePresentation: @MainActor () -> Void
    @ObservationIgnored private var router: SparkleFeedRouter
    @ObservationIgnored private let promptPolicy: AutomaticUpdatePromptPolicy
    @ObservationIgnored private var userDriver: SOStandardUserDriver!
    @ObservationIgnored private var updater: SPUUpdater!
    @ObservationIgnored private var permissionWindowController: UpdatePermissionWindowController?
    @ObservationIgnored private var canCheckForUpdatesObservation: NSKeyValueObservation?

    private(set) var isStarted = false
    private(set) var canCheckForUpdates = true

    init(
        router: SparkleFeedRouter = SparkleFeedRouter(),
        promptPolicy: AutomaticUpdatePromptPolicy = AutomaticUpdatePromptPolicy(),
        onBeforePresentation: @escaping @MainActor () -> Void = {}
    ) {
        self.router = router
        self.promptPolicy = promptPolicy
        self.onBeforePresentation = onBeforePresentation
        super.init()
        userDriver = SOStandardUserDriver(hostBundle: .main, delegate: self)
        updater = SPUUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: userDriver,
            delegate: self
        )
        userDriver.onStartManualInstall = { [weak self] in
            guard let self, self.promptPolicy.shouldPrompt(userInitiated: true) else { return }
            self.presentPermissionPrompt()
        }
        userDriver.shouldSuppressErrorAndRetry = { [weak self] error in
            self?.router.shouldSuppressErrorAndRetry(for: error) ?? false
        }
        userDriver.onBeforeModalAlert = { [weak self] in
            self?.onBeforePresentation()
        }
        do {
            try updater.start()
            isStarted = true
            canCheckForUpdates = updater.canCheckForUpdates
            canCheckForUpdatesObservation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                guard let value = change.newValue else { return }
                Task { @MainActor [weak self] in
                    self?.canCheckForUpdates = value
                }
            }
        } catch {
            isStarted = false
            canCheckForUpdates = true
            sparkleUpdatesLogger.error("Sparkle failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }

    func applyPermissionDecision(_ decision: UpdatePermissionDecision) {
        if let automaticChecks = decision.automaticChecksPreference {
            updater.automaticallyChecksForUpdates = automaticChecks
            updater.automaticallyDownloadsUpdates = false
        }
        if decision.suppressesFuturePrompts {
            promptPolicy.markPrompted()
        }
    }

    func checkForUpdates() {
        onBeforePresentation()
        NSApp.activate()
        guard isStarted else {
            NSWorkspace.shared.open(Self.fallbackReleasesURL)
            return
        }
        router.beginManualCheck()
        updater.checkForUpdates()
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        router.hasAlternateFeed ? router.activeFeedURL : nil
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if router.consumePendingAlternateRetry() {
            Task { @MainActor [weak self] in
                self?.updater.checkForUpdates()
            }
            return
        }
        if let error, updateCheck != .updates {
            _ = router.fallbackOnNetworkError(error)
        }
        guard updateCheck == .updates,
              promptPolicy.shouldPrompt(
                  userInitiated: true,
                  alreadyEnabled: updater.automaticallyChecksForUpdates
              ),
              let nsError = error as NSError?,
              nsError.domain == SUSparkleErrorDomain,
              nsError.code == Int(SUError.noUpdateError.rawValue) else {
            return
        }
        presentPermissionPrompt()
    }

    func standardUserDriverWillShowModalAlert() {
        onBeforePresentation()
        NSApp.activate()
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate else { return }
        onBeforePresentation()
        NSApp.activate()
    }

    private func presentPermissionPrompt() {
        onBeforePresentation()
        permissionWindowController?.close()
        let controller = UpdatePermissionWindowController { [weak self] decision in
            guard let self else { return }
            self.permissionWindowController = nil
            self.applyPermissionDecision(decision)
        }
        permissionWindowController = controller
        controller.present()
    }
}
#endif
#endif
