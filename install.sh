#!/bin/bash
# Builds ZenJira on this Mac and installs it in ~/Applications, or in /Applications if it is already there.
# Usage: bash install.sh            build, install and open
#        bash install.sh --remove   quit and delete the app (keeps your views, notes and token)
set -uo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/ZenJira.app"
if [ ! -d "$APP" ] && [ -d /Applications/ZenJira.app ] && [ -w /Applications/ZenJira.app ]; then APP=/Applications/ZenJira.app; fi
quit_app() {
  # Only the app itself. The MCP servers that agents started keep running.
  # -a, because during an update from the app it is the app that runs this script, and pkill skips those by default.
  local app='/ZenJira.app/Contents/MacOS/ZenJira$' i
  pkill -a -f "$app" 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -a -f "$app" >/dev/null 2>&1 || break; sleep 0.5; done
  return 0
}

if [ "${1:-}" = "--remove" ]; then quit_app; rm -rf "$APP"; echo "Removed $APP"; exit 0; fi

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple's command line tools are needed. Run this, wait for it to finish, then run install.sh again:"
  echo "    xcode-select --install"
  exit 1
fi

BUILD="$(mktemp -d)"; trap 'rm -rf "$BUILD"' EXIT
NEW="$BUILD/ZenJira.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources" "$HOME/Applications"
{ sw_vers; xcrun swiftc --version; } > build.log 2>&1

echo "Building, this takes about a minute..."
if ! xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    Sources/main.swift Sources/Core/*.swift Sources/App/*.swift -o "$NEW/Contents/MacOS/ZenJira" >> build.log 2>&1; then
  grep -E "error:" build.log | head -20
  echo "The build failed. The full output is in $(pwd)/build.log"
  exit 1
fi
cp Resources/Info.plist "$NEW/Contents/Info.plist"
cp Resources/agent-instructions.md Resources/AppIcon.icns get.sh "$NEW/Contents/Resources/"
# Tells the app that it can update itself by building the next version here.
/usr/libexec/PlistBuddy -c "Add :BuiltOnThisMac bool true" "$NEW/Contents/Info.plist" >> build.log 2>&1
if ! codesign --force --sign - "$NEW" >> build.log 2>&1; then echo "Signing failed, see build.log"; exit 1; fi

rm -rf "$APP"
mv "$NEW" "$APP"
echo "Installed $APP" | tee -a build.log
# In a process group of its own, so that it also finishes when quitting the app ends this script.
restart() { quit_app; open "$APP"; }
set -m
restart < /dev/null &
set +m
wait $!
echo "ZenJira is open. Follow the two steps in its window."
