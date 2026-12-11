#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$MACOS_DIR/.." && pwd)"
BUILD_DIR="$MACOS_DIR/build"

# Single brand constant read from config/brand.json
APP_NAME="$(python3 -c "import json; print(json.load(open('$REPO_ROOT/config/brand.json'))['appName'])")"
BUNDLE_ID="$(python3 -c "import json; print(json.load(open('$REPO_ROOT/config/brand.json'))['bundleId'])")"

APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

export CLANG_MODULE_CACHE_PATH="/tmp/vesper-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="/tmp/vesper-module-cache"

cd "$MACOS_DIR"

echo "▸ Building ${APP_NAME} (Release)…"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/Vesper"
if [ ! -f "$BIN_PATH" ]; then
    echo "Error: Vesper binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "▸ Generating Retina AppIcon.icns…"
mkdir -p "$BUILD_DIR"
swift "$SCRIPT_DIR/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$BUILD_DIR/AppIcon.icns"

echo "▸ Assembling ${APP_BUNDLE}…"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
cp "$BUILD_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" << PLIST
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
    <string>1.0.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>NSHumanReadableCopyright</key>
    <string>© 2026 Atelier Astra.</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Vesper connects to your Jellyfin server on your local network or Tailscale.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "▸ Signing ${APP_NAME}.app (ad-hoc)…"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [ "${1:-}" = "install" ]; then
    echo "▸ Installing to /Applications/${APP_NAME}.app…"
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
    codesign --verify --deep --strict "/Applications/${APP_NAME}.app"
    echo "✓ Installed /Applications/${APP_NAME}.app"
else
    echo "✓ Built $APP_BUNDLE"
fi
