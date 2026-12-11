#!/usr/bin/env bash
# Gera CodeShot.app (Universal: arm64 + x86_64), assina ad-hoc e cria um .dmg estilizado.
#
#   scripts/build_mac.sh                 # versão 1.0.0
#   VERSION=1.2.0 scripts/build_mac.sh
#   SKIP_DMG_LAYOUT=1 scripts/build_mac.sh   # sem AppleScript no Finder (CI/headless)
#   ARCHS="arm64" scripts/build_mac.sh       # só uma arquitetura
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="CodeShot"
VERSION="${VERSION:-$(cat VERSION 2>/dev/null || echo 1.0.0)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
ARCHS="${ARCHS:-arm64 x86_64}"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
DMG="$DIST/$APP_NAME-$VERSION.dmg"
WORK="$ROOT/build"

log() { printf '\033[1;34m▸ %s\033[0m\n' "$*"; }

rm -rf "$APP" "$WORK" "$DMG"
mkdir -p "$DIST" "$WORK"

# 1. Compilar cada arquitetura (o SwiftPM do Command Line Tools não faz multi-arch num passo só)
BINS=()
for arch in $ARCHS; do
  log "Compilando Release para $arch"
  swift build -c release --arch "$arch" --scratch-path "$ROOT/.build/$arch" -Xswiftc -Osize
  BINS+=("$(swift build -c release --arch "$arch" --scratch-path "$ROOT/.build/$arch" --show-bin-path)/$APP_NAME")
done

# 2. Montar o bundle
log "Montando $APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ "${#BINS[@]}" -gt 1 ]; then
  lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
else
  cp "${BINS[0]}" "$APP/Contents/MacOS/$APP_NAME"
fi
lipo -info "$APP/Contents/MacOS/$APP_NAME"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
# fonte do texto do editor (Poppins, licença OFL)
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/*.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# 3. Ícone (arte original gerada por código)
log "Gerando ícone"
swift scripts/make_art.swift icon "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

# 4. Assinatura com hardened runtime + entitlements.
# Usa o certificado local fixo se existir (scripts/make_signing_identity.sh): assim o macOS mantém
# as permissões entre versões. Sem ele, cai no ad-hoc (cada build vira um "app novo" para o TCC).
SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ] && security find-identity -v -p codesigning 2>/dev/null | grep -q "CodeShot Local Signing"; then
  SIGN_ID="CodeShot Local Signing"
fi
log "Assinando (${SIGN_ID:-ad-hoc})"
xattr -cr "$APP"
codesign --deep --force -s "${SIGN_ID:--}" --options runtime --entitlements Resources/CodeShot.entitlements \
  --identifier app.codeshot.CodeShot "$APP"
codesign -dr - "$APP" 2>&1 | grep designated || true

# Pacote do atualizador automático (o app baixa este zip das Releases do GitHub).
rm -f "$DIST/$APP_NAME-macOS.zip"
ditto -c -k --keepParent "$APP" "$DIST/$APP_NAME-macOS.zip"
codesign --verify --deep --strict --verbose=2 "$APP"

# 5. DMG estilizado
log "Criando DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
swift scripts/make_art.swift dmg "$STAGE/.background/background.png"

RW="$WORK/rw.dmg"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"

if [ "${SKIP_DMG_LAYOUT:-0}" != "1" ]; then
  MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
  log "Aplicando layout em $MOUNT_DIR"
  if ! osascript <<OSA
tell application "Finder"
  tell disk "$APP_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 520}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.png"
    set position of item "$APP_NAME.app" of container window to {180, 200}
    set position of item "Applications" of container window to {480, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  then
    echo "aviso: layout do Finder não aplicado (sem permissão de automação?). DMG segue funcional." >&2
  fi
  sync
  hdiutil detach -quiet "$MOUNT_DIR" || hdiutil detach -force "$MOUNT_DIR"
fi

hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
codesign --force -s "${SIGN_ID:--}" "$DMG"
rm -f "$RW"

log "Pronto"
ls -lh "$DMG"
shasum -a 256 "$DMG"
