#!/bin/bash
# Runs the real app against the pretend Jira and Orca, and takes pictures. Needs a Mac; meant for the build server.
# Usage: CI=1 bash Tests/screens.sh <ZenJira.app> <folder for the pictures>
set -uo pipefail
cd "$(dirname "$0")/.."
[ -n "${CI:-}" ] || { echo "This changes the settings of ZenJira and the look of this Mac. Run it with CI=1 if that is fine."; exit 1; }
SHOTS="$2"; mkdir -p "$SHOTS"; T="$(mktemp -d)"; PORT=18099
cp -R "$1" "$T/ZenJira.app"; APP="$T/ZenJira.app"
/usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
python3 Tests/mock_jira.py $PORT & MOCK=$!
export ZENJIRA_TEST_TOKEN=good ZENJIRA_HOME="$T/data" ZENJIRA_ORCA="$PWD/Tests/mock_orca.py" ORCA_LOG="$T/orca.log"
mkdir -p "$ZENJIRA_HOME"; : > "$ORCA_LOG"
BIN="$APP/Contents/MacOS/ZenJira"
start() { "$BIN" > "$T/out.log" 2>&1 & PID=$!; sleep "${1:-7}"; }
stop() { kill $PID 2>/dev/null; wait $PID 2>/dev/null; }
# A frozen app answers no Apple event. Then write down what it was busy with.
alive() { osascript -e 'with timeout of 6 seconds' -e 'tell application "System Events" to tell (first process whose unix id is '"$PID"') to get name of window 1' -e 'end timeout' > /dev/null 2>"$T/alive" && return
  cat "$T/alive"; echo "FAIL: the app froze at $1"; FAILED=1; sample "$PID" 2 -file "$T/sample" > /dev/null 2>&1; sed -n '/Call graph/,/Total number/p' "$T/sample" | cut -c1-220 | head -90; }
shot() { sleep "${2:-2}"; screencapture -x "$SHOTS/$1.png" || echo "no picture of $1"; kill -0 $PID 2>/dev/null || { echo "The app stopped before $1"; cat "$T/out.log"; FAILED=1; }; }
go() { open -a "$APP" "zenjira://$1"; }
FAILED=0
defaults delete io.github.idanso.zenjira 2>/dev/null

start; shot 1-guide; stop

defaults write io.github.idanso.zenjira "NSWindow Frame main" "12 80 1000 650 0 0 1024 768 "
NOW=$(date +%s)
cat > "$ZENJIRA_HOME/state.json" <<J
{"site":{"host":"localhost","base":"http://localhost:$PORT","email":"sam@example.com","accountID":"me-1","name":"Sam Lee"},
 "settings":{"doneStatuses":["Completed"],"featureTypes":["Product Feature"],"checkForUpdates":false},"tabs":["OPS-412","OPS-398"],
 "starts":{"OPS":{"repo":"r1","agent":"claude","template":"implement","models":{"claude":"opus"},"efforts":{"claude":"high"}}},"notes":{"OPS-412":"Next: test with two replicas and check the pool drains."},"sessions":{"OPS-412":{"worktree":"r2::/w/ops-412","agent":"claude","started":$NOW}},
 "suggestions":[{"id":"s1","key":"OPS-412","kind":"comment","value":"Secret reload is ready. Draft pull request **#218** is open.","agent":"Claude Code","made":$NOW,"state":"waiting"}],
 "views":[{"id":"mine","name":"My work","rules":[{"id":"a","field":"assignee","not":false,"values":["@me"]},{"id":"b","field":"status","not":true,"values":["@done"]}],"short":true},
          {"id":"asked","name":"I asked for","rules":[{"id":"c","field":"reporter","not":false,"values":["@me"]},{"id":"d","field":"assignee","not":true,"values":["@me"]},{"id":"g","field":"status","not":true,"values":["@done"]}],"columns":["status","assignee","key"]},
          {"id":"features","name":"Platform features","rules":[{"id":"e","field":"type","not":false,"values":["@features"]},{"id":"f","field":"status","not":true,"values":["@done"]}],"tree":true,"columns":["key"]},
          {"id":"all","name":"Everything","rules":[{"id":"h","field":"status","not":true,"values":["@done"]}],"grouping":"status","columns":["status","assignee","key"]}]}
J
start; shot 1-guide-agents; stop
defaults write io.github.idanso.zenjira guideDone -bool true
start 9; shot 2-home
go view/Everything; shot 2-groups 3
stop
for z in warm none n r h p x nrh fl none n r h p x nrh fl; do
  FAILED=0; export ZJ=$z; [ $z = none -o $z = warm ] && export ZJ=""
  start 6; go issue/OPS-412; shot "try-$z" 5
  osascript -e 'with timeout of 6 seconds' -e 'tell application "System Events" to tell (first process whose unix id is '"$PID"') to get name of window 1' -e 'end timeout' > /dev/null 2>&1 && echo "RESULT without $z: works" || echo "RESULT without $z: frozen"
  if false; then sample "$PID" 1 -file "$T/sample" > /dev/null 2>&1; echo "DEEP"; grep -v '???' "$T/sample" | sed -n '/Call graph/,/Total number/p' | sed 's/^[ +!:|0-9]*//' | uniq | head -400 | tail -330; fi
  kill -9 $PID; wait $PID 2>/dev/null
done
exit 0
