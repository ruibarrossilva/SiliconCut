#!/usr/bin/env bash
set -euo pipefail

# Compiles SiliconCut natively for Apple Silicon (arm64) and packages:
#   1) dist/SiliconCut.app (full macOS application bundle with AppIcon.icns & Metal shaders)
#   2) dist/SiliconCut-Installer-AppleSilicon.pkg (official macOS Installer -> /Applications/SiliconCut.app)
#   3) dist/SiliconCut-macOS-AppleSilicon.dmg (DMG with SiliconCut.app + Applications symlink)
#   4) dist/SiliconCut-macOS-AppleSilicon.zip (portable app archive)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="1.1.0"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/SiliconCut.app"

echo "==> Compilando SiliconCut v${VERSION} para Apple Silicon (arm64, release)..."
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

rm -rf "$DIST_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# 1. Binary, Info.plist, PkgInfo, and Metal shader resources
cp "$BIN_DIR/SiliconCut" "$APP_BUNDLE/Contents/MacOS/SiliconCut"
chmod +x "$APP_BUNDLE/Contents/MacOS/SiliconCut"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf "APPLSCUT" > "$APP_BUNDLE/Contents/PkgInfo"
cp "$ROOT_DIR/Sources/SiliconCutEngine/Metal/Shaders.metal" "$APP_BUNDLE/Contents/Resources/Shaders.metal"

# 2. Generate native macOS AppIcon.icns
echo "==> Gerando ícone nativo AppIcon.icns..."
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

# 3. Pre-compile Metal shaders into default.metallib when Xcode Metal toolchain is installed
if command -v xcrun >/dev/null 2>&1; then
    echo "==> Pré-compilando Shaders.metal -> default.metallib..."
    if xcrun -sdk macosx metal -c "$ROOT_DIR/Sources/SiliconCutEngine/Metal/Shaders.metal" -o "$DIST_DIR/Shaders.air" 2>/dev/null; then
        xcrun -sdk macosx metallib "$DIST_DIR/Shaders.air" -o "$APP_BUNDLE/Contents/Resources/default.metallib" || true
        rm -f "$DIST_DIR/Shaders.air"
    else
        echo "    (Metal CLI indisponível; o app usará compilação em tempo real com EmbeddedMetalShaders.)"
    fi
fi

# 4. Clean ad-hoc codesign WITHOUT conflicting sandbox/hardened-runtime entitlements
echo "==> Assinando bundle SiliconCut.app (ad-hoc limpo para Apple Silicon)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

# 5. Build official macOS .pkg Installer (installs directly to /Applications/SiliconCut.app)
echo "==> Criando instalador nativo macOS (.pkg) -> /Applications/SiliconCut.app..."
PKG_COMPONENT="$DIST_DIR/SiliconCut-component.pkg"
PKG_FINAL="$DIST_DIR/SiliconCut-Installer-AppleSilicon.pkg"
pkgbuild \
    --component "$APP_BUNDLE" \
    --install-location "/Applications" \
    --identifier "com.siliconcut.studio" \
    --version "$VERSION" \
    "$PKG_COMPONENT"

productbuild \
    --package "$PKG_COMPONENT" \
    "$PKG_FINAL"
rm -f "$PKG_COMPONENT"

# 6. Build polished .dmg with SiliconCut.app + Applications drag-and-drop shortcut
echo "==> Criando imagem de disco (.dmg) com atalho para Aplicativos..."
DMG_STAGE="$DIST_DIR/dmg_stage"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/SiliconCut.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create \
    -volname "SiliconCut Studio" \
    -srcfolder "$DMG_STAGE" \
    -ov -format UDZO \
    "$DIST_DIR/SiliconCut-macOS-AppleSilicon.dmg"
rm -rf "$DMG_STAGE"

# 7. Build portable .zip archive
echo "==> Criando arquivo portátil (.zip)..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/SiliconCut-macOS-AppleSilicon.zip"

echo "==> Build completo! Artefatos gerados:"
ls -lh "$DIST_DIR"
