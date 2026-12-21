import Foundation
import AppKit
import Observation
import PurgeCore
import UniformTypeIdentifiers

public enum SidebarDestination: String, CaseIterable, Identifiable, Hashable {
    case allApps = "All Apps"
    case running = "Running"
    case large = "Large (500 MB+)"
    case homebrew = "Homebrew Casks"
    case orphans = "Orphaned Leftovers"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .allApps: return "square.grid.2x2"
        case .running: return "bolt.circle"
        case .large: return "internaldrive"
        case .homebrew: return "shippingbox"
        case .orphans: return "tray.full"
        }
    }
}

public enum AppSortOrder: String, CaseIterable, Identifiable {
    case name = "Name"
    case size = "Size"
    case lastUsed = "Last Used"
    case installDate = "Date Installed"

    public var id: String { rawValue }
}

@Observable
@MainActor
public final class AppViewModel {
    // Catalog
    public var apps: [InstalledApp] = []
    public var isLoadingApps = false
    public var searchText = ""
    public var sidebarSelection: SidebarDestination = .allApps
    public var sortOrder: AppSortOrder = .name
    public var selectedAppID: String?

    // Active app inspection
    public var activeReport: AppScanReport?
    public var isScanningApp = false
    public var selectedArtifactIDs: Set<String> = []
    public var resetTCCForPurge = true
    public var useHomebrewUninstall = true
    public var includeDryRun = false
    public var pendingDeletionMode: DeletionMode = .permanent

    // Sheets & execution
    public var showConfirmSheet = false
    public var showProgressSheet = false
    public var isPurging = false
    public var currentStep: PurgeStep?
    public var completedSteps: [PurgeStep: String] = [:]
    public var purgeLogs: [String] = []
    public var latestResult: PurgeResult?
    public var activePlan: PurgePlan?

    // Orphans
    public var orphanGroups: [OrphanGroup] = []
    public var isScanningOrphans = false
    public var selectedOrphanIDs: Set<String> = []
    public var showOrphanConfirmSheet = false

    // System state
    public var fullDiskAccessStatus: FullDiskAccessStatus = .unknown
    public var statusBanner: String?

    // Persistent preferences
    public var defaultDeletionMode: DeletionMode {
        didSet {
            UserDefaults.standard.set(defaultDeletionMode.rawValue, forKey: "defaultDeletionMode")
            pendingDeletionMode = defaultDeletionMode
        }
    }
    public var scanDotfiles: Bool {
        didSet { UserDefaults.standard.set(scanDotfiles, forKey: "scanDotfiles") }
    }
    public var scanReceipts: Bool {
        didSet { UserDefaults.standard.set(scanReceipts, forKey: "scanReceipts") }
    }
    public var scanKeychain: Bool {
        didSet { UserDefaults.standard.set(scanKeychain, forKey: "scanKeychain") }
    }
    public var defaultResetTCC: Bool {
        didSet {
            UserDefaults.standard.set(defaultResetTCC, forKey: "defaultResetTCC")
            resetTCCForPurge = defaultResetTCC
        }
    }
    public var defaultDryRun: Bool {
        didSet {
            UserDefaults.standard.set(defaultDryRun, forKey: "defaultDryRun")
            includeDryRun = defaultDryRun
        }
    }

    private var scanTask: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    public init() {
        let ud = UserDefaults.standard
        let savedMode = ud.string(forKey: "defaultDeletionMode").flatMap(DeletionMode.init(rawValue:)) ?? .permanent
        self.defaultDeletionMode = savedMode
        self.pendingDeletionMode = savedMode
        self.scanDotfiles = ud.object(forKey: "scanDotfiles") as? Bool ?? true
        self.scanReceipts = ud.object(forKey: "scanReceipts") as? Bool ?? true
        self.scanKeychain = ud.object(forKey: "scanKeychain") as? Bool ?? true
        let savedTCC = ud.object(forKey: "defaultResetTCC") as? Bool ?? true
        self.defaultResetTCC = savedTCC
        self.resetTCCForPurge = savedTCC
        let savedDry = ud.object(forKey: "defaultDryRun") as? Bool ?? false
        self.defaultDryRun = savedDry
        self.includeDryRun = savedDry
    }

    public var selectedApp: InstalledApp? {
        guard let selectedAppID else { return nil }
        return apps.first(where: { $0.id == selectedAppID })
    }

    public var filteredApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let base: [InstalledApp]
        switch sidebarSelection {
        case .allApps:
            base = apps
        case .running:
            base = apps.filter(\.isRunning)
        case .large:
            base = apps.filter { ($0.sizeBytes ?? 0) >= 500 * 1_000_000 }
        case .homebrew:
            base = apps.filter { $0.homebrewCask != nil }
        case .orphans:
            base = []
        }

        let searched: [InstalledApp]
        if query.isEmpty {
            searched = base
        } else {
            searched = base.filter { app in
                app.name.lowercased().contains(query) ||
                (app.bundleID?.lowercased().contains(query) ?? false) ||
                (app.homebrewCask?.lowercased().contains(query) ?? false)
            }
        }

        switch sortOrder {
        case .name:
            return searched.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size:
            return searched.sorted { ($0.sizeBytes ?? -1) > ($1.sizeBytes ?? -1) }
        case .lastUsed:
            return searched.sorted { ($0.lastUsedDate ?? .distantPast) > ($1.lastUsedDate ?? .distantPast) }
        case .installDate:
            return searched.sorted { ($0.installDate ?? .distantPast) > ($1.installDate ?? .distantPast) }
        }
    }

    public func sidebarCount(for dest: SidebarDestination) -> Int {
        switch dest {
        case .allApps: return apps.count
        case .running: return apps.filter(\.isRunning).count
        case .large: return apps.filter { ($0.sizeBytes ?? 0) >= 500 * 1_000_000 }.count
        case .homebrew: return apps.filter { $0.homebrewCask != nil }.count
        case .orphans: return orphanGroups.count
        }
    }

    public var selectedArtifacts: [ArtifactItem] {
        guard let activeReport else { return [] }
        return activeReport.artifacts.filter { selectedArtifactIDs.contains($0.id) }
    }

    public var selectedBytes: Int64 {
        selectedArtifacts.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }

    public var selectedRequiresAdmin: Bool {
        selectedArtifacts.contains { !$0.isReadOnly && $0.requiresAdmin && $0.kind != .keychainItem }
    }

    public var selectedOrphanItems: [ArtifactItem] {
        orphanGroups.flatMap(\.items).filter { selectedOrphanIDs.contains($0.id) }
    }

    public func icon(for app: InstalledApp) -> NSImage {
        if let cached = iconCache[app.id] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: app.bundleURL.path)
        iconCache[app.id] = img
        return img
    }

    public func refreshFullDiskAccess() {
        Task.detached(priority: .utility) {
            let status = FullDiskAccessChecker.check()
            await MainActor.run {
                self.fullDiskAccessStatus = status
            }
        }
    }

    public func loadApps() {
        sizeTask?.cancel()
        isLoadingApps = true
        refreshFullDiskAccess()

        Task.detached(priority: .userInitiated) {
            let catalog = AppCatalog()
            // Fast initial discovery using Caskroom directory scan without spawning brew synchronously.
            let initialBrew = HomebrewDetector.detectInstalledCasks(useBrewCLI: false)
            let discovered = catalog.discoverInstalledApps(includeSystemApps: false, homebrewMap: initialBrew)

            await MainActor.run {
                let externalApps = self.apps.filter(\.isExternalDrop)
                var merged = discovered
                for ext in externalApps where !merged.contains(where: { $0.id == ext.id }) {
                    merged.append(ext)
                }
                self.apps = merged
                self.isLoadingApps = false
                if let currentID = self.selectedAppID, !merged.contains(where: { $0.id == currentID }) {
                    self.selectedAppID = nil
                    self.activeReport = nil
                }
                self.computeSizesInBackground(for: merged)
                self.refreshHomebrewInBackground()
            }
        }
    }

    private func computeSizesInBackground(for targets: [InstalledApp]) {
        sizeTask?.cancel()
        sizeTask = Task.detached(priority: .utility) {
            let fs = DefaultFileSystemProvider()
            for chunkStart in stride(from: 0, to: targets.count, by: 6) {
                if Task.isCancelled { return }
                let chunk = Array(targets[chunkStart..<min(chunkStart + 6, targets.count)])
                let sizes: [(String, Int64)] = await withTaskGroup(of: (String, Int64).self) { group in
                    for app in chunk {
                        let id = app.id
                        let path = app.bundleURL.path
                        group.addTask {
                            (id, fs.allocatedSize(of: path))
                        }
                    }
                    var out: [(String, Int64)] = []
                    for await pair in group { out.append(pair) }
                    return out
                }
                if Task.isCancelled { return }
                let sizeMap = Dictionary(uniqueKeysWithValues: sizes)
                await MainActor.run {
                    self.apps = self.apps.map { app in
                        if let sz = sizeMap[app.id] {
                            return app.withSize(sz)
                        }
                        return app
                    }
                }
            }
        }
    }

    private func refreshHomebrewInBackground() {
        Task.detached(priority: .utility) {
            let brewMap = HomebrewDetector.detectInstalledCasks(useBrewCLI: true)
            guard !brewMap.isEmpty else { return }
            await MainActor.run {
                self.apps = self.apps.map { app in
                    let norm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
                    let fileName = app.bundleURL.lastPathComponent.lowercased()
                    if let cask = brewMap[norm] ?? brewMap[fileName] {
                        return app.withHomebrewCask(cask)
                    }
                    return app
                }
            }
        }
    }

    public func selectApp(_ app: InstalledApp?) {
        selectedAppID = app?.id
        scanTask?.cancel()
        activeReport = nil
        selectedArtifactIDs = []
        guard let app else {
            isScanningApp = false
            return
        }
        startScan(for: app)
    }

    public func rescanSelectedApp() {
        guard let app = selectedApp else { return }
        startScan(for: app)
    }

    private func startScan(for app: InstalledApp) {
        scanTask?.cancel()
        isScanningApp = true
        let allAppsSnapshot = apps
        let options = ScanOptions(
            includeDotfiles: scanDotfiles,
            includeReceipts: scanReceipts,
            includeKeychain: scanKeychain,
            includeRuntimeInspection: true
        )
        pendingDeletionMode = defaultDeletionMode
        includeDryRun = defaultDryRun
        resetTCCForPurge = defaultResetTCC
        useHomebrewUninstall = app.homebrewCask != nil

        scanTask = Task.detached(priority: .userInitiated) {
            let scanner = ArtifactScanner()
            let report = await scanner.scan(app: app, allInstalledApps: allAppsSnapshot, options: options)
            if Task.isCancelled { return }
            await MainActor.run {
                guard self.selectedAppID == app.id else { return }
                self.activeReport = report
                self.selectedArtifactIDs = report.defaultSelectedIDs
                self.isScanningApp = false
            }
        }
    }

    public func handleDroppedURLs(_ urls: [URL]) -> Bool {
        guard let appURL = urls.first(where: { $0.pathExtension.lowercased() == "app" }) else {
            statusBanner = "Drop a valid macOS .app bundle to inspect and uninstall it."
            return false
        }
        let catalog = AppCatalog()
        guard let inspected = catalog.inspectAppBundle(at: appURL, isExternalDrop: true) else {
            statusBanner = "Could not inspect \(appURL.lastPathComponent)."
            return false
        }
        if inspected.isAppleApp {
            statusBanner = "\(inspected.name) is an Apple system app and cannot be uninstalled."
            return false
        }
        if !apps.contains(where: { $0.id == inspected.id }) {
            apps.insert(inspected, at: 0)
            computeSizesInBackground(for: [inspected])
        }
        sidebarSelection = .allApps
        selectApp(inspected)
        statusBanner = "Loaded \(inspected.name) from \(inspected.bundleURL.deletingLastPathComponent().path)."
        return true
    }

    // Selection presets
    public func applySelectionPreset(_ preset: SelectionPreset) {
        guard let report = activeReport else { return }
        switch preset {
        case .recommended:
            selectedArtifactIDs = report.defaultSelectedIDs
        case .allSafe:
            selectedArtifactIDs = Set(report.artifacts.filter { !$0.isReadOnly && $0.kind != .keychainItem }.map(\.id))
        case .none:
            selectedArtifactIDs = []
        }
    }

    public enum SelectionPreset {
        case recommended
        case allSafe
        case none
    }

    public func toggleArtifact(_ item: ArtifactItem) {
        guard !item.isReadOnly else { return }
        if selectedArtifactIDs.contains(item.id) {
            selectedArtifactIDs.remove(item.id)
        } else {
            selectedArtifactIDs.insert(item.id)
        }
    }

    // Execution
    public func prepareAndShowConfirm() {
        guard activeReport != nil, !selectedArtifacts.isEmpty else { return }
        pendingDeletionMode = defaultDeletionMode
        includeDryRun = defaultDryRun
        showConfirmSheet = true
    }

    public func startPurge() {
        guard let report = activeReport else { return }
        let items = selectedArtifacts
        guard !items.isEmpty else { return }

        let plan = PurgePlan(
            app: report.app,
            selectedArtifacts: items,
            runningProcesses: report.runningProcesses,
            loginItems: report.loginItems,
            systemExtensions: report.systemExtensions,
            deletionMode: pendingDeletionMode,
            dryRun: includeDryRun,
            resetTCC: resetTCCForPurge,
            useHomebrewUninstall: useHomebrewUninstall && report.app.homebrewCask != nil,
            flushPreferences: true,
            unregisterLaunchServices: true
        )

        showConfirmSheet = false
        runPlan(plan)
    }

    public func retryFailedItems() {
        guard let prevResult = latestResult, let prevPlan = activePlan else { return }
        let failedIDs = Set(prevResult.failedItems.map(\.id))
        let retryArtifacts = prevPlan.selectedArtifacts.filter { failedIDs.contains($0.id) }
        guard !retryArtifacts.isEmpty else { return }

        let retryPlan = PurgePlan(
            app: prevPlan.app,
            selectedArtifacts: retryArtifacts,
            runningProcesses: [],
            loginItems: [],
            systemExtensions: prevPlan.systemExtensions,
            deletionMode: prevPlan.deletionMode,
            dryRun: false,
            resetTCC: false,
            useHomebrewUninstall: false,
            flushPreferences: false,
            unregisterLaunchServices: false
        )
        runPlan(retryPlan)
    }

    private func runPlan(_ plan: PurgePlan) {
        activePlan = plan
        latestResult = nil
        currentStep = nil
        completedSteps = [:]
        purgeLogs = []
        isPurging = true
        showProgressSheet = true

        let engine = PurgeEngine()
        let stream = engine.execute(plan: plan)

        Task {
            for await event in stream {
                switch event.kind {
                case let .stepStarted(step):
                    self.currentStep = step
                case let .stepCompleted(step, detail):
                    self.completedSteps[step] = detail ?? "Done"
                case let .log(message):
                    self.purgeLogs.append(message)
                case let .finished(result):
                    self.currentStep = nil
                    self.latestResult = result
                    self.isPurging = false
                    if !result.dryRun {
                        self.loadApps()
                        if self.sidebarSelection == .orphans {
                            self.scanOrphans()
                        } else if let app = self.selectedApp, app.id == plan.app.id {
                            if !DefaultFileSystemProvider().lstatInfo(at: app.bundleURL.path).exists {
                                self.selectedAppID = nil
                                self.activeReport = nil
                            } else {
                                self.rescanSelectedApp()
                            }
                        }
                    }
                }
            }
        }
    }

    // Orphans
    public func scanOrphans() {
        isScanningOrphans = true
        let snapshot = apps
        Task.detached(priority: .userInitiated) {
            let catalog = AppCatalog()
            // Include system apps in exclusion list so we never flag Apple leftovers.
            let fullApps = catalog.discoverInstalledApps(includeSystemApps: true)
            let combined = snapshot + fullApps
            let scanner = OrphanScanner()
            let found = scanner.scan(installedApps: combined)
            await MainActor.run {
                self.orphanGroups = found
                self.selectedOrphanIDs = []
                self.isScanningOrphans = false
            }
        }
    }

    public func toggleOrphanItem(_ item: ArtifactItem) {
        if selectedOrphanIDs.contains(item.id) {
            selectedOrphanIDs.remove(item.id)
        } else {
            selectedOrphanIDs.insert(item.id)
        }
    }

    public func toggleOrphanGroup(_ group: OrphanGroup) {
        let ids = Set(group.items.map(\.id))
        if ids.isSubset(of: selectedOrphanIDs) {
            selectedOrphanIDs.subtract(ids)
        } else {
            selectedOrphanIDs.formUnion(ids)
        }
    }

    public func startOrphanPurge() {
        let items = selectedOrphanItems
        guard !items.isEmpty else { return }

        let dummyApp = InstalledApp(
            bundleURL: URL(fileURLWithPath: "/nonexistent/OrphanCleanup.app"),
            name: "Orphaned Leftovers",
            bundleID: nil
        )
        let plan = PurgePlan(
            app: dummyApp,
            selectedArtifacts: items,
            runningProcesses: [],
            loginItems: [],
            systemExtensions: [],
            deletionMode: pendingDeletionMode,
            dryRun: includeDryRun,
            resetTCC: false,
            useHomebrewUninstall: false,
            flushPreferences: false,
            unregisterLaunchServices: false
        )
        showOrphanConfirmSheet = false
        runPlan(plan)
    }

    public func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(fullDiskAccessStatus.systemSettingsURL)
    }

    public func exportReport() {
        guard let result = latestResult else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText, .json]
        let safeName = NameMatcher.slugify(result.appName)
        panel.nameFieldStringValue = "purge-report-\(safeName).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            if url.pathExtension.lowercased() == "json" {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(result)
                try data.write(to: url)
            } else {
                try result.formattedTextReport().write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            statusBanner = "Failed to export report: \(error.localizedDescription)"
        }
    }
}
