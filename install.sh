#!/bin/zsh
# Builds Progress on this Mac and puts it in Applications. Run it again to update.
set -eu
cd "$(dirname "$0")"

[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || { echo "Progress needs macOS 13 or newer."; exit 1; }
if ! xcode-select -p >/dev/null 2>&1 || ! swift --version >/dev/null 2>&1; then
  echo "First install Apple's free developer tools: run  xcode-select --install  then run this again."
  exit 1
fi

dest=/Applications
[ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
app="$dest/Progress.app"
if [ -e "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "app.progress.menubar" ]; then
  echo "Another app called Progress is already at $app. Nothing was changed."; exit 1
fi

echo "Building (a minute or two)..."
./scripts/build-app.sh
pkill -f "$app/Contents/MacOS/ProgressApp" 2>/dev/null || true
ditto dist/Progress.app "$app"
open "$app"
echo "Done. Look for Progress in your menu bar, then click it and choose Connect Claude Code."
