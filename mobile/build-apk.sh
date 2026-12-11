#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export PATH="/opt/homebrew/bin:$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"

echo "▸ Installing dependencies with bun…"
bun install --frozen-lockfile 2>/dev/null || bun install

echo "▸ Typechecking with local tsc…"
./node_modules/.bin/tsc --noEmit

echo "▸ Running core tests with bun test…"
bun test

if [ ! -d "$SCRIPT_DIR/android" ]; then
    echo "▸ Prebuilding Android project with bun x --bun expo…"
    CI=1 bun x --bun expo prebuild --platform android --no-install
fi

echo "▸ Building universal adaptive Android APK (Phone + Tablet: arm64-v8a + x86_64)…"
(
  cd android
  NODE_ENV=production ./gradlew :app:assembleRelease -PreactNativeArchitectures=arm64-v8a,x86_64
)

mkdir -p "$SCRIPT_DIR/build"
APK_SRC="$SCRIPT_DIR/android/app/build/outputs/apk/release/app-release.apk"
APK_OUT="$SCRIPT_DIR/build/vesper.apk"
cp "$APK_SRC" "$APK_OUT"

echo "✓ Built adaptive Phone + Tablet APK: $APK_OUT ($(du -h "$APK_OUT" | cut -f1))"

if [ "${1:-}" = "upload" ]; then
    echo "▸ Uploading vesper.apk to Umbrel /Home/APKs…"
    scp "$APK_OUT" umbrel@umbrel.local:/home/umbrel/umbrel/home/APKs/vesper.apk
    echo "✓ Uploaded to Umbrel /Home/APKs/vesper.apk"
fi
