import SwiftUI
import PurgeCore

struct ConfirmPurgeSheet: View {
    @Bindable var viewModel: AppViewModel
    let report: AppScanReport

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: viewModel.icon(for: report.app))
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Uninstall \(report.app.name)?")
                        .font(.title3.weight(.semibold))
                    Text("\(viewModel.selectedArtifactIDs.count) items · \(ByteFormat.string(viewModel.selectedBytes)) to reclaim")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Deletion Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Deletion Mode", selection: $viewModel.pendingDeletionMode) {
                    ForEach(DeletionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(viewModel.pendingDeletionMode == .permanent
                     ? "Files are permanently deleted immediately and cannot be recovered from Trash."
                     : "User-owned items are moved to Trash so you can restore them later.")
                    .font(.caption)
                    .foregroundStyle(viewModel.pendingDeletionMode == .permanent ? .red : .secondary)

                if viewModel.selectedRequiresAdmin && viewModel.pendingDeletionMode == .moveToTrash {
                    Label("Root-owned system files (/Library, receipts) are still removed permanently via the admin prompt.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                if !report.runningProcesses.isEmpty {
                    Label("Will quit \(report.runningProcesses.count) running process(es)", systemImage: "bolt.circle")
                        .font(.caption)
                }
                if viewModel.selectedRequiresAdmin {
                    Label("Will prompt once for administrator privileges", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                if viewModel.resetTCCForPurge && report.app.bundleID != nil {
                    Label("Will reset macOS privacy permissions (TCC)", systemImage: "hand.raised")
                        .font(.caption)
                }
                if viewModel.useHomebrewUninstall, let cask = report.app.homebrewCask {
                    Label("Will run brew uninstall --cask \(cask) first", systemImage: "shippingbox")
                        .font(.caption)
                }
                Toggle("Dry Run (simulate without deleting anything)", isOn: $viewModel.includeDryRun)
                    .font(.callout)
                    .padding(.top, 4)
            }

            Divider()

            HStack {
                Button("Cancel") {
                    viewModel.showConfirmSheet = false
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(role: viewModel.includeDryRun ? nil : .destructive) {
                    viewModel.startPurge()
                } label: {
                    Text(viewModel.includeDryRun
                         ? "Run Simulation"
                         : (viewModel.pendingDeletionMode == .permanent ? "Purge Permanently" : "Move to Trash & Clean"))
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.includeDryRun ? .accentColor : .red)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
    }
}

struct ConfirmOrphanPurgeSheet: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        let items = viewModel.selectedOrphanItems
        let total = items.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        VStack(alignment: .leading, spacing: 16) {
            Text("Clean \(items.count) Orphaned Leftover(s)?")
                .font(.title3.weight(.semibold))
            Text("Estimated space to reclaim: \(ByteFormat.string(total))")
                .font(.callout)
                .foregroundStyle(.secondary)

            Picker("Deletion Mode", selection: $viewModel.pendingDeletionMode) {
                ForEach(DeletionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Toggle("Dry Run (simulate without deleting anything)", isOn: $viewModel.includeDryRun)

            HStack {
                Button("Cancel") {
                    viewModel.showOrphanConfirmSheet = false
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(role: viewModel.includeDryRun ? nil : .destructive) {
                    viewModel.startOrphanPurge()
                } label: {
                    Text(viewModel.includeDryRun ? "Simulate Cleanup" : "Clean Selected")
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.includeDryRun ? .accentColor : .red)
            }
        }
        .padding(22)
        .frame(width: 430)
    }
}
