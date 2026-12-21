import Foundation

public struct MatchResult: Equatable, Sendable {
    public let confidence: MatchConfidence
    public let reason: String
    public let sharedSiblings: [String]

    public init(confidence: MatchConfidence, reason: String, sharedSiblings: [String] = []) {
        self.confidence = confidence
        self.reason = reason
        self.sharedSiblings = sharedSiblings
    }
}

public struct NameMatcher: Sendable {
    public static let genericStopWords: Set<String> = [
        "app", "apps", "application", "helper", "agent", "service", "services",
        "client", "tool", "tools", "manager", "studio", "pro", "plus", "lite",
        "mini", "free", "mac", "macos", "desktop", "updater", "update", "launcher",
        "viewer", "player", "editor", "sync", "cloud", "core", "daemon", "data",
        "files", "file", "home", "mail", "chat", "notes", "note", "browser",
        "settings", "config", "system", "local", "global", "server", "host",
        "runner", "worker", "broker", "daemon", "proxy", "bridge", "connect",
        "drive", "share", "backup", "media", "video", "audio", "music", "photo",
        "photos", "image", "images", "code", "text", "docs", "word", "sheet",
        "calc", "main", "open", "plain", "finder", "safari", "test", "demo",
        "installer", "uninstaller", "preferences", "utility", "utilities"
    ]

    public let targetApp: InstalledApp
    public let exactBundleID: String?
    public let appGroupIDs: Set<String>
    public let keychainGroupIDs: Set<String>
    public let strictNames: Set<String>
    public let vendorPrefix: String?
    public let vendorFolderToken: String?
    public let sharedVendorSiblings: [String]

    public init(targetApp: InstalledApp, allInstalledApps: [InstalledApp]) {
        self.targetApp = targetApp
        self.exactBundleID = targetApp.bundleID?.lowercased()
        self.appGroupIDs = Set(targetApp.appGroups.map { $0.lowercased() })
        self.keychainGroupIDs = Set(targetApp.keychainGroups.map { $0.lowercased() })

        var names: Set<String> = []
        let candidates = [
            targetApp.name,
            targetApp.cfBundleName,
            targetApp.executableName,
            targetApp.bundleURL.deletingPathExtension().lastPathComponent
        ].compactMap { $0 }

        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            let slug = Self.slugify(trimmed)
            let compact = Self.compact(trimmed)

            if Self.isSafeNameToken(lower) {
                names.insert(lower)
            }
            if Self.isSafeNameToken(slug) {
                names.insert(slug)
            }
            if Self.isSafeNameToken(compact) {
                names.insert(compact)
            }
        }
        self.strictNames = names

        let vPrefix = targetApp.vendorPrefix
        self.vendorPrefix = vPrefix
        if let vPrefix, let vendorPart = vPrefix.split(separator: ".").last {
            let vStr = String(vendorPart).lowercased()
            self.vendorFolderToken = Self.isSafeNameToken(vStr) ? vStr : nil
        } else {
            self.vendorFolderToken = nil
        }

        // Detect sibling installed apps sharing Team ID or vendor prefix.
        let targetNormPath = PathSafety.canonicalPrefixComparePath(targetApp.bundleURL.path)
        var siblings: [String] = []
        for other in allInstalledApps {
            let otherNormPath = PathSafety.canonicalPrefixComparePath(other.bundleURL.path)
            if otherNormPath == targetNormPath { continue }
            if other.isAppleApp { continue }

            var isSibling = false
            if let tID = targetApp.teamID, !tID.isEmpty, let oID = other.teamID, tID == oID {
                isSibling = true
            } else if let vPrefix, let oPrefix = other.vendorPrefix, vPrefix == oPrefix {
                isSibling = true
            }
            if isSibling {
                siblings.append(other.name)
            }
        }
        self.sharedVendorSiblings = Array(Set(siblings)).sorted()
    }

    public static func isSafeNameToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 4 else { return false }
        if genericStopWords.contains(trimmed) { return false }
        // Avoid matching pure numbers.
        if trimmed.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) {
            return false
        }
        return true
    }

    public static func slugify(_ input: String) -> String {
        let lowered = input.lowercased()
        let allowed = lowered.map { ch -> Character in
            if ch.isLetter || ch.isNumber { return ch }
            return "-"
        }
        var result = String(allowed)
        while result.contains("--") {
            result = result.replacingOccurrences(of: "--", with: "-")
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    public static func compact(_ input: String) -> String {
        input.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Strips known macOS leftover file extensions while preserving reverse-DNS dots.
    public static func stripKnownExtensions(_ fileName: String) -> String {
        let suffixes = [
            ".binarycookies",
            ".savedstate",
            ".sfl3",
            ".sfl2",
            ".sfl4",
            ".sfl",
            ".plist",
            ".log",
            ".ips",
            ".crash",
            ".diag",
            ".spin",
            ".hang",
            ".prefpane",
            ".qlgenerator",
            ".mdimporter",
            ".saver",
            ".service",
            ".plugin",
            ".bundle",
            ".framework",
            ".app",
            ".xpc"
        ]
        var lower = fileName.lowercased()
        for suffix in suffixes where lower.hasSuffix(suffix) {
            lower = String(lower.dropLast(suffix.count))
            break
        }
        return lower
    }

    /// Strips ByHost UUID suffix (e.g. `com.example.foo.1234ABCD-...` -> `com.example.foo`).
    private static func stripByHostUUID(_ stem: String) -> String {
        let pattern = #"\.[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#
        if let range = stem.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(stem[..<range.lowerBound])
        }
        return stem
    }

    /// Matches a single filename (in `~/Library/*` or `/Library/*`) against the target app.
    public func match(entryName: String, allowVendorMatch: Bool = true) -> MatchResult? {
        let lowerRaw = entryName.lowercased()
        let stem = Self.stripByHostUUID(Self.stripKnownExtensions(entryName))

        // 1. Exact entitlement App Groups (highest precision)
        if appGroupIDs.contains(lowerRaw) || appGroupIDs.contains(stem) {
            return MatchResult(confidence: .high, reason: "App Group entitlement (\(entryName))")
        }

        // 2. TeamID-prefixed group container matching bundleID
        if let bundleID = exactBundleID, let teamID = targetApp.teamID?.lowercased(), !teamID.isEmpty {
            let groupCandidates = [
                "\(teamID).\(bundleID)",
                "\(teamID).group.\(bundleID)",
                "group.\(bundleID)"
            ]
            if groupCandidates.contains(lowerRaw) || groupCandidates.contains(stem) {
                return MatchResult(confidence: .high, reason: "Team ID + Bundle ID (\(bundleID))")
            }
            if stem.hasPrefix("\(teamID).\(bundleID).") || stem.hasPrefix("\(teamID).group.\(bundleID).") {
                return MatchResult(confidence: .high, reason: "Team ID + Bundle ID prefix (\(bundleID))")
            }
        }

        // 3. Exact Bundle ID (or known macOS / helper / crash suffixes)
        if let bundleID = exactBundleID, !bundleID.isEmpty {
            if lowerRaw == bundleID || stem == bundleID || stem == "group.\(bundleID)" {
                return MatchResult(confidence: .high, reason: "Bundle ID (\(targetApp.bundleID ?? bundleID))")
            }
            if stem.hasPrefix(bundleID + ".") || stem.hasPrefix(bundleID + "_") || stem.hasPrefix(bundleID + "-") {
                return MatchResult(confidence: .high, reason: "Bundle ID prefix (\(targetApp.bundleID ?? bundleID))")
            }
            // Also check `.<bundleID>` suffix for `group.<bundleID>` style names
            if stem.hasSuffix("." + bundleID) {
                return MatchResult(confidence: .high, reason: "Bundle ID match (\(targetApp.bundleID ?? bundleID))")
            }
        }

        // 4. Strict app / executable name match
        let stemCompact = Self.compact(stem)
        let stemSlug = Self.slugify(stem)

        if strictNames.contains(stem) || strictNames.contains(lowerRaw) ||
           (!stemSlug.isEmpty && strictNames.contains(stemSlug)) ||
           (!stemCompact.isEmpty && strictNames.contains(stemCompact)) {
            return MatchResult(confidence: .medium, reason: "App name match (\(targetApp.name))")
        }

        // CrashReport style: `AppName_2026-12-21-120000_Host.crash` or `AppName-2026-...ips`
        if let dashOrUnderscore = stem.split(whereSeparator: { $0 == "_" || $0 == "-" }).first {
            let head = String(dashOrUnderscore).lowercased()
            let headCompact = Self.compact(head)
            if Self.isSafeNameToken(head) && (strictNames.contains(head) || strictNames.contains(headCompact)) {
                // Only treat as name prefix if remaining tail looks like a timestamp/crash/version suffix
                let tail = String(stem.dropFirst(head.count))
                if tail.range(of: #"^[-_](20\d{2}|\d+\.\d+|helper|updater|crash|shipit|cache)"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    return MatchResult(confidence: .medium, reason: "App name prefix (\(targetApp.name))")
                }
            }
        }

        // 5. Vendor-level folder (guarded by sibling detection!)
        if allowVendorMatch, let vendorToken = vendorFolderToken {
            if stem == vendorToken || stemCompact == vendorToken || (vendorPrefix != nil && stem == vendorPrefix) {
                if sharedVendorSiblings.isEmpty {
                    return MatchResult(confidence: .low, reason: "Vendor folder (\(vendorToken))")
                } else {
                    let sibList = sharedVendorSiblings.prefix(3).joined(separator: ", ")
                    let more = sharedVendorSiblings.count > 3 ? " +\(sharedVendorSiblings.count - 3) more" : ""
                    return MatchResult(
                        confidence: .low,
                        reason: "Shared vendor — also used by \(sibList)\(more)",
                        sharedSiblings: sharedVendorSiblings
                    )
                }
            }
        }

        return nil
    }

    public func isVendorContainerDirectory(entryName: String) -> Bool {
        let stem = Self.stripKnownExtensions(entryName)
        let stemCompact = Self.compact(stem)
        if let vendorToken = vendorFolderToken, stem == vendorToken || stemCompact == vendorToken {
            return true
        }
        if let vendorPrefix, stem == vendorPrefix {
            return true
        }
        return false
    }
}
