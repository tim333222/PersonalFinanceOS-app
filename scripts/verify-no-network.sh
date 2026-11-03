#!/bin/bash
# Prüft das gebaute App-Bundle: keine Netzwerk-Entitlements, keine Netzwerk-Frameworks gelinkt.
set -euo pipefail
APP="${1:-build/Personal Finance OS.app}"
BIN="$APP/Contents/MacOS/PersonalFinanceOS"
echo "▸ Entitlements"
if codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "network"; then
  echo "✗ Netzwerk-Entitlement gefunden!"; exit 1
fi
echo "  ok – kein Netzwerkrecht"
echo "▸ Gelinkte Bibliotheken"
otool -L "$BIN" | tee /dev/stderr | grep -E "Network.framework|WebKit.framework" && { echo "✗ Netzwerk-Framework gelinkt!"; exit 1; } || true
echo "✓ Keine Netzwerk-Frameworks gelinkt."
