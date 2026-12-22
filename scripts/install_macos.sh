#!/usr/bin/env bash
set -euo pipefail

# Instalador oficial de 1 linha do SiliconCut Studio para macOS Apple Silicon.
# Baixa a versão mais recente do GitHub Releases, remove quarentena do navegador,
# assina localmente no seu Mac e instala em /Applications/SiliconCut.app.

REPO="ruibarrossilva/SiliconCut"
ZIP_URL="https://github.com/${REPO}/releases/latest/download/SiliconCut-macOS-AppleSilicon.zip"
TMP_DIR="$(mktemp -d)"
APP_DEST="/Applications/SiliconCut.app"

cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

echo "==> Baixando SiliconCut Studio (Apple Silicon) de ${REPO}..."
curl -fsSL "$ZIP_URL" -o "$TMP_DIR/SiliconCut.zip"

echo "==> Extraindo aplicativo..."
ditto -x -k "$TMP_DIR/SiliconCut.zip" "$TMP_DIR"

if [ ! -d "$TMP_DIR/SiliconCut.app" ]; then
    echo "Erro: SiliconCut.app não encontrado no pacote baixado."
    exit 1
fi

echo "==> Instalando em ${APP_DEST}..."
if [ -d "$APP_DEST" ]; then
    rm -rf "$APP_DEST" 2>/dev/null || sudo rm -rf "$APP_DEST"
fi

if mv "$TMP_DIR/SiliconCut.app" "$APP_DEST" 2>/dev/null; then
    :
else
    sudo mv "$TMP_DIR/SiliconCut.app" "$APP_DEST"
fi

echo "==> Removendo quarentena e registrando assinatura local para o macOS..."
xattr -cr "$APP_DEST" 2>/dev/null || sudo xattr -cr "$APP_DEST"
codesign --force --deep --sign - "$APP_DEST" 2>/dev/null || sudo codesign --force --deep --sign - "$APP_DEST"

# Atualiza o banco do LaunchServices (Launchpad / Spotlight)
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -f "$APP_DEST" >/dev/null 2>&1 || true
fi

echo "==> SiliconCut instalado com sucesso em ${APP_DEST}!"
echo "==> Abrindo SiliconCut Studio..."
open "$APP_DEST"
