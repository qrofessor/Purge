import SwiftUI
import PurgeCore

struct AppDetailView: View {
    @Bindable var viewModel: AppViewModel
    let app: InstalledApp

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if viewModel.fullDiskAccessStatus == .limited {
                fdaBanner
                Divider()
            }

            if viewModel.isScanningApp {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Scanning leftovers, LaunchAgents, receipts, and running helpers…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let report = viewModel.activeReport {
                reportContent(report)
            } else {
                ContentUnavailableView("Ready to Scan", systemImage: "sparkle.magnifyingglass")
            }

            Divider()
            bottomActionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: viewModel.icon(for: app))
                .resizable()
                .interpolation(.high)
                .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(app.name)
                        .font(.title2.weight(.semibold))
                    if app.isRunning {
                        BadgePill(text: "Running", color: .green, systemImage: "bolt.fill")
                    }
                    if let cask = app.homebrewCask {
                        BadgePill(text: "brew: \(cask)", color: .orange, systemImage: "shippingbox.fill")
                    }
                    if app.isUninstallBlocked {
                        BadgePill(text: "Protected", color: .red, systemImage: "lock.fill")
                    }
                }

                Text([
                    app.displayVersion,
                    app.bundleID,
                    app.teamID.map { "Team \($0)" }
                ].compactMap { $0 }.joined(separator: "  ·  "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

                Text(app.bundleURL.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    viewModel.revealInFinder(app.bundleURL.path)
                } label: {
                    Image(systemName: "folder")
                }
                .help("Reveal in Finder")

                Button {
                    viewModel.rescanSelectedApp()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Rescan leftovers")
                .disabled(viewModel.isScanningApp)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.bar)
    }

    private var fdaBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Limited Disk Access — some sandboxed leftovers may be hidden")
                    .font(.caption.weight(.semibold))
                Text("Grant Full Disk Access to Purge in System Settings so it can inspect Group Containers & Daemon Containers.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") {
                viewModel.openFullDiskAccessSettings()
            }
            .controlSize(.small)
            Button("Re-check") {
                viewModel.refreshFullDiskAccess()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
    }

    private func reportContent(_ report: AppScanReport) -> some View {
        List {
            if !report.sharedVendorSiblings.isEmpty {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shared vendor apps detected")
                                .font(.callout.weight(.semibold))
                            Text("Other apps from the same vendor are installed (\(report.sharedVendorSiblings.joined(separator: ", "))). Vendor-level folders are unchecked by default to protect shared data.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if !report.runningProcesses.isEmpty || !report.loginItems.isEmpty || !report.systemExtensions.isEmpty {
                Section("Active Runtime & Extensions") {
                    if !report.runningProcesses.isEmpty {
                        Label(
                            "\(report.runningProcesses.count) running process(es) will be quit before removal",
                            systemImage: "bolt.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.green)
                    }
                    if !report.loginItems.isEmpty {
                        Label(
                            "\(report.loginItems.count) legacy login item(s) will be removed",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.caption)
                        .foregroundStyle(.blue)
                    }
                    if !report.systemExtensions.isEmpty {
                        Label(
                            "\(report.systemExtensions.count) macOS System Extension(s) found — deactivate via the app before removing",
                            systemImage: "puzzlepiece.extension.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
            }

            let sections = ArtifactSection.allCases.compactMap { section -> (ArtifactSection, [ArtifactItem])? in
                let rows = report.artifacts.filter { $0.displaySection == section }
                return rows.isEmpty ? nil : (section, rows)
            }

            ForEach(sections, id: \.0.id) { section, items in
                Section {
                    ForEach(items) { item in
                        ArtifactRowView(
                            item: item,
                            isSelected: viewModel.selectedArtifactIDs.contains(item.id),
                            onToggle: { viewModel.toggleArtifact(item) },
                            onReveal: { viewModel.revealInFinder(item.path) }
                        )
                    }
                } header: {
                    HStack {
                        Text(section.rawValue)
                        Spacer()
                        let secBytes = items.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
                        Text("\(items.count) item(s) · \(ByteFormat.string(secBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Additional Cleanup Options") {
                if app.bundleID != nil {
                    Toggle("Reset macOS privacy permissions (TCC: Camera, Mic, Accessibility, FDA)", isOn: $viewModel.resetTCCForPurge)
                        .font(.callout)
                }
                if let cask = app.homebrewCask {
                    Toggle("Uninstall via Homebrew cask ('brew uninstall --cask \(cask)') first", isOn: $viewModel.useHomebrewUninstall)
                        .font(.callout)
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            if let report = viewModel.activeReport {
                HStack(spacing: 6) {
                    Button("Recommended") { viewModel.applySelectionPreset(.recommended) }
                    Button("All Safe") { viewModel.applySelectionPreset(.allSafe) }
                    Button("None") { viewModel.applySelectionPreset(.none) }
                }
                .controlSize(.small)

                Divider().frame(height: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(viewModel.selectedArtifactIDs.count) of \(report.artifacts.count) selected  ·  \(ByteFormat.string(viewModel.selectedBytes))")
                        .font(.callout.weight(.medium).monospacedDigit())
                    Text(viewModel.selectedRequiresAdmin
                         ? "Includes system items (1 admin password prompt)"
                         : "Scanned in \(String(format: "%.2fs", report.scanDuration)) · No admin prompt needed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(role: .destructive) {
                viewModel.prepareAndShowConfirm()
            } label: {
                Label("Uninstall & Purge…", systemImage: "trash.fill")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(app.isUninstallBlocked || viewModel.selectedArtifactIDs.isEmpty || viewModel.isScanningApp)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

struct ArtifactRowView: View {
    let item: ArtifactItem
    let isSelected: Bool
    let onToggle: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in onToggle() }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .disabled(item.isReadOnly)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    BadgePill(
                        text: item.confidence.label,
                        color: item.confidence == .high ? .blue : (item.confidence == .medium ? .teal : .orange)
                    )
                    if item.requiresAdmin && !item.isReadOnly {
                        BadgePill(text: "Admin", color: .purple, systemImage: "lock.fill")
                    }
                    if item.isSymlink {
                        BadgePill(text: "Symlink", color: .gray, systemImage: "link")
                    }
                }
                Text(item.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(item.isReadOnly ? (item.readOnlyNote ?? item.matchReason) : item.matchReason)
                    .font(.caption2)
                    .foregroundStyle(item.isReadOnly ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Text(item.kind == .receipt || item.kind == .keychainItem ? item.kind.rawValue : ByteFormat.string(item.sizeBytes ?? 0))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contextMenu {
            if item.kind != .keychainItem && !item.isReadOnly {
                Button("Reveal in Finder") {
                    onReveal()
                }
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.path, forType: .string)
            }
        }
    }
}

struct BadgePill: View {
    let text: String
    let color: Color
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(color.opacity(0.14), in: Capsule())
    }
}
