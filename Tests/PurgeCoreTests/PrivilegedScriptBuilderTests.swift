import Testing
import Foundation
@testable import PurgeCore

@Suite("PrivilegedScriptBuilder")
struct PrivilegedScriptBuilderTests {
    @Test("Escapes hostile filenames and passes /bin/sh -n syntax check")
    func escapesHostileFilenamesAndPassesSyntaxCheck() throws {
        let safety = PathSafety(homeDirectory: "/Users/tester")
        let hostilePaths = [
            "/Library/Application Support/O'Reilly App",
            "/Library/Caches/com.evil.$(touch /tmp/pwned)",
            "/Library/Preferences/com.evil.`id`.plist",
            "/Library/Application Support/Semi;Colon App",
            "/Library/Application Support/foo..bar"
        ]
        let items = hostilePaths.enumerated().map { idx, path in
            ArtifactItem(
                id: "item-\(idx)",
                path: path,
                kind: .applicationSupport,
                scope: .system,
                matchReason: "test",
                confidence: .high,
                requiresAdmin: true
            )
        } + [
            ArtifactItem(
                id: "pkg-1",
                path: "/private/var/db/receipts/com.example.pkg.plist",
                kind: .receipt,
                scope: .system,
                matchReason: "receipt",
                confidence: .high,
                requiresAdmin: true,
                pkgID: "com.example.pkg"
            )
        ]

        let script = try #require(try PrivilegedScriptBuilder.buildScript(items: items, safety: safety, uid: 501))

        let tempScript = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("purge-syntax-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: tempScript) }
        try script.write(to: tempScript, atomically: true, encoding: .utf8)

        let syntax = CommandRunner.run(executable: "/bin/sh", arguments: ["-n", tempScript.path])
        #expect(syntax.succeeded, "Shell syntax error: \(syntax.stderr)")
    }

    @Test("Refuses unsafe paths and invalid package IDs")
    func refusesUnsafePathsAndInvalidPackageIDs() {
        let safety = PathSafety(homeDirectory: "/Users/tester")
        let badPath = ArtifactItem(
            id: "bad-1",
            path: "/System/Library/CoreServices/Finder.app",
            kind: .appBundle,
            scope: .system,
            matchReason: "bad",
            confidence: .high,
            requiresAdmin: true
        )
        #expect(throws: Error.self) {
            _ = try PrivilegedScriptBuilder.buildScript(items: [badPath], safety: safety, uid: 501)
        }

        let badPkg = ArtifactItem(
            id: "bad-pkg",
            path: "/private/var/db/receipts/bad.plist",
            kind: .receipt,
            scope: .system,
            matchReason: "bad",
            confidence: .high,
            requiresAdmin: true,
            pkgID: "com.bad;rm -rf /"
        )
        #expect(throws: Error.self) {
            _ = try PrivilegedScriptBuilder.buildScript(items: [badPkg], safety: safety, uid: 501)
        }
    }

    @Test("Parses structured OK/FAIL markers")
    func parsesStructuredMarkers() {
        let stdout = """
        OK|item-1|Removed
        FAIL|item-2|Permission denied
        OK|item-3
        """
        let parsed = PrivilegedScriptBuilder.parseOutput(stdout)
        #expect(parsed["item-1"]?.ok == true)
        #expect(parsed["item-2"]?.ok == false)
        #expect(parsed["item-2"]?.message == "Permission denied")
        #expect(parsed["item-3"]?.ok == true)
    }
}
