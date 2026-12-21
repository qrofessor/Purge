import Foundation
import AppKit
import CoreServices

public struct AppCatalog: Sendable {
    public let fileSystem: any FileSystemProvider

    public init(fileSystem: any FileSystemProvider = DefaultFileSystemProvider()) {
        self.fileSystem = fileSystem
    }

    public var defaultSearchRoots: [String] {
        [
            "/Applications",
            "/Applications/Utilities",
            "\(fileSystem.homeDirectoryPath)/Applications"
        ]
    }

    public func discoverInstalledApps(
        searchRoots: [String]? = nil,
        includeSystemApps: Bool = false,
        homebrewMap: [String: String] = [:]
    ) -> [InstalledApp] {
        let roots = searchRoots ?? defaultSearchRoots
        let safety = PathSafety(homeDirectory: fileSystem.homeDirectoryPath)
        let runningBundlePaths = Self.runningAppBundlePaths()
        let runningBundleIDs = Self.runningAppBundleIDs()

        var seenPaths: Set<String> = []
        var apps: [InstalledApp] = []

        for root in roots {
            let rootInfo = fileSystem.lstatInfo(at: root)
            guard rootInfo.exists && rootInfo.isDirectory else { continue }
            guard let entries = try? fileSystem.contentsOfDirectory(at: root) else { continue }

            for entry in entries.sorted() {
                if entry.hasPrefix(".") { continue }
                let fullPath = (root as NSString).appendingPathComponent(entry)
                if entry.hasSuffix(".app") {
                    let norm = PathSafety.canonicalPrefixComparePath(fullPath)
                    guard !seenPaths.contains(norm) else { continue }
                    seenPaths.insert(norm)

                    if let app = inspectAppBundle(
                        at: URL(fileURLWithPath: fullPath),
                        safety: safety,
                        runningBundlePaths: runningBundlePaths,
                        runningBundleIDs: runningBundleIDs,
                        isExternalDrop: false,
                        homebrewCask: lookupHomebrew(path: norm, map: homebrewMap)
                    ) {
                        if includeSystemApps || !app.isAppleApp {
                            apps.append(app)
                        }
                    }
                } else {
                    // Check depth 2 (e.g. /Applications/JetBrains Toolbox/*.app or vendor folders)
                    let subInfo = fileSystem.lstatInfo(at: fullPath)
                    guard subInfo.exists && subInfo.isDirectory && !subInfo.isSymlink else { continue }
                    guard let subEntries = try? fileSystem.contentsOfDirectory(at: fullPath) else { continue }
                    for subEntry in subEntries where subEntry.hasSuffix(".app") {
                        let subPath = (fullPath as NSString).appendingPathComponent(subEntry)
                        let norm = PathSafety.canonicalPrefixComparePath(subPath)
                        guard !seenPaths.contains(norm) else { continue }
                        seenPaths.insert(norm)

                        if let app = inspectAppBundle(
                            at: URL(fileURLWithPath: subPath),
                            safety: safety,
                            runningBundlePaths: runningBundlePaths,
                            runningBundleIDs: runningBundleIDs,
                            isExternalDrop: false,
                            homebrewCask: lookupHomebrew(path: norm, map: homebrewMap)
                        ) {
                            if includeSystemApps || !app.isAppleApp {
                                apps.append(app)
                            }
                        }
                    }
                }
            }
        }

        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func inspectAppBundle(
        at bundleURL: URL,
        safety: PathSafety? = nil,
        runningBundlePaths: Set<String>? = nil,
        runningBundleIDs: Set<String>? = nil,
        isExternalDrop: Bool = true,
        homebrewCask: String? = nil,
        readCodeSignature: Bool = true
    ) -> InstalledApp? {
        let stdURL = bundleURL.standardizedFileURL
        guard stdURL.pathExtension.lowercased() == "app" else { return nil }

        let entryInfo = fileSystem.lstatInfo(at: stdURL.path)
        guard entryInfo.exists else { return nil }

        let infoPlistPath = stdURL.appendingPathComponent("Contents/Info.plist").path
        var plist: [String: Any] = [:]
        if let data = try? fileSystem.readData(at: infoPlistPath),
           let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            plist = parsed
        }

        let fallbackName = stdURL.deletingPathExtension().lastPathComponent
        let displayName = (plist["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let cfBundleName = (plist["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = displayName ?? cfBundleName ?? fallbackName
        let bundleID = (plist["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let version = (plist["CFBundleShortVersionString"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let buildVersion = (plist["CFBundleVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let executableName = (plist["CFBundleExecutable"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let executableURL: URL? = executableName.map {
            stdURL.appendingPathComponent("Contents/MacOS").appendingPathComponent($0)
        }

        let signing = readCodeSignature ? EntitlementReader.read(bundleURL: stdURL) : CodeSigningMetadata()
        let activeSafety = safety ?? PathSafety(homeDirectory: fileSystem.homeDirectoryPath)
        let isApple = activeSafety.isAppleBundle(bundleID: bundleID, bundleURL: stdURL)
        let isSelf = activeSafety.isSelfBundle(stdURL)
        let normPath = PathSafety.canonicalPrefixComparePath(stdURL.path)
        let isSystemProtected = normPath.hasPrefix("/System/") || isSelf

        let rPaths = runningBundlePaths ?? Self.runningAppBundlePaths()
        let rIDs = runningBundleIDs ?? Self.runningAppBundleIDs()
        let isRunning = rPaths.contains(normPath) || (bundleID.map { rIDs.contains($0.lowercased()) } ?? false)

        let lastUsedDate = Self.spotlightLastUsedDate(for: stdURL)
        let installDate = entryInfo.creationDate

        return InstalledApp(
            bundleURL: stdURL,
            name: name,
            cfBundleName: cfBundleName,
            bundleID: bundleID,
            teamID: signing.teamID,
            version: version,
            buildVersion: buildVersion,
            executableName: executableName,
            executableURL: executableURL,
            appGroups: signing.appGroups,
            keychainGroups: signing.keychainGroups,
            sizeBytes: nil,
            lastUsedDate: lastUsedDate,
            installDate: installDate,
            isRunning: isRunning,
            isAppleApp: isApple,
            isSystemProtected: isSystemProtected,
            isExternalDrop: isExternalDrop,
            homebrewCask: homebrewCask
        )
    }

    private func lookupHomebrew(path: String, map: [String: String]) -> String? {
        if let exact = map[path] { return exact }
        let fileName = (path as NSString).lastPathComponent.lowercased()
        return map[fileName]
    }

    public static func runningAppBundlePaths() -> Set<String> {
        var paths: Set<String> = []
        for app in NSWorkspace.shared.runningApplications {
            if let url = app.bundleURL {
                paths.insert(PathSafety.canonicalPrefixComparePath(url.path))
            }
        }
        return paths
    }

    public static func runningAppBundleIDs() -> Set<String> {
        var ids: Set<String> = []
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier {
                ids.insert(bid.lowercased())
            }
        }
        return ids
    }

    private static func spotlightLastUsedDate(for url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
