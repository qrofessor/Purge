import Foundation

public struct ScanOptions: Sendable {
    public let includeDotfiles: Bool
    public let includeReceipts: Bool
    public let includeKeychain: Bool
    public let includeRuntimeInspection: Bool

    public init(
        includeDotfiles: Bool = true,
        includeReceipts: Bool = true,
        includeKeychain: Bool = true,
        includeRuntimeInspection: Bool = true
    ) {
        self.includeDotfiles = includeDotfiles
        self.includeReceipts = includeReceipts
        self.includeKeychain = includeKeychain
        self.includeRuntimeInspection = includeRuntimeInspection
    }
}

public struct ArtifactScanner: Sendable {
    public let fileSystem: any FileSystemProvider

    public init(fileSystem: any FileSystemProvider = DefaultFileSystemProvider()) {
        self.fileSystem = fileSystem
    }

    public func scan(
        app: InstalledApp,
        allInstalledApps: [InstalledApp],
        options: ScanOptions = ScanOptions()
    ) async -> AppScanReport {
        let started = Date()
        let otherPaths = Set(allInstalledApps.map { PathSafety.canonicalPrefixComparePath($0.bundleURL.path) })
            .subtracting([PathSafety.canonicalPrefixComparePath(app.bundleURL.path)])

        let safety = PathSafety(
            homeDirectory: fileSystem.homeDirectoryPath,
            otherInstalledAppPaths: otherPaths
        )
        let matcher = NameMatcher(targetApp: app, allInstalledApps: allInstalledApps)
        let runtime = RuntimeInspector(fileSystem: fileSystem)
        let receiptScanner = ReceiptScanner(fileSystem: fileSystem)

        var collected: [ArtifactItem] = []

        // 1. Primary app bundle
        let appInfo = fileSystem.lstatInfo(at: app.bundleURL.path)
        let appNeedsAdmin = appInfo.exists && (!appInfo.isWritable || (appInfo.ownerUID != nil && appInfo.ownerUID != fileSystem.currentUID))
        let appBlocked = app.isUninstallBlocked
        collected.append(
            ArtifactItem(
                path: app.bundleURL.path,
                kind: .appBundle,
                scope: app.bundleURL.path.hasPrefix("/Applications") ? .system : .user,
                matchReason: "Selected application bundle",
                confidence: .high,
                requiresAdmin: appNeedsAdmin,
                isSymlink: appInfo.isSymlink,
                symlinkTarget: appInfo.symlinkTarget,
                isDirectory: appInfo.isDirectory,
                sizeBytes: app.sizeBytes ?? fileSystem.allocatedSize(of: app.bundleURL.path),
                isSelectedByDefault: !appBlocked,
                isReadOnly: appBlocked,
                readOnlyNote: appBlocked ? "Apple system app or Purge itself — protected from uninstallation." : nil
            )
        )

        // 2. Standard macOS leftover directories
        let locations = ScanLocations.all(
            homeDirectory: fileSystem.homeDirectoryPath,
            darwinCacheDirectory: fileSystem.darwinCacheDirectory,
            darwinTempDirectory: fileSystem.darwinTempDirectory,
            includeDotfiles: options.includeDotfiles
        )

        for loc in locations {
            let locInfo = fileSystem.lstatInfo(at: loc.path)
            guard locInfo.exists && locInfo.isDirectory else { continue }
            guard let entries = try? fileSystem.contentsOfDirectory(at: loc.path) else { continue }

            for entry in entries {
                if entry == ".DS_Store" || entry == ".localized" { continue }
                let fullPath = (loc.path as NSString).appendingPathComponent(entry)

                // Direct match against entry
                if let match = matcher.match(entryName: entry, allowVendorMatch: true) {
                    let isSharedVendor = !match.sharedSiblings.isEmpty
                    if isSharedVendor && loc.supportsVendorSubscan {
                        // Scan inside shared vendor folder for app-specific subfolders (e.g. JetBrains/WebStorm2025.1)
                        let subItems = scanInsideVendorFolder(fullPath, loc: loc, matcher: matcher, safety: safety)
                        collected.append(contentsOf: subItems)
                    }

                    guard safety.validateDeletion(path: fullPath).isAllowed else { continue }
                    let info = fileSystem.lstatInfo(at: fullPath)
                    let effectiveConfidence: MatchConfidence = loc.alwaysLowConfidence ? .low : match.confidence
                    let needsAdmin = loc.requiresAdmin || (!info.isWritable && info.ownerUID != fileSystem.currentUID)

                    collected.append(
                        ArtifactItem(
                            path: fullPath,
                            kind: loc.kind,
                            scope: loc.scope,
                            matchReason: match.reason,
                            confidence: effectiveConfidence,
                            requiresAdmin: needsAdmin,
                            isSymlink: info.isSymlink,
                            symlinkTarget: info.symlinkTarget,
                            isDirectory: info.isDirectory,
                            sizeBytes: nil,
                            isSelectedByDefault: !loc.readOnly && effectiveConfidence != .low,
                            isReadOnly: loc.readOnly,
                            readOnlyNote: loc.readOnlyNote,
                            sharedSiblings: match.sharedSiblings
                        )
                    )
                } else if loc.supportsVendorSubscan && matcher.isVendorContainerDirectory(entryName: entry) {
                    let subItems = scanInsideVendorFolder(fullPath, loc: loc, matcher: matcher, safety: safety)
                    collected.append(contentsOf: subItems)
                }
            }
        }

        // 3. Home-root dotfiles (~/.appname)
        if options.includeDotfiles {
            if let homeEntries = try? fileSystem.contentsOfDirectory(at: fileSystem.homeDirectoryPath) {
                for entry in homeEntries where entry.hasPrefix(".") && entry.count > 4 {
                    let stripped = String(entry.dropFirst())
                    if let match = matcher.match(entryName: stripped, allowVendorMatch: false) {
                        let fullPath = (fileSystem.homeDirectoryPath as NSString).appendingPathComponent(entry)
                        guard safety.validateDeletion(path: fullPath).isAllowed else { continue }
                        let info = fileSystem.lstatInfo(at: fullPath)
                        collected.append(
                            ArtifactItem(
                                path: fullPath,
                                kind: .dotfile,
                                scope: .user,
                                matchReason: "Dotfile: \(match.reason)",
                                confidence: .low,
                                requiresAdmin: false,
                                isSymlink: info.isSymlink,
                                symlinkTarget: info.symlinkTarget,
                                isDirectory: info.isDirectory,
                                sizeBytes: nil,
                                isSelectedByDefault: false
                            )
                        )
                    }
                }
            }
        }

        // 4. CLI symlinks pointing into the app bundle
        let appBundleNorm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
        for binDir in ScanLocations.cliBinDirectories {
            let binInfo = fileSystem.lstatInfo(at: binDir)
            guard binInfo.exists && binInfo.isDirectory else { continue }
            guard let entries = try? fileSystem.contentsOfDirectory(at: binDir) else { continue }

            for entry in entries {
                let fullPath = (binDir as NSString).appendingPathComponent(entry)
                let info = fileSystem.lstatInfo(at: fullPath)
                guard info.isSymlink, let rawTarget = info.symlinkTarget else { continue }
                let resolved = PathSafety.resolvedSymlinkTarget(symlinkPath: fullPath, rawTarget: rawTarget)
                if resolved == appBundleNorm || resolved.hasPrefix(appBundleNorm + "/") {
                    guard safety.validateDeletion(path: fullPath).isAllowed else { continue }
                    let needsAdmin = !info.isWritable || (info.ownerUID != nil && info.ownerUID != fileSystem.currentUID)
                    collected.append(
                        ArtifactItem(
                            path: fullPath,
                            kind: .cliSymlink,
                            scope: .system,
                            matchReason: "Symlink → \(rawTarget)",
                            confidence: .high,
                            requiresAdmin: needsAdmin,
                            isSymlink: true,
                            symlinkTarget: rawTarget,
                            isDirectory: false,
                            sizeBytes: info.fileSize
                        )
                    )
                }
            }
        }

        // 5. LaunchAgents / LaunchDaemons / PrivilegedHelperTools
        let launchdItems = runtime.findLaunchdArtifacts(for: app, matcher: matcher, safety: safety)
        collected.append(contentsOf: launchdItems)
        let launchdLabels = launchdItems.compactMap(\.launchdLabel)

        // 6. Installer receipts (pkgutil)
        if options.includeReceipts {
            let receipts = receiptScanner.findMatchingReceipts(for: app, allInstalledApps: allInstalledApps, safety: safety)
            for receipt in receipts {
                collected.append(
                    ArtifactItem(
                        path: receipt.receiptPlistPath ?? "/private/var/db/receipts/\(receipt.pkgID).plist",
                        kind: .receipt,
                        scope: .system,
                        matchReason: "Installer receipt (pkgutil --forget)",
                        confidence: .high,
                        requiresAdmin: true,
                        sizeBytes: 0,
                        pkgID: receipt.pkgID
                    )
                )
                for leafPath in receipt.uniquePaths {
                    let info = fileSystem.lstatInfo(at: leafPath)
                    let needsAdmin = !info.isWritable || (info.ownerUID != nil && info.ownerUID != fileSystem.currentUID)
                    collected.append(
                        ArtifactItem(
                            path: leafPath,
                            kind: .other,
                            scope: leafPath.hasPrefix(fileSystem.homeDirectoryPath) ? .user : .system,
                            matchReason: "Installed by receipt \(receipt.pkgID)",
                            confidence: .high,
                            requiresAdmin: needsAdmin,
                            isSymlink: info.isSymlink,
                            symlinkTarget: info.symlinkTarget,
                            isDirectory: info.isDirectory,
                            sizeBytes: nil
                        )
                    )
                }
            }
        }

        // 7. Runtime inspection (processes, login items, system extensions)
        var runningProcesses: [RunningProcessInfo] = []
        var loginItems: [LoginItemInfo] = []
        var systemExtensions: [SystemExtensionInfo] = []

        if options.includeRuntimeInspection {
            runningProcesses = runtime.findRunningProcesses(for: app, launchdLabels: launchdLabels)
            loginItems = runtime.findLoginItems(for: app)
            systemExtensions = runtime.findSystemExtensions(for: app)

            for sysExt in systemExtensions {
                collected.append(
                    ArtifactItem(
                        path: "/Library/SystemExtensions (\(sysExt.identifier))",
                        kind: .systemExtension,
                        scope: .system,
                        matchReason: "System extension [\(sysExt.state)]",
                        confidence: .high,
                        requiresAdmin: true,
                        sizeBytes: 0,
                        isSelectedByDefault: false,
                        isReadOnly: true,
                        readOnlyNote: "macOS protects System Extensions. Deactivate inside the app (or follow vendor removal instructions) before removing."
                    )
                )
            }
        }

        // 8. Opt-in Keychain metadata lookup (unchecked by default, never reads secrets)
        if options.includeKeychain {
            collected.append(contentsOf: runtime.findKeychainMetadata(for: app, matcher: matcher))
        }

        // Deduplicate by canonical path + kind + pkgID + keychain title
        let deduped = deduplicate(collected)

        // Compute sizes concurrently for items without precomputed size
        let fs = fileSystem
        let sized = await withTaskGroup(of: (Int, Int64?).self) { group in
            for (idx, item) in deduped.enumerated() {
                if item.sizeBytes != nil || item.kind == .keychainItem || item.kind == .receipt || item.isReadOnly {
                    continue
                }
                let path = item.path
                group.addTask {
                    (idx, fs.allocatedSize(of: path))
                }
            }
            var sizes: [Int: Int64?] = [:]
            for await (idx, size) in group {
                sizes[idx] = size
            }
            return deduped.enumerated().map { idx, item in
                if let newSize = sizes[idx] {
                    return item.withSize(newSize)
                }
                return item
            }
        }

        // Sort deterministically: section order, then confidence desc, then size desc, then name
        let sectionOrder = Dictionary(uniqueKeysWithValues: ArtifactSection.allCases.enumerated().map { ($1, $0) })
        let sorted = sized.sorted { lhs, rhs in
            let lSec = sectionOrder[lhs.displaySection] ?? 99
            let rSec = sectionOrder[rhs.displaySection] ?? 99
            if lSec != rSec { return lSec < rSec }
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            let lSize = lhs.sizeBytes ?? 0
            let rSize = rhs.sizeBytes ?? 0
            if lSize != rSize { return lSize > rSize }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        return AppScanReport(
            app: app,
            artifacts: sorted,
            runningProcesses: runningProcesses,
            loginItems: loginItems,
            systemExtensions: systemExtensions,
            sharedVendorSiblings: matcher.sharedVendorSiblings,
            scanDuration: Date().timeIntervalSince(started)
        )
    }

    private func scanInsideVendorFolder(
        _ vendorPath: String,
        loc: ScanLocation,
        matcher: NameMatcher,
        safety: PathSafety
    ) -> [ArtifactItem] {
        let info = fileSystem.lstatInfo(at: vendorPath)
        guard info.exists && info.isDirectory && !info.isSymlink else { return [] }
        guard let children = try? fileSystem.contentsOfDirectory(at: vendorPath) else { return [] }

        var items: [ArtifactItem] = []
        let appTokens = matcher.strictNames

        for child in children {
            if child == ".DS_Store" { continue }
            let lowerChild = child.lowercased()
            let compactChild = NameMatcher.compact(child)

            var matched = false
            if matcher.match(entryName: child, allowVendorMatch: false) != nil {
                matched = true
            } else {
                // Handle JetBrains-style versioned subfolders: e.g. `WebStorm2025.1`
                for token in appTokens where token.count >= 4 {
                    if lowerChild.hasPrefix(token) || compactChild.hasPrefix(token) {
                        let rest = compactChild.dropFirst(token.count)
                        if rest.isEmpty || rest.allSatisfy({ $0.isNumber }) {
                            matched = true
                            break
                        }
                    }
                }
            }

            guard matched else { continue }
            let childPath = (vendorPath as NSString).appendingPathComponent(child)
            guard safety.validateDeletion(path: childPath).isAllowed else { continue }
            let childInfo = fileSystem.lstatInfo(at: childPath)
            let needsAdmin = loc.requiresAdmin || (!childInfo.isWritable && childInfo.ownerUID != fileSystem.currentUID)

            items.append(
                ArtifactItem(
                    path: childPath,
                    kind: loc.kind,
                    scope: loc.scope,
                    matchReason: "App subfolder inside vendor directory",
                    confidence: loc.alwaysLowConfidence ? .low : .high,
                    requiresAdmin: needsAdmin,
                    isSymlink: childInfo.isSymlink,
                    symlinkTarget: childInfo.symlinkTarget,
                    isDirectory: childInfo.isDirectory,
                    sizeBytes: nil,
                    isSelectedByDefault: !loc.readOnly && !loc.alwaysLowConfidence
                )
            )
        }

        return items
    }

    private func deduplicate(_ items: [ArtifactItem]) -> [ArtifactItem] {
        var bestByKey: [String: ArtifactItem] = [:]
        for item in items {
            let key: String
            if item.kind == .receipt, let pkgID = item.pkgID {
                key = "receipt:\(pkgID)"
            } else if item.kind == .keychainItem, let ref = item.keychainRef {
                key = "keychain:\(ref.itemClass.rawValue):\(ref.serviceOrServer ?? ""):\(ref.account ?? ""):\(ref.label ?? "")"
            } else {
                key = "path:\(PathSafety.canonicalPrefixComparePath(item.path))"
            }

            if let existing = bestByKey[key] {
                if item.confidence > existing.confidence || (item.kind == .launchAgent || item.kind == .launchDaemon) {
                    bestByKey[key] = item
                }
            } else {
                bestByKey[key] = item
            }
        }
        return Array(bestByKey.values)
    }
}
