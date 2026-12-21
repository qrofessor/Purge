# Purge

A lightweight, native macOS SwiftUI app uninstaller that deeply discovers, previews, terminates, unloads, deletes, and verifies complete removal of third-party apps and their leftovers.

## Features

- **Deep leftover discovery**: Inspects `Info.plist`, code-signing Team ID, `com.apple.security.application-groups` & `keychain-access-groups` entitlements, `~/Library` & `/Library` locations, Darwin cache/temp directories, `/usr/local/bin` & `/opt/homebrew/bin` symlinks, `LaunchAgents`/`LaunchDaemons` (including `AssociatedBundleIdentifiers`), `/Library/PrivilegedHelperTools`, `pkgutil` BOM receipts, legacy login items, and opt-in dotfiles & Keychain metadata.
- **Safety-first matching**:
  - Confidence tiers (`Exact`, `Likely`, `Low / Review`) with explicit match reasons on every row.
  - **Shared-vendor protection**: Detects sibling apps sharing the same Team ID or vendor prefix and leaves shared vendor folders unchecked by default (while still finding per-app subfolders inside them).
  - Never touches Apple system apps (`com.apple.*`, `/System/*`), Purge itself, parent `Library` directories, or symlink targets.
  - Surfaces active macOS System Extensions as read-only warnings.
- **Clean 7-step teardown**:
  1. Gracefully quit the app and nested helpers (falls back to `SIGKILL` after 3 s)
  2. Unload `LaunchAgents` and remove matching legacy login items
  3. Flush `cfprefsd` cache (`defaults delete`) so deleted preferences aren't written back
  4. Remove user-scope files (supports **Permanent Delete**, **Move to Trash**, **Dry Run**, and optional `brew uninstall --cask`)
  5. Single batched administrator prompt for root-owned `/Library` items, `LaunchDaemons`, and `pkgutil --forget` (delivered via `osascript` `on run argv` with strict path validation and shell escaping — no user-writable temp script)
  6. Optional `tccutil reset All`, `lsregister -u`, and opt-in Keychain entry removal
  7. Post-purge verification & exportable `.txt`/`.json` report
- **Orphaned Leftovers scanner**: Finds unmatched reverse-DNS leftovers in `~/Library` from previously removed apps.
- **Drag-and-drop**: Drop any `.app` onto the window or Dock icon to inspect and purge apps outside `/Applications`.
- **Zero external dependencies**: Built with pure Swift 6, SwiftUI, AppKit, and Security.framework.

## Requirements

- macOS 15.0 or later
- Xcode or Apple Command Line Tools with Swift 6

> **Note for macOS 27 Command Line Tools users (without Xcode):** Command Line Tools does not bundle `libSwiftUIMacros.dylib`, which `MacOSX27.0.sdk` requires for `@State`. `scripts/build-app.sh` automatically selects `MacOSX26.5.sdk` when present so builds succeed cleanly.

## Build & Install

```bash
# Build dist/Purge.app and install to ~/Applications/Purge.app
./scripts/build-app.sh --install

# Or install globally to /Applications/Purge.app
./scripts/build-app.sh --install-global
```

To build without installing:

```bash
./scripts/build-app.sh
```

The script compiles the release binary, generates `AppIcon.icns` procedurally via CoreGraphics/AppKit, validates `Info.plist`, and ad-hoc signs the bundle (`codesign --verify --deep --strict`).

## Running Tests

All tests run against isolated temporary fixture directories and never modify real apps or `~/Library`:

```bash
# With Xcode
swift test

# With macOS 27 Command Line Tools only (no Xcode)
env SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  swift test --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Permissions

- **Full Disk Access (optional)**: macOS protects certain containers (`Group Containers`, `Daemon Containers`). If Purge shows a *Limited Disk Access* banner, grant it access under *System Settings → Privacy & Security → Full Disk Access* to scan and clean those folders.
- **Dry Run**: Toggle **Dry Run** in the confirmation sheet to simulate any uninstall without deleting files.

## License

[MIT](LICENSE)
