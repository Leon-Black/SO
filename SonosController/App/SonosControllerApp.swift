import SwiftUI

@main
struct SonosControllerApp: App {
    @State private var store = PlayerStore()
    @State private var commandRouter = KeyboardCommandRouter()
    @State private var toastStore = ToastStore()
    @State private var activeWindowCount = 0

    var body: some Scene {
        #if os(macOS)
        Window(Text(verbatim: "SO!"), id: "main") {
            mainContentView
                .frame(minHeight: 640)
        }
        .commands {
            PlayerCommands(store: store, router: commandRouter)
        }
        .defaultSize(width: 1048, height: 640)
        .windowResizability(.contentMinSize)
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
        MainNavigationView(store: store, commandRouter: commandRouter)
            .environment(commandRouter)
            .environment(toastStore)
            .task {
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
