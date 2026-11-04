#!/bin/bash
# Prüft das gebaute App-Paket: keine eingehenden Verbindungen erlaubt, Signatur gültig, Icon vorhanden.
set -euo pipefail
APP="${1:-build/Personal Finance OS.app}"
codesign --verify --verbose "$APP"
if codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "network.server"; then
  echo "✗ App darf keine eingehenden Verbindungen annehmen"; exit 1
fi
test -f "$APP/Contents/Resources/AppIcon.icns" || { echo "✗ Icon fehlt"; exit 1; }
echo "✓ Paket in Ordnung (keine eingehenden Verbindungen, Icon vorhanden, Signatur gültig)"
