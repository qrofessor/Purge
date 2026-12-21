import Testing
import Foundation
@testable import PurgeCore

@Suite("ArtifactScanner")
struct ArtifactScannerTests {
    @Test("Finds leftovers, handles AssociatedBundleIdentifiers, and protects vendor sibling & neighbor")
    func findsLeftoversAndProtectsVendorSiblingAndNeighbor() async throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let target = try fixture.createFakeApp(
            name: "ZephyrDesk",
            bundleID: "com.zephyrlabs.desk",
            teamID: "ZPH1234567",
            appGroups: ["ZPH1234567.group.com.zephyrlabs.desk"]
        )
        let sibling = try fixture.createFakeApp(
            name: "ZephyrNotes",
            bundleID: "com.zephyrlabs.notes",
            teamID: "ZPH1234567"
        )
        let neighbor = try fixture.createFakeApp(
            name: "UnrelatedApp",
            bundleID: "org.neighbor.app"
        )

        let support = try fixture.writeFile(relativeToHome: "Library/Application Support/ZephyrDesk/state.db")
        let cache = try fixture.writeFile(relativeToHome: "Library/Caches/com.zephyrlabs.desk/cache.bin")
        let container = try fixture.writeFile(relativeToHome: "Library/Containers/com.zephyrlabs.desk/Data/file")
        let groupContainer = try fixture.writeFile(relativeToHome: "Library/Group Containers/ZPH1234567.group.com.zephyrlabs.desk/shared.json")
        let pref = try fixture.writeFile(relativeToHome: "Library/Preferences/com.zephyrlabs.desk.plist")
        let byHost = try fixture.writeFile(relativeToHome: "Library/Preferences/ByHost/com.zephyrlabs.desk.12345678-1234-1234-1234-1234567890AB.plist")
        let dotfile = try fixture.writeFile(relativeToHome: ".zephyrdesk/config.toml")
        let agent = try fixture.writePlist(
            relativeToHome: "Library/LaunchAgents/com.zephyrlabs.background.plist",
            dict: [
                "Label": "com.zephyrlabs.background",
                "AssociatedBundleIdentifiers": ["com.zephyrlabs.desk"],
                "ProgramArguments": [target.bundleURL.appendingPathComponent("Contents/MacOS/ZephyrDesk").path]
            ]
        )

        let vendorShared = try fixture.writeFile(relativeToHome: "Library/Application Support/zephyrlabs/ZephyrDesk2026/idx.bin")
        let vendorSiblingSub = try fixture.writeFile(relativeToHome: "Library/Application Support/zephyrlabs/ZephyrNotes2026/notes.bin")
        let neighborSupport = try fixture.writeFile(relativeToHome: "Library/Application Support/org.neighbor.app/keep.db")

        let scanner = ArtifactScanner(fileSystem: fixture.fileSystem)
        let report = await scanner.scan(
            app: target,
            allInstalledApps: [target, sibling, neighbor],
            options: ScanOptions(includeDotfiles: true, includeReceipts: false, includeKeychain: false, includeRuntimeInspection: false)
        )

        let byPath = Dictionary(uniqueKeysWithValues: report.artifacts.map { ($0.path, $0) })

        #expect(byPath[(support as NSString).deletingLastPathComponent] != nil)
        #expect(byPath[(cache as NSString).deletingLastPathComponent] != nil)
        #expect(byPath[(container as NSString).deletingLastPathComponent.replacingOccurrences(of: "/Data", with: "")] != nil)
        #expect(byPath[(groupContainer as NSString).deletingLastPathComponent] != nil)
        #expect(byPath[pref] != nil)
        #expect(byPath[byHost] != nil)
        #expect(byPath[agent] != nil)
        #expect(byPath[agent]?.confidence == .high)
        #expect(byPath[(vendorShared as NSString).deletingLastPathComponent] != nil)
        #expect(byPath[(vendorSiblingSub as NSString).deletingLastPathComponent] == nil)

        let vendorRoot = fixture.homeURL.appendingPathComponent("Library/Application Support/zephyrlabs").path
        #expect(byPath[vendorRoot]?.confidence == .low)
        #expect(byPath[vendorRoot]?.isSelectedByDefault == false)

        let dotfileRoot = (dotfile as NSString).deletingLastPathComponent
        #expect(byPath[dotfileRoot]?.confidence == .low)
        #expect(byPath[dotfileRoot]?.isSelectedByDefault == false)

        #expect(byPath[(neighborSupport as NSString).deletingLastPathComponent] == nil)
    }

    @Test("OrphanScanner finds only unmatched leftovers")
    func orphanScannerFindsRemovedAppOnly() throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let installed = try fixture.createFakeApp(name: "ActiveApp", bundleID: "com.active.app")
        _ = try fixture.writeFile(relativeToHome: "Library/Application Support/com.active.app/keep")
        _ = try fixture.writeFile(relativeToHome: "Library/Preferences/com.apple.Finder.plist")
        let orphanPref = try fixture.writeFile(relativeToHome: "Library/Preferences/com.ghost.widget.plist")
        let orphanCache = try fixture.writeFile(relativeToHome: "Library/Caches/com.ghost.widget/blob")

        let scanner = OrphanScanner(fileSystem: fixture.fileSystem)
        let groups = scanner.scan(installedApps: [installed])

        #expect(groups.count == 1)
        #expect(groups.first?.inferredBundleID == "com.ghost.widget")
        let paths = Set(groups.first?.items.map(\.path) ?? [])
        #expect(paths.contains(orphanPref))
        #expect(paths.contains((orphanCache as NSString).deletingLastPathComponent))
    }
}
