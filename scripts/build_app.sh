#!/usr/bin/env bash
set -euo pipefail

# Compiles SiliconCut natively for Apple Silicon (arm64) and packages dist/SiliconCut.app
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Compilando SiliconCut para Apple Silicon (arm64, release)..."
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
APP_BUNDLE="$ROOT_DIR/dist/SiliconCut.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_DIR/SiliconCut" "$APP_BUNDLE/Contents/MacOS/SiliconCut"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Sources/SiliconCutEngine/Metal/Shaders.metal" "$APP_BUNDLE/Contents/Resources/Shaders.metal"

# Copy SwiftPM resource bundle containing Shaders.metal
if [ -d "$BIN_DIR/SiliconCut_SiliconCutEngine.bundle" ]; then
    cp -R "$BIN_DIR/SiliconCut_SiliconCutEngine.bundle" "$APP_BUNDLE/Contents/Resources/"
fi

# Pre-compile Metal shaders into default.metallib when Xcode metal toolchain is present
if command -v xcrun >/dev/null 2>&1; then
    echo "==> Pré-compilando Shaders.metal -> default.metallib..."
    if xcrun -sdk macosx metal -c "$ROOT_DIR/Sources/SiliconCutEngine/Metal/Shaders.metal" -o "$ROOT_DIR/dist/Shaders.air" 2>/dev/null; then
        xcrun -sdk macosx metallib "$ROOT_DIR/dist/Shaders.air" -o "$APP_BUNDLE/Contents/Resources/default.metallib" || true
        rm -f "$ROOT_DIR/dist/Shaders.air"
    fi
fi

# Ad-hoc codesign with entitlements for local macOS execution
codesign --force --deep --sign - --entitlements "$ROOT_DIR/Resources/SiliconCut.entitlements" "$APP_BUNDLE" || true

echo "==> Pronto! Bundle gerado em: $APP_BUNDLE"
echo "    Para abrir: open \"$APP_BUNDLE\""
