import Testing
import Foundation
@testable import PurgeCore

@Suite("PathSafety")
struct PathSafetyTests {
    @Test("Blocks system roots, parent Library directories, traversal, and top-level paths")
    func blocksSystemAndParentDirectories() {
        let home = "/Users/tester"
        let safety = PathSafety(
            homeDirectory: home,
            currentAppBundlePath: "/Users/tester/Applications/Purge.app",
            otherInstalledAppPaths: ["/Applications/KeepMe.app"]
        )

        let forbidden: [String] = [
            "",
            "relative/path",
            "/",
            "/System",
            "/System/Applications/Safari.app",
            "/Applications",
            "/Library",
            "/Library/Application Support",
            "/Library/LaunchDaemons",
            "/Library/SystemExtensions/something.systemextension",
            "/usr/bin/ls",
            "/usr/local/bin",
            "/opt/homebrew/bin",
            home,
            "\(home)/Library",
            "\(home)/Library/Application Support",
            "\(home)/Library/Caches",
            "\(home)/Library/Containers",
            "\(home)/Library/Group Containers",
            "\(home)/Library/Preferences",
            "\(home)/Applications/Purge.app",
            "\(home)/Applications",
            "\(home)/Library/Application Support/../Caches/foo",
            "/Foo"
        ]

        for path in forbidden {
            #expect(!safety.validateDeletion(path: path).isAllowed, "Expected blocked: \(path)")
        }

        #expect(safety.validateDeletion(path: "/Applications/Target.app").isAllowed)
        #expect(safety.validateDeletion(path: "\(home)/Library/Application Support/TargetApp").isAllowed)
        #expect(safety.validateDeletion(path: "\(home)/Library/Preferences/com.example.target.plist").isAllowed)
        #expect(safety.validateDeletion(path: "/Library/LaunchDaemons/com.example.target.plist").isAllowed)
    }

    @Test("Blocks Apple bundles and Purge self bundle")
    func blocksAppleBundlesAndSelfBundle() {
        let safety = PathSafety(homeDirectory: "/Users/tester", currentAppBundlePath: "/Users/tester/Applications/Purge.app")
        #expect(safety.isAppleBundle(bundleID: "com.apple.Safari", bundleURL: URL(fileURLWithPath: "/Applications/Safari.app")))
        #expect(safety.isAppleBundle(bundleID: nil, bundleURL: URL(fileURLWithPath: "/System/Applications/Notes.app")))
        #expect(!safety.isAppleBundle(bundleID: "com.example.Widget", bundleURL: URL(fileURLWithPath: "/Applications/Widget.app")))
        #expect(safety.isSelfBundle(URL(fileURLWithPath: "/Users/tester/Applications/Purge.app"), currentBundleID: "local.purge.app", currentBundlePath: "/Users/tester/Applications/Purge.app"))
    }

    @Test("Blocks parent folder containing another installed app")
    func blocksParentContainingAnotherInstalledApp() {
        let safety = PathSafety(
            homeDirectory: "/Users/tester",
            otherInstalledAppPaths: ["/Applications/Suite/KeepMe.app"]
        )
        #expect(!safety.validateDeletion(path: "/Applications/Suite").isAllowed)
        #expect(safety.validateDeletion(path: "/Applications/Suite/DeleteMe.app").isAllowed)
    }

    @Test("Blocks null byte in path")
    func blocksNullByteInPath() {
        let safety = PathSafety(homeDirectory: "/Users/tester")
        #expect(!safety.validateDeletion(path: "/Applications/Bad\0.app").isAllowed)
    }
}
