import Foundation

public struct ReceiptScanner: Sendable {
    public let fileSystem: any FileSystemProvider

    public init(fileSystem: any FileSystemProvider = DefaultFileSystemProvider()) {
        self.fileSystem = fileSystem
    }

    public struct ReceiptMatch: Sendable {
        public let pkgID: String
        public let receiptPlistPath: String?
        public let uniquePaths: [String]
    }

    public func findMatchingReceipts(
        for app: InstalledApp,
        allInstalledApps: [InstalledApp],
        safety: PathSafety
    ) -> [ReceiptMatch] {
        let pkgsOutput = CommandRunner.run(executable: "/usr/sbin/pkgutil", arguments: ["--pkgs"], timeout: 10)
        guard pkgsOutput.succeeded else { return [] }

        let targetAppNorm = PathSafety.canonicalPrefixComparePath(app.bundleURL.path)
        let targetAppName = app.bundleURL.lastPathComponent
        let targetBundleID = app.bundleID?.lowercased()
        let otherAppPaths = Set(allInstalledApps.map { PathSafety.canonicalPrefixComparePath($0.bundleURL.path) }).subtracting([targetAppNorm])

        let candidatePkgIDs = pkgsOutput.stdout
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { pkgID in
                let lower = pkgID.lowercased()
                if lower.hasPrefix("com.apple.") { return false }
                if let bid = targetBundleID, !bid.isEmpty {
                    if lower == bid || lower.hasPrefix(bid + ".") || bid.hasPrefix(lower + ".") {
                        return true
                    }
                }
                if let vendor = app.vendorPrefix, lower.hasPrefix(vendor + ".") {
                    return true
                }
                let appSlug = NameMatcher.compact(app.name)
                if NameMatcher.isSafeNameToken(appSlug) && NameMatcher.compact(lower).contains(appSlug) {
                    return true
                }
                let fileSlug = NameMatcher.compact(app.bundleURL.deletingPathExtension().lastPathComponent)
                if NameMatcher.isSafeNameToken(fileSlug) && NameMatcher.compact(lower).contains(fileSlug) {
                    return true
                }
                return false
            }

        var matches: [ReceiptMatch] = []

        for pkgID in candidatePkgIDs {
            let infoOut = CommandRunner.run(executable: "/usr/sbin/pkgutil", arguments: ["--pkg-info", pkgID], timeout: 5)
            guard infoOut.succeeded else { continue }

            var volume = "/"
            var location = ""
            for line in infoOut.stdout.split(whereSeparator: \.isNewline) {
                let s = String(line)
                if s.hasPrefix("volume: ") {
                    volume = String(s.dropFirst("volume: ".count)).trimmingCharacters(in: .whitespaces)
                } else if s.hasPrefix("location: ") {
                    location = String(s.dropFirst("location: ".count)).trimmingCharacters(in: .whitespaces)
                }
            }

            let installRoot: String
            if location.isEmpty {
                installRoot = volume
            } else {
                installRoot = (volume as NSString).appendingPathComponent(location)
            }

            let filesOut = CommandRunner.run(executable: "/usr/sbin/pkgutil", arguments: ["--only-files", "--files", pkgID], timeout: 10)
            guard filesOut.succeeded else { continue }

            let relFiles = filesOut.stdout.split(whereSeparator: \.isNewline).map(String.init)
            var installsTargetApp = false
            var installsOtherApp = false
            var extraLeafPaths: [String] = []

            for rel in relFiles {
                let full = PathSafety.normalizePath((installRoot as NSString).appendingPathComponent(rel))
                let canon = PathSafety.canonicalPrefixComparePath(full)

                if canon == targetAppNorm || canon.hasPrefix(targetAppNorm + "/") {
                    installsTargetApp = true
                    continue
                }

                if let otherMatch = otherAppPaths.first(where: { canon == $0 || canon.hasPrefix($0 + "/") }), !otherMatch.isEmpty {
                    installsOtherApp = true
                    break
                }

                // Collect unique leaf files outside the .app bundle (e.g. /Library/LaunchDaemons/..., /usr/local/bin/...)
                if full.contains(".app/") {
                    continue
                }
                if safety.validateDeletion(path: full).isAllowed && fileSystem.lstatInfo(at: full).exists {
                    extraLeafPaths.append(full)
                }
            }

            // Never forget or delete receipts shared with other installed apps.
            if installsOtherApp { continue }

            // Require positive link to target app bundle OR exact bundle ID match.
            let exactBundleMatch = targetBundleID.map { pkgID.lowercased() == $0 } ?? false
            let nameMatch = relFiles.contains { $0.contains(targetAppName + "/") }
            guard installsTargetApp || exactBundleMatch || nameMatch else { continue }

            let receiptPlist = "/private/var/db/receipts/\(pkgID).plist"
            matches.append(
                ReceiptMatch(
                    pkgID: pkgID,
                    receiptPlistPath: fileSystem.lstatInfo(at: receiptPlist).exists ? receiptPlist : nil,
                    uniquePaths: Array(Set(extraLeafPaths)).sorted()
                )
            )
        }

        return matches
    }
}
