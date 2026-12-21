import SwiftUI
import AppKit
import PurgeCore

@main
struct PurgeApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("Purge") {
            MainSplitView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    if viewModel.apps.isEmpty {
                        viewModel.loadApps()
                    }
                }
                .onOpenURL { url in
                    _ = viewModel.handleDroppedURLs([url])
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    viewModel.refreshFullDiskAccess()
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Refresh App List") {
                    viewModel.loadApps()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView(viewModel: viewModel)
        }
    }
}
