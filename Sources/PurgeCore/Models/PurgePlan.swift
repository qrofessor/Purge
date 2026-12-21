import Foundation

public enum DeletionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case permanent = "Permanent Delete"
    case moveToTrash = "Move to Trash"

    public var id: String { rawValue }
}

public struct AppScanReport: Sendable {
    public let app: InstalledApp
    public let artifacts: [ArtifactItem]
    public let runningProcesses: [RunningProcessInfo]
    public let loginItems: [LoginItemInfo]
    public let systemExtensions: [SystemExtensionInfo]
    public let sharedVendorSiblings: [String]
    public let scanDuration: TimeInterval

    public init(
        app: InstalledApp,
        artifacts: [ArtifactItem],
        runningProcesses: [RunningProcessInfo],
        loginItems: [LoginItemInfo],
        systemExtensions: [SystemExtensionInfo],
        sharedVendorSiblings: [String],
        scanDuration: TimeInterval
    ) {
        self.app = app
        self.artifacts = artifacts
        self.runningProcesses = runningProcesses
        self.loginItems = loginItems
        self.systemExtensions = systemExtensions
        self.sharedVendorSiblings = sharedVendorSiblings
        self.scanDuration = scanDuration
    }

    public var defaultSelectedIDs: Set<String> {
        Set(artifacts.filter(\.isSelectedByDefault).map(\.id))
    }

    public var totalBytes: Int64 {
        artifacts.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }
}

public struct PurgePlan: Sendable {
    public let app: InstalledApp
    public let selectedArtifacts: [ArtifactItem]
    public let runningProcesses: [RunningProcessInfo]
    public let loginItems: [LoginItemInfo]
    public let systemExtensions: [SystemExtensionInfo]
    public let deletionMode: DeletionMode
    public let dryRun: Bool
    public let resetTCC: Bool
    public let useHomebrewUninstall: Bool
    public let flushPreferences: Bool
    public let unregisterLaunchServices: Bool

    public init(
        app: InstalledApp,
        selectedArtifacts: [ArtifactItem],
        runningProcesses: [RunningProcessInfo] = [],
        loginItems: [LoginItemInfo] = [],
        systemExtensions: [SystemExtensionInfo] = [],
        deletionMode: DeletionMode = .permanent,
        dryRun: Bool = false,
        resetTCC: Bool = true,
        useHomebrewUninstall: Bool = true,
        flushPreferences: Bool = true,
        unregisterLaunchServices: Bool = true
    ) {
        self.app = app
        self.selectedArtifacts = selectedArtifacts
        self.runningProcesses = runningProcesses
        self.loginItems = loginItems
        self.systemExtensions = systemExtensions
        self.deletionMode = deletionMode
        self.dryRun = dryRun
        self.resetTCC = resetTCC
        self.useHomebrewUninstall = useHomebrewUninstall
        self.flushPreferences = flushPreferences
        self.unregisterLaunchServices = unregisterLaunchServices
    }

    public var requiresAdminPrompt: Bool {
        selectedArtifacts.contains { !$0.isReadOnly && $0.requiresAdmin && $0.kind != .keychainItem }
    }

    public var estimatedBytes: Int64 {
        selectedArtifacts.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }
}
