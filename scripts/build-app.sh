#!/bin/bash
# Baut "Personal Finance OS.app" (Release), signiert ad-hoc mit Sandbox-Entitlements OHNE Netzwerkrecht.
# Aufruf:  ./scripts/build-app.sh            → mit App-Sandbox (empfohlen)
#          ./scripts/build-app.sh --no-sandbox  → ohne Sandbox (nur zur Fehlersuche)
set -euo pipefail
set -o pipefail
cd "$(dirname "$0")/.."

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "▸ Tests ausführen"
  swift test
fi

echo "▸ Release-Build"
swift build -c release --product PersonalFinanceOS
BIN="$(swift build -c release --show-bin-path)/PersonalFinanceOS"

APP="build/Personal Finance OS.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PersonalFinanceOS"
cp Support/Info.plist "$APP/Contents/Info.plist"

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

if [[ "${1:-}" == "--no-sandbox" ]]; then
  codesign --force --sign - "$APP"
  echo "⚠︎ Ohne Sandbox signiert."
else
  codesign --force --sign - --entitlements Support/PersonalFinanceOS.entitlements "$APP"
fi
codesign --verify --verbose "$APP"
echo "▸ Entitlements:"
codesign -d --entitlements :- "$APP" 2>/dev/null || true
echo "✓ Fertig: $APP"
echo "  Installieren: In den Ordner /Programme ziehen. Erster Start: Rechtsklick → Öffnen."
