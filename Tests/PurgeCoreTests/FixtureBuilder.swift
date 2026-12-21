import Foundation
import PurgeCore

final class FixtureWorkspace {
    let rootURL: URL
    let homeURL: URL
    let applicationsURL: URL
    let libraryURL: URL
    let fileSystem: DefaultFileSystemProvider

    init() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("PurgeTests-\(UUID().uuidString)", isDirectory: true)
        self.rootURL = base
        self.homeURL = base.appendingPathComponent("home", isDirectory: true)
        self.applicationsURL = homeURL.appendingPathComponent("Applications", isDirectory: true)
        self.libraryURL = homeURL.appendingPathComponent("Library", isDirectory: true)

        for dir in [
            applicationsURL,
            libraryURL.appendingPathComponent("Application Support"),
            libraryURL.appendingPathComponent("Caches"),
            libraryURL.appendingPathComponent("Containers"),
            libraryURL.appendingPathComponent("Group Containers"),
            libraryURL.appendingPathComponent("Preferences/ByHost"),
            libraryURL.appendingPathComponent("HTTPStorages"),
            libraryURL.appendingPathComponent("WebKit"),
            libraryURL.appendingPathComponent("Logs/DiagnosticReports"),
            libraryURL.appendingPathComponent("LaunchAgents"),
            homeURL.appendingPathComponent(".config")
        ] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        self.fileSystem = DefaultFileSystemProvider(
            homeDirectoryPath: homeURL.path,
            darwinCacheDirectory: nil,
            darwinTempDirectory: nil
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootURL)
    }

    @discardableResult
    func createFakeApp(
        name: String,
        bundleID: String,
        version: String = "1.2.3",
        executableName: String? = nil,
        teamID: String? = nil,
        appGroups: [String] = []
    ) throws -> InstalledApp {
        let fm = FileManager.default
        let appURL = applicationsURL.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)

        let exec = executableName ?? name.replacingOccurrences(of: " ", with: "")
        let plist: [String: Any] = [
            "CFBundleDisplayName": name,
            "CFBundleName": name,
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleExecutable": exec
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: macOS.appendingPathComponent(exec))

        return InstalledApp(
            bundleURL: appURL,
            name: name,
            cfBundleName: name,
            bundleID: bundleID,
            teamID: teamID,
            version: version,
            executableName: exec,
            executableURL: macOS.appendingPathComponent(exec),
            appGroups: appGroups
        )
    }

    @discardableResult
    func writeFile(relativeToHome rel: String, contents: String = "data") throws -> String {
        let url = homeURL.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url.path
    }

    @discardableResult
    func writePlist(relativeToHome rel: String, dict: [String: Any]) throws -> String {
        let url = homeURL.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url)
        return url.path
    }
}
