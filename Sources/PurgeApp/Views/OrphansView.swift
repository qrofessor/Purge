import SwiftUI
import PurgeCore

struct OrphansListPane: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        Group {
            if viewModel.isScanningOrphans {
                ProgressView("Scanning ~/Library for orphaned leftovers…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.orphanGroups.isEmpty {
                ContentUnavailableView(
                    "No Orphans Found",
                    systemImage: "sparkles",
                    description: Text("No unmatched reverse-DNS leftovers were found in ~/Library.")
                )
            } else {
                List(viewModel.orphanGroups) { group in
                    let groupIDs = Set(group.items.map(\.id))
                    let allSelected = groupIDs.isSubset(of: viewModel.selectedOrphanIDs)
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { allSelected },
                            set: { _ in viewModel.toggleOrphanGroup(group) }
                        )) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.inferredName)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text("\(group.inferredBundleID) · \(group.items.count) item(s)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(ByteFormat.string(group.totalSizeBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
    }
}

struct OrphansDetailPane: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Orphaned Leftovers")
                        .font(.title2.weight(.semibold))
                    Text("Unmatched files in ~/Library that don't correspond to any installed app. Review carefully before deleting.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Rescan") {
                    viewModel.scanOrphans()
                }
                .disabled(viewModel.isScanningOrphans)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(.bar)

            Divider()

            if viewModel.orphanGroups.isEmpty {
                ContentUnavailableView(
                    viewModel.isScanningOrphans ? "Scanning…" : "All Clean",
                    systemImage: "tray",
                    description: Text("Items from apps still installed or Apple system services are excluded automatically.")
                )
            } else {
                List {
                    ForEach(viewModel.orphanGroups) { group in
                        Section {
                            ForEach(group.items) { item in
                                ArtifactRowView(
                                    item: item,
                                    isSelected: viewModel.selectedOrphanIDs.contains(item.id),
                                    onToggle: { viewModel.toggleOrphanItem(item) },
                                    onReveal: { viewModel.revealInFinder(item.path) }
                                )
                            }
                        } header: {
                            HStack {
                                Text("\(group.inferredName) (\(group.inferredBundleID))")
                                Spacer()
                                Text(ByteFormat.string(group.totalSizeBytes))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            Divider()

            HStack {
                let selected = viewModel.selectedOrphanItems
                let total = selected.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
                Text("\(selected.count) item(s) selected · \(ByteFormat.string(total))")
                    .font(.callout.weight(.medium).monospacedDigit())
                Spacer()
                Button("Clear Selection") {
                    viewModel.selectedOrphanIDs = []
                }
                .disabled(selected.isEmpty)

                Button(role: .destructive) {
                    viewModel.showOrphanConfirmSheet = true
                } label: {
                    Label("Clean Selected…", systemImage: "trash.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selected.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }
}
