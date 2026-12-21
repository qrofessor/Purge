import Foundation

public enum PurgeStep: Int, CaseIterable, Identifiable, Sendable {
    case terminateProcesses = 0
    case unloadServices = 1
    case flushPreferences = 2
    case removeUserFiles = 3
    case privilegedCleanup = 4
    case postCleanup = 5
    case verify = 6

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .terminateProcesses: return "Quit app & helpers"
        case .unloadServices: return "Unload background jobs & login items"
        case .flushPreferences: return "Clear cfprefsd preferences cache"
        case .removeUserFiles: return "Remove user-level files"
        case .privilegedCleanup: return "Remove system files & receipts (Admin)"
        case .postCleanup: return "Reset permissions & Launch Services"
        case .verify: return "Verify removal"
        }
    }
}

public enum PurgeItemStatus: String, Codable, Sendable {
    case purged = "Purged"
    case trashed = "Moved to Trash"
    case simulated = "Dry Run"
    case skipped = "Skipped"
    case failed = "Failed"
}

public struct PurgeItemResult: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let label: String
    public let path: String
    public let kind: ArtifactKind
    public let scope: ArtifactScope
    public let status: PurgeItemStatus
    public let bytes: Int64
    public let detail: String?

    public init(
        id: String,
        label: String,
        path: String,
        kind: ArtifactKind,
        scope: ArtifactScope,
        status: PurgeItemStatus,
        bytes: Int64,
        detail: String? = nil
    ) {
        self.id = id
        self.label = label
        self.path = path
        self.kind = kind
        self.scope = scope
        self.status = status
        self.bytes = bytes
        self.detail = detail
    }
}

public struct PurgeEvent: Sendable {
    public enum Kind: Sendable {
        case stepStarted(PurgeStep)
        case stepCompleted(PurgeStep, detail: String?)
        case log(String)
        case finished(PurgeResult)
    }

    public let kind: Kind
    public let timestamp: Date

    public init(kind: Kind, timestamp: Date = Date()) {
        self.kind = kind
        self.timestamp = timestamp
    }
}

public struct PurgeResult: Codable, Sendable {
    public let appName: String
    public let bundleID: String?
    public let deletionMode: DeletionMode
    public let dryRun: Bool
    public let itemResults: [PurgeItemResult]
    public let freedBytes: Int64
    public let remainingPaths: [String]
    public let warnings: [String]
    public let elapsedSeconds: TimeInterval
    public let completedAt: Date

    public init(
        appName: String,
        bundleID: String?,
        deletionMode: DeletionMode,
        dryRun: Bool,
        itemResults: [PurgeItemResult],
        freedBytes: Int64,
        remainingPaths: [String],
        warnings: [String],
        elapsedSeconds: TimeInterval,
        completedAt: Date = Date()
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.deletionMode = deletionMode
        self.dryRun = dryRun
        self.itemResults = itemResults
        self.freedBytes = freedBytes
        self.remainingPaths = remainingPaths
        self.warnings = warnings
        self.elapsedSeconds = elapsedSeconds
        self.completedAt = completedAt
    }

    public var purgedCount: Int {
        itemResults.filter { $0.status == .purged || $0.status == .trashed || $0.status == .simulated }.count
    }

    public var failedCount: Int {
        itemResults.filter { $0.status == .failed }.count
    }

    public var skippedCount: Int {
        itemResults.filter { $0.status == .skipped }.count
    }

    public var failedItems: [PurgeItemResult] {
        itemResults.filter { $0.status == .failed }
    }

    public func formattedTextReport() -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let dateFormatter = ISO8601DateFormatter()

        var lines: [String] = [
            "Purge Report — \(appName)\(bundleID.map { " (\($0))" } ?? "")",
            "Completed: \(dateFormatter.string(from: completedAt))",
            "Mode: \(dryRun ? "Dry Run" : deletionMode.rawValue)",
            "Elapsed: \(String(format: "%.2fs", elapsedSeconds))",
            "Space freed: \(formatter.string(fromByteCount: freedBytes))",
            "Summary: \(purgedCount) succeeded, \(failedCount) failed, \(skippedCount) skipped",
            ""
        ]

        if !warnings.isEmpty {
            lines.append("Warnings:")
            for warning in warnings {
                lines.append("  - \(warning)")
            }
            lines.append("")
        }

        lines.append("Items:")
        for item in itemResults {
            let size = formatter.string(fromByteCount: item.bytes)
            let suffix = item.detail.map { " — \($0)" } ?? ""
            lines.append("  [\(item.status.rawValue)] \(item.path) (\(size))\(suffix)")
        }

        if !remainingPaths.isEmpty {
            lines.append("")
            lines.append("Still present after verification:")
            for path in remainingPaths {
                lines.append("  - \(path)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
