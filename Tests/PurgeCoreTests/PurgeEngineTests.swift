import Testing
import Foundation
import Darwin
@testable import PurgeCore

@Suite("PurgeEngine")
struct PurgeEngineTests {
    @Test("Dry run leaves disk untouched")
    func dryRunLeavesDiskCompletelyUntouched() throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let app = try fixture.createFakeApp(name: "DryApp", bundleID: "com.test.dryapp")
        let pref = try fixture.writeFile(relativeToHome: "Library/Preferences/com.test.dryapp.plist")

        let items = [
            ArtifactItem(path: app.bundleURL.path, kind: .appBundle, scope: .user, matchReason: "bundle", confidence: .high),
            ArtifactItem(path: pref, kind: .preferences, scope: .user, matchReason: "pref", confidence: .high)
        ]

        let plan = PurgePlan(app: app, selectedArtifacts: items, deletionMode: .permanent, dryRun: true, resetTCC: false, useHomebrewUninstall: false, flushPreferences: false, unregisterLaunchServices: false)
        let engine = PurgeEngine(fileSystem: fixture.fileSystem, skipExternalCommands: true)
        let result = engine.runSynchronously(plan: plan) { _ in }

        #expect(result.dryRun)
        #expect(result.purgedCount == 2)
        #expect(result.failedCount == 0)
        #expect(FileManager.default.fileExists(atPath: app.bundleURL.path))
        #expect(FileManager.default.fileExists(atPath: pref))
    }

    @Test("Permanent purge deletes artifacts, leaves symlink target and neighbor intact")
    func permanentPurgeRemovesArtifactsAndPreservesSymlinkTargetAndNeighbor() throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let app = try fixture.createFakeApp(name: "GoneApp", bundleID: "com.test.goneapp")
        let neighbor = try fixture.createFakeApp(name: "SafeNeighbor", bundleID: "com.test.neighbor")
        let pref = try fixture.writeFile(relativeToHome: "Library/Preferences/com.test.goneapp.plist", contents: String(repeating: "a", count: 4096))
        let externalTarget = try fixture.writeFile(relativeToHome: "keep_external_target.txt", contents: "precious data")
        let symlinkPath = fixture.homeURL.appendingPathComponent("Library/Application Support/GoneApp-link").path
        try FileManager.default.createSymbolicLink(atPath: symlinkPath, withDestinationPath: externalTarget)

        let items = [
            ArtifactItem(path: app.bundleURL.path, kind: .appBundle, scope: .user, matchReason: "bundle", confidence: .high),
            ArtifactItem(path: pref, kind: .preferences, scope: .user, matchReason: "pref", confidence: .high),
            ArtifactItem(path: symlinkPath, kind: .applicationSupport, scope: .user, matchReason: "symlink", confidence: .high, isSymlink: true, symlinkTarget: externalTarget)
        ]

        let plan = PurgePlan(app: app, selectedArtifacts: items, deletionMode: .permanent, dryRun: false, resetTCC: false, useHomebrewUninstall: false, flushPreferences: false, unregisterLaunchServices: false)
        let engine = PurgeEngine(fileSystem: fixture.fileSystem, skipExternalCommands: true)
        let result = engine.runSynchronously(plan: plan) { _ in }

        #expect(result.purgedCount == 3)
        #expect(result.failedCount == 0)
        #expect(result.remainingPaths.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: app.bundleURL.path))
        #expect(!FileManager.default.fileExists(atPath: pref))
        #expect(!fixture.fileSystem.lstatInfo(at: symlinkPath).exists)
        #expect(FileManager.default.fileExists(atPath: externalTarget))
        #expect(FileManager.default.fileExists(atPath: neighbor.bundleURL.path))
    }

    @Test("Permanent purge clears user immutable flag before removal")
    func permanentPurgeClearsUserImmutableFlag() throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let app = try fixture.createFakeApp(name: "LockedApp", bundleID: "com.test.locked")
        let lockedFile = try fixture.writeFile(relativeToHome: "Library/Preferences/com.test.locked.plist")
        var st = stat()
        #expect(lstat(lockedFile, &st) == 0)
        #expect(lchflags(lockedFile, st.st_flags | UInt32(UF_IMMUTABLE)) == 0)

        let items = [
            ArtifactItem(path: lockedFile, kind: .preferences, scope: .user, matchReason: "locked", confidence: .high)
        ]
        let plan = PurgePlan(app: app, selectedArtifacts: items, deletionMode: .permanent, dryRun: false, resetTCC: false, useHomebrewUninstall: false, flushPreferences: false, unregisterLaunchServices: false)
        let engine = PurgeEngine(fileSystem: fixture.fileSystem, skipExternalCommands: true)
        let result = engine.runSynchronously(plan: plan) { _ in }

        #expect(result.failedCount == 0)
        #expect(!FileManager.default.fileExists(atPath: lockedFile))
    }

    @Test("Move to Trash moves file cleanly")
    func moveToTrashRemovesOriginalPath() throws {
        let fixture = try FixtureWorkspace()
        defer { fixture.cleanup() }

        let app = try fixture.createFakeApp(name: "TrashApp", bundleID: "com.test.trashapp")
        let pref = try fixture.writeFile(relativeToHome: "Library/Preferences/com.test.trashapp.plist", contents: "trashme")

        let items = [
            ArtifactItem(path: pref, kind: .preferences, scope: .user, matchReason: "pref", confidence: .high)
        ]
        let plan = PurgePlan(app: app, selectedArtifacts: items, deletionMode: .moveToTrash, dryRun: false, resetTCC: false, useHomebrewUninstall: false, flushPreferences: false, unregisterLaunchServices: false)
        let engine = PurgeEngine(fileSystem: fixture.fileSystem, skipExternalCommands: true)
        let result = engine.runSynchronously(plan: plan) { _ in }

        #expect(result.failedCount == 0)
        #expect(result.itemResults.first?.status == .trashed)
        #expect(!FileManager.default.fileExists(atPath: pref))

        if let detail = result.itemResults.first?.detail, detail.hasPrefix("Trash: ") {
            let trashPath = String(detail.dropFirst("Trash: ".count))
            try? FileManager.default.removeItem(atPath: trashPath)
        }
    }
}
