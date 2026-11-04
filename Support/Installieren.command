#!/bin/bash
# Installiert oder aktualisiert "Personal Finance OS".
#
# DEINE DATEN BLEIBEN ERHALTEN: Sie liegen in ~/Library/Application Support/PersonalFinanceOS
# und werden von diesem Skript nicht berührt. Es wird nur das Programm ersetzt.
# Die neue Version legt vor ihrem ersten Start zusätzlich automatisch ein Backup an.
set -e
cd "$(dirname "$0")"
APP="Personal Finance OS.app"
TARGET="/Applications/$APP"

echo ""
echo "  Personal Finance OS – Installation"
echo "  -----------------------------------"
if [ ! -d "$APP" ]; then
  echo "  Fehler: \"$APP\" liegt nicht neben diesem Skript."; exit 1
fi

# Laufende App sauber beenden (Daten werden dabei gespeichert)
if pgrep -f "$TARGET/Contents/MacOS/PersonalFinanceOS" >/dev/null 2>&1; then
  echo "  Beende die laufende App …"
  osascript -e 'tell application id "ch.local.personalfinanceos" to quit' >/dev/null 2>&1 || true
  for i in $(seq 1 20); do pgrep -f "$TARGET/Contents/MacOS/PersonalFinanceOS" >/dev/null 2>&1 || break; sleep 0.5; done
fi

# Alte Version in den Papierkorb (nicht löschen – falls du zurück willst)
if [ -d "$TARGET" ]; then
  OLD="$HOME/.Trash/Personal Finance OS (alte Version $(date +%Y-%m-%d_%H%M%S)).app"
  mv "$TARGET" "$OLD"
  echo "  Alte Version liegt im Papierkorb."
fi

ditto "$APP" "$TARGET"
xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
VERSION=$(defaults read "$TARGET/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")
BUILD=$(defaults read "$TARGET/Contents/Info" CFBundleVersion 2>/dev/null || echo "?")
echo "  Installiert: Version $VERSION (Build $BUILD)"
echo "  Deine Daten: ~/Library/Application Support/PersonalFinanceOS (unverändert)"
echo ""
open "$TARGET"
