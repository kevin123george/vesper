#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

echo "▸ Installing dependencies with bun…"
bun install --frozen-lockfile 2>/dev/null || bun install

echo "▸ Typechecking with local tsc…"
./node_modules/.bin/tsc --noEmit

echo "▸ Prebuilding Android project with bun x --bun expo…"
bun x --bun expo prebuild --platform android --non-interactive

echo "▸ Building Android release APK…"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
(cd android && ./gradlew assembleRelease)

APK_PATH="$SCRIPT_DIR/android/app/build/outputs/apk/release/app-release.apk"
echo "✓ Built APK: $APK_PATH"

if [ "${1:-}" = "upload" ]; then
    echo "▸ Uploading vesper.apk to Umbrel /Home/APKs…"
    scp "$APK_PATH" umbrel@umbrel.local:/home/umbrel/umbrel/home/APKs/vesper.apk
    echo "✓ Uploaded to Umbrel /Home/APKs/vesper.apk"
fi
