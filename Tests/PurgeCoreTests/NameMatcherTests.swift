import Testing
import Foundation
@testable import PurgeCore

@Suite("NameMatcher")
struct NameMatcherTests {
    @Test("Matches exact bundle ID, ByHost UUID, app groups, and crash reports")
    func exactBundleIDAndAppGroups() {
        let app = InstalledApp(
            bundleURL: URL(fileURLWithPath: "/Applications/NovaPad.app"),
            name: "NovaPad",
            bundleID: "com.acme.novapad",
            teamID: "ABCD1234EF",
            appGroups: ["ABCD1234EF.group.com.acme.novapad"]
        )
        let matcher = NameMatcher(targetApp: app, allInstalledApps: [app])

        #expect(matcher.match(entryName: "com.acme.novapad.plist")?.confidence == .high)
        #expect(matcher.match(entryName: "com.acme.novapad.helper")?.confidence == .high)
        #expect(matcher.match(entryName: "com.acme.novapad.12345678-1234-1234-1234-1234567890AB.plist")?.confidence == .high)
        #expect(matcher.match(entryName: "ABCD1234EF.group.com.acme.novapad")?.confidence == .high)
        #expect(matcher.match(entryName: "NovaPad")?.confidence == .medium)
        #expect(matcher.match(entryName: "NovaPad_2026-12-21-100000_Mac.crash")?.confidence == .medium)
        #expect(matcher.match(entryName: "com.other.novapadding.plist") == nil)
    }

    @Test("Rejects generic stop words for name matching")
    func genericStopWordsRejected() {
        let app = InstalledApp(
            bundleURL: URL(fileURLWithPath: "/Applications/Client.app"),
            name: "Client",
            bundleID: "com.example.client"
        )
        let matcher = NameMatcher(targetApp: app, allInstalledApps: [app])

        #expect(matcher.match(entryName: "Client") == nil)
        #expect(matcher.match(entryName: "client.plist") == nil)
        #expect(matcher.match(entryName: "com.example.client.plist")?.confidence == .high)
    }

    @Test("Downgrades vendor match to low confidence when sibling apps share Team ID")
    func sharedVendorSiblingDetection() {
        let appA = InstalledApp(
            bundleURL: URL(fileURLWithPath: "/Applications/CraftOne.app"),
            name: "CraftOne",
            bundleID: "com.craftco.one",
            teamID: "TEAM123456"
        )
        let appB = InstalledApp(
            bundleURL: URL(fileURLWithPath: "/Applications/CraftTwo.app"),
            name: "CraftTwo",
            bundleID: "com.craftco.two",
            teamID: "TEAM123456"
        )
        let matcher = NameMatcher(targetApp: appA, allInstalledApps: [appA, appB])

        #expect(matcher.sharedVendorSiblings == ["CraftTwo"])
        let vendorMatch = matcher.match(entryName: "craftco")
        #expect(vendorMatch != nil)
        #expect(vendorMatch?.confidence == .low)
        #expect(vendorMatch?.sharedSiblings == ["CraftTwo"])
        #expect(vendorMatch?.reason.contains("CraftTwo") == true)
    }
}
