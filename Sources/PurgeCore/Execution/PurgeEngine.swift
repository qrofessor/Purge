import Foundation

public struct PurgeEngine: Sendable {
    public let fileSystem: any FileSystemProvider
    public let skipExternalCommands: Bool

    public init(
        fileSystem: any FileSystemProvider = DefaultFileSystemProvider(),
        skipExternalCommands: Bool = false
    ) {
        self.fileSystem = fileSystem
        self.skipExternalCommands = skipExternalCommands
    }

    public func execute(plan: PurgePlan) -> AsyncStream<PurgeEvent> {
        AsyncStream { continuation in
            Task.detached(priority: .userInitiated) {
                let result = self.runSynchronously(plan: plan) { event in
                    continuation.yield(event)
                }
                continuation.yield(PurgeEvent(kind: .finished(result)))
                continuation.finish()
            }
        }
    }

    func runSynchronously(
        plan: PurgePlan,
        emit: (PurgeEvent) -> Void
    ) -> PurgeResult {
        let start = Date()
        let safety = PathSafety(homeDirectory: fileSystem.homeDirectoryPath)
        var results: [PurgeItemResult] = []
        var warnings: [String] = []
        var freedBytes: Int64 = 0

        let appBundleNorm = PathSafety.canonicalPrefixComparePath(plan.app.bundleURL.path)

        // Separate artifacts cleanly
        let readOnlyItems = plan.selectedArtifacts.filter(\.isReadOnly)
        let keychainItems = plan.selectedArtifacts.filter { !$0.isReadOnly && $0.kind == .keychainItem }
        let userItems = plan.selectedArtifacts.filter { !$0.isReadOnly && $0.kind != .keychainItem && !$0.requiresAdmin }
        let privilegedItems = plan.selectedArtifacts.filter { !$0.isReadOnly && $0.kind != .keychainItem && $0.requiresAdmin }

        for ro in readOnlyItems {
            warnings.append("\(ro.displayName): \(ro.readOnlyNote ?? "Protected read-only item skipped.")")
            results.append(
                PurgeItemResult(
                    id: ro.id,
                    label: ro.displayName,
                    path: ro.path,
                    kind: ro.kind,
                    scope: ro.scope,
                    status: .skipped,
                    bytes: 0,
                    detail: ro.readOnlyNote ?? "Read-only"
                )
            )
        }

        // STEP 1: Terminate app & nested helper processes
        emit(PurgeEvent(kind: .stepStarted(.terminateProcesses)))
        if plan.runningProcesses.isEmpty {
            emit(PurgeEvent(kind: .stepCompleted(.terminateProcesses, detail: "No running processes")))
        } else if plan.dryRun || skipExternalCommands {
            emit(PurgeEvent(kind: .log("[Dry Run] Would terminate \(plan.runningProcesses.count) process(es)")))
            emit(PurgeEvent(kind: .stepCompleted(.terminateProcesses, detail: "\(plan.runningProcesses.count) simulated")))
        } else {
            let termRes = ProcessTerminator.terminateProcesses(plan.runningProcesses)
            for pid in termRes.terminatedPIDs {
                emit(PurgeEvent(kind: .log("Terminated PID \(pid) gracefully")))
            }
            for pid in termRes.forceKilledPIDs {
                emit(PurgeEvent(kind: .log("Force-killed PID \(pid)")))
            }
            for (pid, err) in termRes.failedPIDs {
                warnings.append("Could not stop PID \(pid): \(err)")
                emit(PurgeEvent(kind: .log("Failed to stop PID \(pid): \(err)")))
            }
            emit(PurgeEvent(kind: .stepCompleted(.terminateProcesses, detail: "\(termRes.terminatedPIDs.count + termRes.forceKilledPIDs.count) stopped")))
        }

        // STEP 2: Unload user LaunchAgents & remove matching legacy login items
        emit(PurgeEvent(kind: .stepStarted(.unloadServices)))
        let userAgents = userItems.filter { $0.kind == .launchAgent }
        if userAgents.isEmpty && plan.loginItems.isEmpty {
            emit(PurgeEvent(kind: .stepCompleted(.unloadServices, detail: "No user agents or login items")))
        } else if plan.dryRun || skipExternalCommands {
            emit(PurgeEvent(kind: .log("[Dry Run] Would unload \(userAgents.count) user LaunchAgent(s) and remove \(plan.loginItems.count) login item(s)")))
            emit(PurgeEvent(kind: .stepCompleted(.unloadServices, detail: "Simulated")))
        } else {
            for agent in userAgents {
                let out = LaunchdManager.bootoutUserAgent(plistPath: agent.path, uid: fileSystem.currentUID)
                emit(PurgeEvent(kind: .log(out.succeeded ? "Unloaded \(agent.displayName)" : "Bootout \(agent.displayName) returned \(out.exitCode) (may already be unloaded)")))
            }
            for loginItem in plan.loginItems {
                let out = LaunchdManager.removeLegacyLoginItem(name: loginItem.name)
                emit(PurgeEvent(kind: .log("Login item '\(loginItem.name)': \(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines))")))
            }
            emit(PurgeEvent(kind: .stepCompleted(.unloadServices, detail: "\(userAgents.count) agent(s), \(plan.loginItems.count) login item(s)")))
        }

        // STEP 3: Clear cfprefsd cache before deleting preference plists
        emit(PurgeEvent(kind: .stepStarted(.flushPreferences)))
        let deletingPrefs = plan.selectedArtifacts.contains { $0.kind == .preferences || $0.kind == .byHostPreferences }
        if !plan.flushPreferences || !deletingPrefs || plan.app.bundleID == nil {
            emit(PurgeEvent(kind: .stepCompleted(.flushPreferences, detail: "Skipped")))
        } else if plan.dryRun || skipExternalCommands {
            emit(PurgeEvent(kind: .log("[Dry Run] Would clear cfprefsd cache for \(plan.app.bundleID!)")))
            emit(PurgeEvent(kind: .stepCompleted(.flushPreferences, detail: "Simulated")))
        } else if let bundleID = plan.app.bundleID {
            _ = CommandRunner.run(executable: "/usr/bin/defaults", arguments: ["delete", bundleID], timeout: 5)
            _ = CommandRunner.run(executable: "/usr/bin/defaults", arguments: ["-currentHost", "delete", bundleID], timeout: 5)
            emit(PurgeEvent(kind: .log("Cleared cfprefsd preferences cache for \(bundleID)")))
            emit(PurgeEvent(kind: .stepCompleted(.flushPreferences, detail: bundleID)))
        }

        // Optional Homebrew Cask uninstall before removing app bundle manually
        var brewHandledBundle = false
        if plan.useHomebrewUninstall,
           let cask = plan.app.homebrewCask,
           plan.selectedArtifacts.contains(where: { PathSafety.canonicalPrefixComparePath($0.path) == appBundleNorm && !$0.isReadOnly }) {
            if plan.dryRun || skipExternalCommands {
                emit(PurgeEvent(kind: .log("[Dry Run] Would run: brew uninstall --cask \(cask)")))
                brewHandledBundle = false
            } else if let brewBin = HomebrewDetector.brewExecutablePath() {
                emit(PurgeEvent(kind: .log("Running Homebrew uninstall for cask '\(cask)'…")))
                let out = CommandRunner.run(executable: brewBin, arguments: ["uninstall", "--cask", cask], timeout: 60)
                if out.succeeded {
                    emit(PurgeEvent(kind: .log("Homebrew removed cask '\(cask)'")))
                    if !fileSystem.lstatInfo(at: plan.app.bundleURL.path).exists {
                        brewHandledBundle = true
                    }
                } else {
                    let msg = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    warnings.append("Homebrew uninstall for '\(cask)' returned an error; falling back to direct removal. \(msg)")
                    emit(PurgeEvent(kind: .log("Homebrew fallback triggered: \(msg)")))
                }
            }
        }

        // STEP 4: Remove user-scope artifacts
        emit(PurgeEvent(kind: .stepStarted(.removeUserFiles)))
        // Sort so children/agents go before app bundle, or just standard order
        let orderedUserItems = userItems.sorted { lhs, rhs in
            if lhs.kind == .appBundle && rhs.kind != .appBundle { return false }
            if lhs.kind != .appBundle && rhs.kind == .appBundle { return true }
            return lhs.path.count > rhs.path.count
        }

        for item in orderedUserItems {
            let verdict = safety.validateDeletion(path: item.path)
            guard verdict.isAllowed else {
                let reason: String
                if case let .denied(r) = verdict { reason = r } else { reason = "Unsafe path" }
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .failed, bytes: 0, detail: reason))
                emit(PurgeEvent(kind: .log("Blocked unsafe path \(item.path): \(reason)")))
                continue
            }

            let entry = fileSystem.lstatInfo(at: item.path)
            let bytes = item.sizeBytes ?? (entry.exists ? fileSystem.allocatedSize(of: item.path) : 0)

            if !entry.exists {
                let wasBrew = brewHandledBundle && PathSafety.canonicalPrefixComparePath(item.path) == appBundleNorm
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .purged, bytes: wasBrew ? bytes : 0, detail: wasBrew ? "Removed via Homebrew cask" : "Already removed"))
                if wasBrew { freedBytes += bytes }
                continue
            }

            if plan.dryRun {
                let verb = plan.deletionMode == .permanent ? "permanently delete" : "move to Trash"
                emit(PurgeEvent(kind: .log("[Dry Run] Would \(verb): \(item.path)")))
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .simulated, bytes: bytes, detail: "Would \(verb)"))
                freedBytes += bytes
                continue
            }

            do {
                switch plan.deletionMode {
                case .permanent:
                    do {
                        try fileSystem.removeItem(at: item.path)
                    } catch {
                        // Retry once after clearing macOS user immutable flag (`uchg`).
                        try? fileSystem.clearUserImmutableFlag(at: item.path)
                        try fileSystem.removeItem(at: item.path)
                    }
                    freedBytes += bytes
                    results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .purged, bytes: bytes, detail: "Permanently deleted"))
                    emit(PurgeEvent(kind: .log("Purged \(item.path)")))
                case .moveToTrash:
                    let trashDest = try fileSystem.trashItem(at: item.path)
                    freedBytes += bytes
                    results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .trashed, bytes: bytes, detail: trashDest.map { "Trash: \($0)" } ?? "Moved to Trash"))
                    emit(PurgeEvent(kind: .log("Trashed \(item.path)")))
                }
            } catch {
                let nsErr = error as NSError
                let hint: String
                if nsErr.code == NSFileWriteNoPermissionError || nsErr.code == 513 || nsErr.code == Int(EPERM) {
                    hint = "Permission denied — grant Full Disk Access in System Settings or retry with admin rights."
                } else {
                    hint = error.localizedDescription
                }
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .failed, bytes: 0, detail: hint))
                emit(PurgeEvent(kind: .log("Failed \(item.path): \(hint)")))
            }
        }
        emit(PurgeEvent(kind: .stepCompleted(.removeUserFiles, detail: "\(orderedUserItems.count) item(s)")))

        // STEP 5: Single batched administrator prompt for system-scope items
        emit(PurgeEvent(kind: .stepStarted(.privilegedCleanup)))
        let remainingPrivileged = privilegedItems.filter { item in
            if item.kind == .receipt { return true }
            if brewHandledBundle && PathSafety.canonicalPrefixComparePath(item.path) == appBundleNorm {
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .purged, bytes: item.sizeBytes ?? 0, detail: "Removed via Homebrew cask"))
                freedBytes += item.sizeBytes ?? 0
                return false
            }
            return fileSystem.lstatInfo(at: item.path).exists
        }

        if remainingPrivileged.isEmpty {
            emit(PurgeEvent(kind: .stepCompleted(.privilegedCleanup, detail: "No admin items needed")))
        } else if plan.dryRun || skipExternalCommands {
            for item in remainingPrivileged {
                let b = item.sizeBytes ?? 0
                freedBytes += b
                emit(PurgeEvent(kind: .log("[Dry Run] [Admin] Would remove \(item.displayName): \(item.path)")))
                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .simulated, bytes: b, detail: "Requires admin prompt"))
            }
            emit(PurgeEvent(kind: .stepCompleted(.privilegedCleanup, detail: "\(remainingPrivileged.count) simulated")))
        } else {
            do {
                if let script = try PrivilegedScriptBuilder.buildScript(items: remainingPrivileged, safety: safety, uid: fileSystem.currentUID) {
                    emit(PurgeEvent(kind: .log("Requesting administrator permission for \(remainingPrivileged.count) system item(s)…")))
                    let privResult = PrivilegedScriptBuilder.executeWithAdminPrivileges(script: script)
                    if let err = privResult.errorMessage {
                        warnings.append(err)
                        emit(PurgeEvent(kind: .log("Admin batch error: \(err)")))
                    }
                    for item in remainingPrivileged {
                        let b = item.sizeBytes ?? 0
                        if let entry = privResult.itemStatuses[item.id] {
                            if entry.ok {
                                freedBytes += b
                                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .purged, bytes: b, detail: item.kind == .receipt ? "Receipt forgotten" : "Purged (admin)"))
                            } else {
                                results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .failed, bytes: 0, detail: entry.message))
                            }
                        } else if privResult.succeeded && (item.kind == .receipt || !fileSystem.lstatInfo(at: item.path).exists) {
                            freedBytes += b
                            results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .purged, bytes: b, detail: "Purged (admin)"))
                        } else {
                            results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .failed, bytes: 0, detail: privResult.errorMessage ?? "Admin removal did not complete"))
                        }
                    }
                }
                emit(PurgeEvent(kind: .stepCompleted(.privilegedCleanup, detail: "\(remainingPrivileged.count) processed")))
            } catch {
                let msg = error.localizedDescription
                warnings.append(msg)
                for item in remainingPrivileged {
                    results.append(PurgeItemResult(id: item.id, label: item.displayName, path: item.path, kind: item.kind, scope: item.scope, status: .failed, bytes: 0, detail: msg))
                }
                emit(PurgeEvent(kind: .stepCompleted(.privilegedCleanup, detail: "Refused by safety check")))
            }
        }

        // STEP 6: Post-cleanup (TCC reset, Launch Services unregister, selected Keychain items)
        emit(PurgeEvent(kind: .stepStarted(.postCleanup)))
        if plan.dryRun || skipExternalCommands {
            if plan.resetTCC, let bid = plan.app.bundleID {
                emit(PurgeEvent(kind: .log("[Dry Run] Would run: tccutil reset All \(bid)")))
            }
            if plan.unregisterLaunchServices {
                emit(PurgeEvent(kind: .log("[Dry Run] Would unregister \(plan.app.bundleURL.path) from Launch Services")))
            }
            for kc in keychainItems {
                results.append(PurgeItemResult(id: kc.id, label: kc.displayName, path: kc.path, kind: .keychainItem, scope: .user, status: .simulated, bytes: 0, detail: "Would delete Keychain entry"))
            }
            emit(PurgeEvent(kind: .stepCompleted(.postCleanup, detail: "Simulated")))
        } else {
            if plan.resetTCC, let bid = plan.app.bundleID, !bid.lowercased().hasPrefix("com.apple.") {
                let out = CommandRunner.run(executable: "/usr/bin/tccutil", arguments: ["reset", "All", bid], timeout: 8)
                emit(PurgeEvent(kind: .log(out.succeeded ? "Reset TCC privacy permissions for \(bid)" : "TCC reset skipped/unavailable for \(bid)")))
            }

            if plan.unregisterLaunchServices {
                let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
                if FileManager.default.isExecutableFile(atPath: lsregister) {
                    _ = CommandRunner.run(executable: lsregister, arguments: ["-u", plan.app.bundleURL.path], timeout: 8)
                    emit(PurgeEvent(kind: .log("Unregistered from Launch Services database")))
                }
            }

            for kc in keychainItems {
                guard let ref = kc.keychainRef else { continue }
                let toolFlag = ref.itemClass == .genericPassword ? "delete-generic-password" : "delete-internet-password"
                var args = [toolFlag]
                if let svc = ref.serviceOrServer, !svc.isEmpty {
                    args.append(contentsOf: ["-s", svc])
                }
                if let acct = ref.account, !acct.isEmpty {
                    args.append(contentsOf: ["-a", acct])
                }
                if let lbl = ref.label, !lbl.isEmpty, ref.serviceOrServer == nil {
                    args.append(contentsOf: ["-l", lbl])
                }
                guard args.count > 1 else {
                    results.append(PurgeItemResult(id: kc.id, label: kc.displayName, path: kc.path, kind: .keychainItem, scope: .user, status: .skipped, bytes: 0, detail: "Insufficient Keychain match metadata"))
                    continue
                }
                let out = CommandRunner.run(executable: "/usr/bin/security", arguments: args, timeout: 8)
                results.append(
                    PurgeItemResult(
                        id: kc.id,
                        label: kc.displayName,
                        path: kc.path,
                        kind: .keychainItem,
                        scope: .user,
                        status: out.succeeded ? .purged : .failed,
                        bytes: 0,
                        detail: out.succeeded ? "Deleted from Keychain" : out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                )
            }
            emit(PurgeEvent(kind: .stepCompleted(.postCleanup, detail: "Done")))
        }

        // STEP 7: Post-purge verification
        emit(PurgeEvent(kind: .stepStarted(.verify)))
        var remainingPaths: [String] = []
        if !plan.dryRun {
            for item in plan.selectedArtifacts where !item.isReadOnly && item.kind != .receipt && item.kind != .keychainItem {
                if fileSystem.lstatInfo(at: item.path).exists {
                    remainingPaths.append(item.path)
                }
            }
            if !remainingPaths.isEmpty {
                emit(PurgeEvent(kind: .log("Verification found \(remainingPaths.count) path(s) still present")))
            } else {
                emit(PurgeEvent(kind: .log("Verified: 0 selected files remaining")))
            }
            emit(PurgeEvent(kind: .stepCompleted(.verify, detail: remainingPaths.isEmpty ? "Clean" : "\(remainingPaths.count) remaining")))
        } else {
            emit(PurgeEvent(kind: .stepCompleted(.verify, detail: "Dry run — disk untouched")))
        }

        if !plan.systemExtensions.isEmpty {
            warnings.append("\(plan.systemExtensions.count) System Extension(s) detected. Deactivate via the app or vendor instructions before removing.")
        }

        let elapsed = Date().timeIntervalSince(start)
        return PurgeResult(
            appName: plan.app.name,
            bundleID: plan.app.bundleID,
            deletionMode: plan.deletionMode,
            dryRun: plan.dryRun,
            itemResults: results,
            freedBytes: freedBytes,
            remainingPaths: remainingPaths,
            warnings: warnings,
            elapsedSeconds: elapsed
        )
    }
}
