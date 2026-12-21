import Foundation

public struct OrphanScanner: Sendable {
    public let fileSystem: any FileSystemProvider

    public init(fileSystem: any FileSystemProvider = DefaultFileSystemProvider()) {
        self.fileSystem = fileSystem
    }

    private static let ignoredPrefixes: [String] = [
        "com.apple.",
        "group.com.apple.",
        "systemgroup.com.apple.",
        "org.swift.",
        "homebrew.",
        "sh.brew.",
        "com.google.keystone",
        "com.google.googleupdater"
    ]

    public func scan(installedApps: [InstalledApp]) -> [OrphanGroup] {
        let home = fileSystem.homeDirectoryPath
        let lib = "\(home)/Library"
        let safety = PathSafety(homeDirectory: home)

        let installedBundleIDs = Set(installedApps.compactMap { $0.bundleID?.lowercased() })
        let installedVendorPrefixes = Set(installedApps.compactMap(\.vendorPrefix))
        let installedAppGroups = Set(installedApps.flatMap { $0.appGroups.map { $0.lowercased() } })
        let installedNames = Set(installedApps.flatMap { app in
            [
                NameMatcher.compact(app.name),
                NameMatcher.compact(app.bundleURL.deletingPathExtension().lastPathComponent)
            ].filter { $0.count >= 4 }
        })

        let targets: [(String, ArtifactKind)] = [
            ("\(lib)/Application Support", .applicationSupport),
            ("\(lib)/Caches", .caches),
            ("\(lib)/Containers", .containers),
            ("\(lib)/Group Containers", .groupContainers),
            ("\(lib)/Preferences", .preferences),
            ("\(lib)/HTTPStorages", .httpStorages),
            ("\(lib)/WebKit", .webKit),
            ("\(lib)/Saved Application State", .savedState),
            ("\(lib)/LaunchAgents", .launchAgent)
        ]

        var groups: [String: [ArtifactItem]] = [:]

        for (dirPath, kind) in targets {
            let dirInfo = fileSystem.lstatInfo(at: dirPath)
            guard dirInfo.exists && dirInfo.isDirectory else { continue }
            guard let entries = try? fileSystem.contentsOfDirectory(at: dirPath) else { continue }

            for entry in entries {
                if entry.hasPrefix(".") { continue }
                guard let candidateID = extractReverseDNSID(from: entry) else { continue }
                let lowerID = candidateID.lowercased()

                if Self.ignoredPrefixes.contains(where: { lowerID.hasPrefix($0) }) { continue }
                if lowerID == "local.purge.app" { continue }

                // Check against installed apps
                if installedAppGroups.contains(entry.lowercased()) || installedAppGroups.contains(lowerID) { continue }
                if installedBundleIDs.contains(where: { bid in
                    lowerID == bid || lowerID.hasPrefix(bid + ".") || bid.hasPrefix(lowerID + ".") || lowerID.hasSuffix("." + bid)
                }) { continue }

                // Avoid false positives when vendor prefix matches an installed app suite
                if let vendorPrefix = vendorPrefix(of: lowerID), installedVendorPrefixes.contains(vendorPrefix) { continue }

                // Avoid matching if last DNS component matches an installed app compact name
                if let last = lowerID.split(separator: ".").last {
                    let compactLast = NameMatcher.compact(String(last))
                    if compactLast.count >= 4 && installedNames.contains(compactLast) { continue }
                }

                let fullPath = (dirPath as NSString).appendingPathComponent(entry)
                guard safety.validateDeletion(path: fullPath).isAllowed else { continue }

                let info = fileSystem.lstatInfo(at: fullPath)
                let size = fileSystem.allocatedSize(of: fullPath)
                let groupKey = canonicalGroupKey(from: lowerID)

                let item = ArtifactItem(
                    path: fullPath,
                    kind: kind,
                    scope: .user,
                    matchReason: "No installed app matches \(groupKey)",
                    confidence: .medium,
                    requiresAdmin: false,
                    isSymlink: info.isSymlink,
                    symlinkTarget: info.symlinkTarget,
                    isDirectory: info.isDirectory,
                    sizeBytes: size,
                    isSelectedByDefault: false
                )
                groups[groupKey, default: []].append(item)
            }
        }

        return groups.map { key, items in
            let parts = key.split(separator: ".").map(String.init)
            let inferredName = parts.last.map { $0.capitalized } ?? key
            return OrphanGroup(
                inferredName: inferredName,
                inferredBundleID: key,
                items: items.sorted { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }
            )
        }
        .sorted { $0.totalSizeBytes > $1.totalSizeBytes }
    }

    private func extractReverseDNSID(from entry: String) -> String? {
        var stem = NameMatcher.stripKnownExtensions(entry)
        // Strip TeamID prefix like `ABCD1234EF.com.example.foo`
        if let dotIdx = stem.firstIndex(of: ".") {
            let head = String(stem[..<dotIdx])
            if head.count == 10 && head.allSatisfy({ $0.isUppercase || $0.isNumber }) {
                stem = String(stem[stem.index(after: dotIdx)...])
            }
        }
        if stem.hasPrefix("group.") {
            stem = String(stem.dropFirst("group.".count))
        }
        let parts = stem.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return nil }
        let knownTLDs: Set<String> = ["com", "org", "net", "io", "dev", "app", "co", "me", "de", "uk", "fr", "nl", "ch", "se", "au", "ca", "jp", "cn", "ru", "eu", "ai", "sh", "cc"]
        guard knownTLDs.contains(parts[0].lowercased()) else { return nil }
        // Ignore obviously random UUIDs or invalid segments
        guard parts.allSatisfy({ !$0.isEmpty && $0.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil }) else {
            return nil
        }
        return stem
    }

    private func vendorPrefix(of id: String) -> String? {
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return nil }
        return "\(parts[0]).\(parts[1])"
    }

    private func canonicalGroupKey(from lowerID: String) -> String {
        let parts = lowerID.split(separator: ".").map(String.init)
        let trailingNoise: Set<String> = ["helper", "updater", "shipit", "agent", "daemon", "service", "xpc", "renderer", "gpu", "plugin", "launcher", "installer"]
        if parts.count >= 4, let last = parts.last, trailingNoise.contains(last) {
            return parts.dropLast().joined(separator: ".")
        }
        if parts.count >= 3 {
            return parts.prefix(3).joined(separator: ".")
        }
        return lowerID
    }
}
