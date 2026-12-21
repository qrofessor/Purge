import SwiftUI
import PurgeCore

struct PurgeProgressSheet: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let result = viewModel.latestResult {
                resultHeader(result)
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.activePlan?.dryRun == true ? "Simulating Purge…" : "Purging \(viewModel.activePlan?.app.name ?? "App")…")
                            .font(.title3.weight(.semibold))
                        Text(viewModel.currentStep?.title ?? "Preparing…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                ForEach(PurgeStep.allCases) { step in
                    HStack(spacing: 8) {
                        stepIcon(for: step)
                            .frame(width: 18)
                        Text(step.title)
                            .font(.callout)
                            .foregroundStyle(viewModel.currentStep == step ? .primary : (viewModel.completedSteps[step] != nil ? .primary : .secondary))
                        Spacer()
                        if let detail = viewModel.completedSteps[step] {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Divider()

            if let result = viewModel.latestResult, !result.itemResults.isEmpty {
                List(result.itemResults) { item in
                    HStack(spacing: 8) {
                        Image(systemName: statusSymbol(item.status))
                            .foregroundStyle(statusColor(item.status))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(item.detail ?? item.path)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Text(item.status.rawValue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(statusColor(item.status))
                    }
                }
                .listStyle(.inset)
                .frame(height: 190)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(viewModel.purgeLogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 160)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }

            if let result = viewModel.latestResult, !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(result.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Divider()

            HStack {
                if let result = viewModel.latestResult {
                    Button("Export Report…") {
                        viewModel.exportReport()
                    }
                    if result.failedCount > 0 {
                        Button("Open Full Disk Access") {
                            viewModel.openFullDiskAccessSettings()
                        }
                        Button("Retry Failed") {
                            viewModel.retryFailedItems()
                        }
                    }
                }
                Spacer()
                Button("Done") {
                    viewModel.showProgressSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isPurging)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 580)
        .interactiveDismissDisabled(viewModel.isPurging)
    }

    private func resultHeader(_ result: PurgeResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: result.failedCount == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(result.failedCount == 0 ? .green : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.dryRun
                     ? "Dry Run Complete — Nothing Deleted"
                     : (result.failedCount == 0 ? "\(result.appName) Completely Purged" : "Completed with \(result.failedCount) Issue(s)"))
                    .font(.title3.weight(.semibold))
                Text("\(result.purgedCount) succeeded · \(result.failedCount) failed · \(result.skippedCount) skipped · \(ByteFormat.string(result.freedBytes)) · \(String(format: "%.2fs", result.elapsedSeconds))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func stepIcon(for step: PurgeStep) -> some View {
        if viewModel.completedSteps[step] != nil {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if viewModel.currentStep == step {
            ProgressView()
                .controlSize(.mini)
        } else {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        }
    }

    private func statusSymbol(_ status: PurgeItemStatus) -> String {
        switch status {
        case .purged, .trashed: return "checkmark.circle.fill"
        case .simulated: return "eye.circle.fill"
        case .skipped: return "minus.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func statusColor(_ status: PurgeItemStatus) -> Color {
        switch status {
        case .purged, .trashed: return .green
        case .simulated: return .blue
        case .skipped: return .orange
        case .failed: return .red
        }
    }
}
