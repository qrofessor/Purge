import SwiftUI
import PurgeCore

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        Form {
            Section("Deletion Defaults") {
                Picker("Default Mode", selection: $viewModel.defaultDeletionMode) {
                    ForEach(DeletionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Toggle("Default to Dry Run (simulate before deleting)", isOn: $viewModel.defaultDryRun)
                Toggle("Reset TCC privacy permissions by default", isOn: $viewModel.defaultResetTCC)
            }

            Section("Discovery Options") {
                Toggle("Scan dotfiles (~/.app, ~/.config/<app>)", isOn: $viewModel.scanDotfiles)
                Toggle("Inspect installer receipts (pkgutil)", isOn: $viewModel.scanReceipts)
                Toggle("Look up Keychain item metadata (never displays secrets, unchecked by default)", isOn: $viewModel.scanKeychain)
            }

            Section("Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Full Disk Access")
                        Text(viewModel.fullDiskAccessStatus == .granted
                             ? "Granted — Purge can inspect protected containers."
                             : "Limited — grant access to scan Group Containers & Daemon Containers.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open System Settings") {
                        viewModel.openFullDiskAccessSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 340)
    }
}
