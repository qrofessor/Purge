#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Purge"
BUNDLE_ID="local.purge.app"
VERSION="${PURGE_VERSION:-1.0.0}"
BUILD_NUMBER="${PURGE_BUILD:-1}"
ARCH="$(uname -m)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$DIST_DIR/${APP_NAME}.iconset"

INSTALL_APP=0
PACKAGE_RELEASE=0
INSTALL_TARGET="$HOME/Applications/${APP_NAME}.app"

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_APP=1
      ;;
    --install-global)
      INSTALL_APP=1
      INSTALL_TARGET="/Applications/${APP_NAME}.app"
      ;;
    --package)
      PACKAGE_RELEASE=1
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

echo "==> Building release binary..."
cd "$ROOT_DIR"
SDK_ARGS=()
if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]] && [[ ! -f "$(xcode-select -p)/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]]; then
  echo "    (Using MacOSX26.5.sdk because Command Line Tools does not include SwiftUIMacros)"
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  SDK_ARGS+=(--sdk "$SDKROOT")
fi
swift build -c release "${SDK_ARGS[@]}"

BIN_PATH="$(swift build -c release "${SDK_ARGS[@]}" --show-bin-path)/PurgeApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Expected binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Generating app icon..."
rm -rf "$ICONSET_DIR" "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
/usr/bin/iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> Assembling ${APP_NAME}.app bundle..."
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Purge uses Apple Events to remove matching login items and request one administrator prompt for system-level app leftovers.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>macOS Application</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>com.apple.application-bundle</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
EOF

echo "==> Validating Info.plist..."
/usr/bin/plutil -lint "$CONTENTS_DIR/Info.plist"

echo "==> Ad-hoc code signing..."
/usr/bin/codesign --force --sign - --deep "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE (v${VERSION}, build ${BUILD_NUMBER}, ${ARCH})"

if [[ "$PACKAGE_RELEASE" -eq 1 ]]; then
  ZIP_NAME="${APP_NAME}-${VERSION}-${ARCH}.zip"
  DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
  ZIP_PATH="$DIST_DIR/$ZIP_NAME"
  DMG_PATH="$DIST_DIR/$DMG_NAME"
  DMG_STAGE="$DIST_DIR/.dmg-stage"
  SUMS_PATH="$DIST_DIR/SHA256SUMS.txt"

  echo "==> Creating ZIP archive ($ZIP_NAME)..."
  rm -f "$ZIP_PATH" "$DMG_PATH" "$SUMS_PATH"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

  echo "==> Creating DMG installer ($DMG_NAME)..."
  rm -rf "$DMG_STAGE"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  /usr/bin/hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
  rm -rf "$DMG_STAGE"

  echo "==> Writing SHA256SUMS.txt..."
  (
    cd "$DIST_DIR"
    /usr/bin/shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "$SUMS_PATH"
  )
  cat "$SUMS_PATH"
fi

if [[ "$INSTALL_APP" -eq 1 ]]; then
  echo "==> Installing to $INSTALL_TARGET..."
  mkdir -p "$(dirname "$INSTALL_TARGET")"
  rm -rf "$INSTALL_TARGET"
  cp -R "$APP_BUNDLE" "$INSTALL_TARGET"
  /usr/bin/codesign --verify --deep --strict "$INSTALL_TARGET"
  echo "==> Installed: $INSTALL_TARGET"
fi
