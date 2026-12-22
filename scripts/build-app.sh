#!/bin/bash
# Baut "Personal Finance OS.app" (Release, ad-hoc signiert, Hardened Runtime) und das Installationspaket.
# Aufruf:  ./scripts/build-app.sh
set -euo pipefail
set -o pipefail
cd "$(dirname "$0")/.."

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "▸ Tests ausführen"
  swift test
fi

echo "▸ Release-Build (xcodebuild – nur so entstehen die Metal-Bausteine für das lokale Sprachmodell)"
DD="build/dd"
xcodebuild -scheme PersonalFinanceOS -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DD" -skipPackagePluginValidation -skipMacroValidation \
  ONLY_ACTIVE_ARCH=YES build | grep -E "error:|warning: .*deprecated|BUILD (SUCCEEDED|FAILED)|\*\* " || true
PRODUCTS="$DD/Build/Products/Release"
BIN="$PRODUCTS/PersonalFinanceOS"
test -x "$BIN" || { echo "✗ Release-Build fehlgeschlagen"; exit 1; }

APP="build/Personal Finance OS.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PersonalFinanceOS"
# Ressourcen-Pakete der Bibliotheken (u. a. mlx-swift_Cmlx.bundle mit default.metallib)
for bundle in "$PRODUCTS"/*.bundle; do
  [ -e "$bundle" ] || continue
  ditto "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done
METALLIB="$(find "$APP/Contents/Resources" -name '*.metallib' | head -1)"
test -n "$METALLIB" || { echo "✗ Metal-Bibliothek für MLX fehlt im Paket"; exit 1; }
echo "▸ Metal-Bibliothek: ${METALLIB#$APP/}"
cp Support/Info.plist "$APP/Contents/Info.plist"
VERSION="$(cat Support/VERSION | tr -d '[:space:]')"
BUILD="${GITHUB_RUN_NUMBER:-0}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
echo "▸ Version $VERSION (Build $BUILD)"

echo "▸ App-Icon erzeugen"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
SRC="Support/Icon/AppIcon-1024.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - --options runtime --entitlements Support/PersonalFinanceOS.entitlements "$APP"
codesign --verify --verbose "$APP"
echo "▸ Entitlements:"
codesign -d --entitlements :- "$APP" 2>/dev/null || true
echo "▸ Installationspaket"
PKG="build/PersonalFinanceOS"
rm -rf "$PKG" && mkdir -p "$PKG"
ditto "$APP" "$PKG/Personal Finance OS.app"
cp Support/Installieren.command Support/LIESMICH.txt "$PKG/"
chmod +x "$PKG/Installieren.command"
(cd build && ditto -c -k --keepParent "PersonalFinanceOS" "PersonalFinanceOS-$VERSION-build$BUILD.zip")
echo "✓ Fertig: build/PersonalFinanceOS-$VERSION-build$BUILD.zip"
