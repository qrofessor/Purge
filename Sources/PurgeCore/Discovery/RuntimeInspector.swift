import Foundation
import AppKit

public struct RuntimeInspector: Sendable {
    public let fileSystem: any FileSystemProvider

    public init(fileSystem: any FileSystemProvider = DefaultFileSystemProvider()) {
        self.fileSystem = fileSystem
    }

    public func findRunningProcesses(for app: InstalledApp, launchdLabels: [String] = []) -> [RunningProcessInfo] {
        let targetBundleNorm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
        let targetBundleID = app.bundleID?.lowercased()
        let selfPID = getpid()

        var byPID: [Int32: RunningProcessInfo] = [:]

        // 1. GUI apps via NSWorkspace
        for running in NSWorkspace.shared.runningApplications {
            let pid = running.processIdentifier
            if pid == selfPID { continue }
            let rPath = running.bundleURL.map { PathSafety.canonicalPrefixComparePath($0.path) }
            let rID = running.bundleIdentifier?.lowercased()
            let matchesPath = rPath.map { $0 == targetBundleNorm || $0.hasPrefix(targetBundleNorm + "/") } ?? false
            let matchesID = (targetBundleID != nil && rID == targetBundleID)
            if matchesPath || matchesID {
                byPID[pid] = RunningProcessInfo(
                    pid: pid,
                    name: running.localizedName ?? app.name,
                    executablePath: running.executableURL?.path ?? rPath,
                    isGUIApp: true
                )
            }
        }

        // 2. Helper processes / daemons whose command path lives inside the app bundle
        let psOut = CommandRunner.run(executable: "/bin/ps", arguments: ["-axo", "pid=,comm="], timeout: 5)
        if psOut.succeeded {
            let helperPrefixes = Set(launchdLabels.map { $0.lowercased() })
            for rawLine in psOut.stdout.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard let spaceIdx = line.firstIndex(where: { $0.isWhitespace }) else { continue }
                let pidStr = String(line[..<spaceIdx])
                let comm = line[spaceIdx...].trimmingCharacters(in: .whitespaces)
                guard let pid = Int32(pidStr), pid != selfPID, byPID[pid] == nil else { continue }

                let normComm = PathSafety.canonicalPrefixComparePath(comm)
                let inBundle = normComm == targetBundleNorm || normComm.hasPrefix(targetBundleNorm + "/")
                let matchesHelperLabel = !helperPrefixes.isEmpty && helperPrefixes.contains { comm.lowercased().contains($0) }
                if inBundle || matchesHelperLabel {
                    byPID[pid] = RunningProcessInfo(
                        pid: pid,
                        name: (comm as NSString).lastPathComponent,
                        executablePath: comm,
                        isGUIApp: false
                    )
                }
            }
        }

        return byPID.values.sorted { lhs, rhs in
            if lhs.isGUIApp != rhs.isGUIApp { return lhs.isGUIApp && !rhs.isGUIApp }
            return lhs.pid < rhs.pid
        }
    }

    public func findLaunchdArtifacts(
        for app: InstalledApp,
        matcher: NameMatcher,
        safety: PathSafety
    ) -> [ArtifactItem] {
        let targetBundleNorm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
        let targetBundleID = app.bundleID?.lowercased()
        var items: [ArtifactItem] = []

        for dirSpec in ScanLocations.launchdDirectories(homeDirectory: fileSystem.homeDirectoryPath) {
            let dirInfo = fileSystem.lstatInfo(at: dirSpec.path)
            guard dirInfo.exists && dirInfo.isDirectory else { continue }
            guard let entries = try? fileSystem.contentsOfDirectory(at: dirSpec.path) else { continue }

            for entry in entries where entry.hasSuffix(".plist") {
                let fullPath = (dirSpec.path as NSString).appendingPathComponent(entry)
                guard safety.validateDeletion(path: fullPath).isAllowed else { continue }

                var matchConfidence: MatchConfidence?
                var matchReason: String?
                var label: String?
                var referencedHelperPath: String?

                if let data = try? fileSystem.readData(at: fullPath),
                   let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                    label = plist["Label"] as? String

                    // Check AssociatedBundleIdentifiers (modern macOS SMAppService key)
                    if let assoc = plist["AssociatedBundleIdentifiers"] as? [String],
                       let bid = targetBundleID,
                       assoc.contains(where: { $0.lowercased() == bid }) {
                        matchConfidence = .high
                        matchReason = "AssociatedBundleIdentifiers (\(app.bundleID ?? bid))"
                    } else if let assocSingle = plist["AssociatedBundleIdentifiers"] as? String,
                              let bid = targetBundleID,
                              assocSingle.lowercased() == bid {
                        matchConfidence = .high
                        matchReason = "AssociatedBundleIdentifiers (\(app.bundleID ?? bid))"
                    }

                    // Check Program / ProgramArguments pointing inside app bundle or matching helper
                    var commandPaths: [String] = []
                    if let program = plist["Program"] as? String {
                        commandPaths.append(program)
                    }
                    if let progArgs = plist["ProgramArguments"] as? [String], let first = progArgs.first {
                        commandPaths.append(first)
                    }

                    for cmd in commandPaths {
                        let normCmd = PathSafety.canonicalPrefixComparePath(cmd)
                        if normCmd == targetBundleNorm || normCmd.hasPrefix(targetBundleNorm + "/") {
                            matchConfidence = .high
                            matchReason = "Launchd plist runs binary inside app bundle"
                            break
                        }
                        if normCmd.hasPrefix("/Library/PrivilegedHelperTools/") {
                            referencedHelperPath = cmd
                        }
                    }

                    if matchConfidence == nil, let lbl = label {
                        if let res = matcher.match(entryName: lbl, allowVendorMatch: false) {
                            matchConfidence = res.confidence
                            matchReason = "Launchd Label: \(res.reason)"
                        }
                    }
                }

                // Fall back to filename match
                if matchConfidence == nil, let res = matcher.match(entryName: entry, allowVendorMatch: false) {
                    matchConfidence = res.confidence
                    matchReason = res.reason
                }

                guard let confidence = matchConfidence, let reason = matchReason else { continue }
                let info = fileSystem.lstatInfo(at: fullPath)
                items.append(
                    ArtifactItem(
                        path: fullPath,
                        kind: dirSpec.kind,
                        scope: dirSpec.scope,
                        matchReason: reason,
                        confidence: confidence,
                        requiresAdmin: dirSpec.requiresAdmin,
                        isSymlink: info.isSymlink,
                        symlinkTarget: info.symlinkTarget,
                        isDirectory: info.isDirectory,
                        sizeBytes: fileSystem.allocatedSize(of: fullPath),
                        launchdLabel: label
                    )
                )

                if let helperPath = referencedHelperPath,
                   safety.validateDeletion(path: helperPath).isAllowed,
                   fileSystem.lstatInfo(at: helperPath).exists {
                    let hInfo = fileSystem.lstatInfo(at: helperPath)
                    items.append(
                        ArtifactItem(
                            path: helperPath,
                            kind: .privilegedHelper,
                            scope: .system,
                            matchReason: "Referenced by \(entry)",
                            confidence: .high,
                            requiresAdmin: true,
                            isSymlink: hInfo.isSymlink,
                            symlinkTarget: hInfo.symlinkTarget,
                            isDirectory: hInfo.isDirectory,
                            sizeBytes: fileSystem.allocatedSize(of: helperPath)
                        )
                    )
                }
            }
        }

        return items
    }

    public func findLoginItems(for app: InstalledApp) -> [LoginItemInfo] {
        let script = """
        tell application "System Events"
            set outList to ""
            repeat with li in login items
                set liName to name of li
                set liPath to ""
                try
                    set liPath to path of li
                end try
                set outList to outList & liName & "||" & liPath & linefeed
            end repeat
            return outList
        end tell
        """
        let output = CommandRunner.run(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: 5)
        guard output.succeeded else { return [] }

        let targetNorm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
        let targetNameLower = app.name.lowercased()
        var matches: [LoginItemInfo] = []

        for line in output.stdout.split(whereSeparator: \.isNewline) {
            let parts = String(line).components(separatedBy: "||")
            let name = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
            let path = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            guard !name.isEmpty else { continue }

            let pathMatches = !path.isEmpty && PathSafety.canonicalPrefixComparePath(path) == targetNorm
            let nameMatches = name.lowercased() == targetNameLower
            if pathMatches || nameMatches {
                matches.append(LoginItemInfo(name: name, path: path.isEmpty ? nil : path))
            }
        }

        return matches
    }

    public func findSystemExtensions(for app: InstalledApp) -> [SystemExtensionInfo] {
        let output = CommandRunner.run(executable: "/usr/bin/systemextensionsctl", arguments: ["list"], timeout: 5)
        guard output.succeeded else { return [] }

        let team = app.teamID?.lowercased()
        let bid = app.bundleID?.lowercased()
        let vendor = app.vendorPrefix?.lowercased()

        var results: [SystemExtensionInfo] = []
        for rawLine in output.stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard line.contains("["), line.contains(".") else { continue }
            let lower = line.lowercased()

            var matched = false
            if let bid, !bid.isEmpty, lower.contains(bid) { matched = true }
            if !matched, let team, !team.isEmpty, lower.contains(team) { matched = true }
            if !matched, let vendor, lower.contains(vendor) { matched = true }
            guard matched else { continue }

            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            let identifier = tokens.first(where: { $0.contains(".") && !$0.hasPrefix("[") }) ?? line
            let state: String
            if let open = line.firstIndex(of: "["), let close = line.firstIndex(of: "]"), open < close {
                state = String(line[line.index(after: open)..<close])
            } else {
                state = "unknown"
            }
            results.append(SystemExtensionInfo(identifier: identifier, teamID: app.teamID, state: state, rawLine: line))
        }
        return results
    }

    /// Metadata-only lookup of matching Keychain entries. Never passes `-d` and never decrypts secrets.
    public func findKeychainMetadata(for app: InstalledApp, matcher: NameMatcher) -> [ArtifactItem] {
        let output = CommandRunner.run(executable: "/usr/bin/security", arguments: ["dump-keychain"], timeout: 8)
        guard output.succeeded else { return [] }

        var items: [ArtifactItem] = []
        var seen: Set<String> = []

        var currentClass: KeychainItemRef.ItemClass?
        var service: String?
        var account: String?
        var label: String?

        func flush() {
            guard let cls = currentClass else { return }
            let fields = [service, label, account].compactMap { $0 }.filter { !$0.isEmpty }
            let matched = fields.contains { field in
                if let bid = app.bundleID, !bid.isEmpty, field.lowercased().contains(bid.lowercased()) {
                    return true
                }
                if matcher.match(entryName: field, allowVendorMatch: false) != nil {
                    return true
                }
                return false
            }
            if matched {
                let ref = KeychainItemRef(itemClass: cls, serviceOrServer: service, account: account, label: label)
                let key = "\(cls.rawValue)|\(service ?? "")|\(account ?? "")|\(label ?? "")"
                if !seen.contains(key) {
                    seen.insert(key)
                    items.append(
                        ArtifactItem(
                            path: "login.keychain-db",
                            kind: .keychainItem,
                            scope: .user,
                            matchReason: "Keychain metadata match (unchecked by default)",
                            confidence: .low,
                            requiresAdmin: false,
                            isSelectedByDefault: false,
                            keychainRef: ref
                        )
                    )
                }
            }
        }

        for rawLine in output.stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("keychain:") {
                flush()
                currentClass = nil
                service = nil
                account = nil
                label = nil
                continue
            }
            if line.contains("class: \"genp\"") {
                currentClass = .genericPassword
            } else if line.contains("class: \"inet\"") {
                currentClass = .internetPassword
            } else if let value = extractQuotedAttribute(line: line, prefix: "\"svce\"<blob>=") {
                service = value
            } else if let value = extractQuotedAttribute(line: line, prefix: "\"srvr\"<blob>=") {
                service = value
            } else if let value = extractQuotedAttribute(line: line, prefix: "\"acct\"<blob>=") {
                account = value
            } else if let value = extractQuotedAttribute(line: line, prefix: "0x00000007 <blob>=") {
                label = value
            }
        }
        flush()

        return items
    }

    private func extractQuotedAttribute(line: String, prefix: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix) else { return nil }
        let rest = String(trimmed.dropFirst(prefix.count))
        guard rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count >= 2 else { return nil }
        return String(rest.dropFirst().dropLast())
    }
}
