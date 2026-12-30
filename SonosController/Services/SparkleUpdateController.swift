#if os(macOS)
import AppKit
import Foundation
import Observation
import OSLog
#if canImport(Sparkle)
import Sparkle

private let sparkleUpdatesLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.leon.sonoscontroller",
    category: "Updates"
)

@MainActor
private final class SOStandardUserDriver: SPUStandardUserDriver {
    var onStartManualInstall: (() -> Void)?
    private var updateAvailableWindowController: UpdateAvailableWindowController?

    override func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        dismissUpdateInstallation()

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
        dismissUpdateInstallation()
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

    @ObservationIgnored private let promptPolicy: AutomaticUpdatePromptPolicy
    @ObservationIgnored private var userDriver: SOStandardUserDriver!
    @ObservationIgnored private var updater: SPUUpdater!
    @ObservationIgnored private var permissionWindowController: UpdatePermissionWindowController?
    @ObservationIgnored private var canCheckForUpdatesObservation: NSKeyValueObservation?

    private(set) var isStarted = false
    private(set) var canCheckForUpdates = true

    init(promptPolicy: AutomaticUpdatePromptPolicy = AutomaticUpdatePromptPolicy()) {
        self.promptPolicy = promptPolicy
        super.init()
        guard !ProcessInfo.processInfo.isRunningForXcodePreviews else {
            isStarted = false
            canCheckForUpdates = false
            return
        }
        userDriver = SOStandardUserDriver(hostBundle: .main, delegate: self)
        updater = SPUUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: userDriver,
            delegate: self
        )
        userDriver.onStartManualInstall = { [weak self] in
            guard let self,
                  self.promptPolicy.shouldPrompt(
                      userInitiated: true,
                      alreadyEnabled: self.updater.automaticallyChecksForUpdates
                  ) else {
                return
            }
            self.presentPermissionPrompt()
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
        if let updater, let automaticChecks = decision.automaticChecksPreference {
            updater.automaticallyChecksForUpdates = automaticChecks
            updater.automaticallyDownloadsUpdates = false
        }
        if decision.suppressesFuturePrompts {
            promptPolicy.markPrompted()
        }
    }

    func checkForUpdates() {
        NSApp.activate()
        guard isStarted else {
            NSWorkspace.shared.open(Self.fallbackReleasesURL)
            return
        }
        updater.checkForUpdates()
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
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
        NSApp.activate()
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate else { return }
        NSApp.activate()
    }

    private func presentPermissionPrompt() {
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
