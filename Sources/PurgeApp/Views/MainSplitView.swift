import SwiftUI
import UniformTypeIdentifiers
import PurgeCore

struct MainSplitView: View {
    @Bindable var viewModel: AppViewModel
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            List(selection: $viewModel.sidebarSelection) {
                Section("Library") {
                    ForEach(SidebarDestination.allCases) { dest in
                        NavigationLink(value: dest) {
                            HStack {
                                Label(dest.rawValue, systemImage: dest.symbol)
                                Spacer()
                                let count = viewModel.sidebarCount(for: dest)
                                if count > 0 || dest != .orphans {
                                    Text("\(count)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                        }
                    }
                }

                Section("Quick Drop") {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Drop any .app here", systemImage: "arrow.down.app")
                            .font(.caption.weight(.medium))
                        Text("Inspect and purge apps outside /Applications too.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 220, max: 260)
            .toolbar {
                ToolbarItem {
                    Button {
                        if viewModel.sidebarSelection == .orphans {
                            viewModel.scanOrphans()
                        } else {
                            viewModel.loadApps()
                        }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh app list")
                }
            }
        } content: {
            if viewModel.sidebarSelection == .orphans {
                OrphansListPane(viewModel: viewModel)
                    .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 460)
            } else {
                appListPane
                    .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 460)
            }
        } detail: {
            if viewModel.sidebarSelection == .orphans {
                OrphansDetailPane(viewModel: viewModel)
            } else if let app = viewModel.selectedApp {
                AppDetailView(viewModel: viewModel, app: app)
            } else {
                emptyDetailState
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "arrow.down.app.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop .app bundle to inspect & purge")
                                .font(.title3.weight(.semibold))
                        }
                    }
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .sheet(isPresented: $viewModel.showConfirmSheet) {
            if let report = viewModel.activeReport {
                ConfirmPurgeSheet(viewModel: viewModel, report: report)
            }
        }
        .sheet(isPresented: $viewModel.showOrphanConfirmSheet) {
            ConfirmOrphanPurgeSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showProgressSheet) {
            PurgeProgressSheet(viewModel: viewModel)
        }
        .onChange(of: viewModel.sidebarSelection) { _, newValue in
            if newValue == .orphans && viewModel.orphanGroups.isEmpty && !viewModel.isScanningOrphans {
                viewModel.scanOrphans()
            }
        }
    }

    private var appListPane: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.statusBanner {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                    Text(banner)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        viewModel.statusBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
                Divider()
            }

            if viewModel.isLoadingApps && viewModel.apps.isEmpty {
                ProgressView("Scanning installed apps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredApps.isEmpty {
                ContentUnavailableView(
                    "No Matching Apps",
                    systemImage: "magnifyingglass",
                    description: Text(viewModel.searchText.isEmpty ? "No apps in this category." : "Try a different search term.")
                )
            } else {
                List(viewModel.filteredApps, selection: Binding(
                    get: { viewModel.selectedAppID },
                    set: { newID in
                        let app = viewModel.apps.first(where: { $0.id == newID })
                        viewModel.selectApp(app)
                    }
                )) { app in
                    AppRowView(app: app, icon: viewModel.icon(for: app))
                        .tag(app.id)
                }
                .listStyle(.inset)
            }
        }
        .searchable(text: $viewModel.searchText, placement: .toolbar, prompt: "Search apps or bundle IDs")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("Sort by", selection: $viewModel.sortOrder) {
                        ForEach(AppSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
    }

    private var emptyDetailState: some View {
        VStack(spacing: 14) {
            Image(systemName: "trash.circle")
                .font(.system(size: 56))
                .foregroundStyle(.secondary.opacity(0.6))
            Text("Select an app to inspect")
                .font(.title2.weight(.semibold))
            Text("Purge scans app bundles, caches, sandbox containers, Group Containers, preferences, LaunchAgents, LaunchDaemons, helper tools, receipts, and CLI symlinks — then lets you review every single path before removal.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var found = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            found = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                } else {
                    url = nil
                }
                if let url {
                    Task { @MainActor in
                        _ = viewModel.handleDroppedURLs([url])
                    }
                }
            }
        }
        return found
    }
}
