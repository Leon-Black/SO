import SwiftUI

@main
struct SonosControllerApp: App {
    @State private var store = PlayerStore()
    @State private var netEaseStore = NetEaseMusicStore()
    @State private var settingsCoordinator = SettingsCoordinator()
    @State private var commandRouter = KeyboardCommandRouter()
    @State private var toastStore = ToastStore()
    @State private var activeWindowCount = 0
    #if os(macOS) && canImport(Sparkle)
    @State private var updateController = SparkleUpdateController()
    #endif

    var body: some Scene {
        #if os(macOS)
        Window(Text(verbatim: "SO!"), id: "main") {
            mainContentView
                .frame(minHeight: 640)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 SO!") {
                    AboutPanelPresenter.show()
                }
            }
            #if canImport(Sparkle)
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    updateController.checkForUpdates()
                }
                .disabled(!updateController.canCheckForUpdates)
            }
            #endif
            PlayerCommands(store: store, router: commandRouter)
        }
        .defaultSize(width: 1048, height: 640)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(
                store: store,
                netEaseStore: netEaseStore,
                coordinator: settingsCoordinator
            )
            .environment(toastStore)
        }
        .windowResizability(.contentSize)
        #else
        WindowGroup {
            mainContentView
        }
        .commands {
            PlayerCommands(store: store, router: commandRouter)
        }
        #endif
    }

    private var mainContentView: some View {
        MainNavigationView(
            store: store,
            commandRouter: commandRouter,
            netEaseStore: netEaseStore
        )
        .environment(commandRouter)
        .environment(toastStore)
        .environment(settingsCoordinator)
        .task {
            guard !ProcessInfo.processInfo.isRunningForXcodePreviews else {
                return
            }
            let toastStore = self.toastStore
            store.onOperationError = { [weak toastStore] message in
                toastStore?.showError(message)
            }
            activeWindowCount += 1
            if activeWindowCount == 1 {
                store.start()
            }
        }
        .onDisappear {
            activeWindowCount = max(0, activeWindowCount - 1)
            if activeWindowCount == 0 {
                store.stop()
            }
        }
    }
}

extension ProcessInfo {
    var isRunningForXcodePreviews: Bool {
        environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            || environment["XCODE_RUNNING_FOR_PLAYGROUNDS"] == "1"
    }
}
