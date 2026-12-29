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
# Turns the wheel over the conversation and sees whether it moved.
wheel() { screencapture -x -R 1000,300,300,200 "$T/a.png"; "$T/drag" scroll "$1" "$2"; sleep 2; screencapture -x -R 1000,300,300,200 "$T/b.png"; cmp -s "$T/a.png" "$T/b.png" && { echo "FAIL: the conversation did not scroll $3"; FAILED=1; }; true; }
go() { open -a "$APP" "zenjira://$1"; }
# Presses a button of the app by its words, wherever it is.
press() { osascript - "$PID" "$1" <<'A' || { echo "FAIL: no button $1"; FAILED=1; }
on run {pid, wanted}
  tell application "System Events" to tell (first process whose unix id is (pid as integer))
    repeat with w in windows
      repeat with e in (entire contents of w)
        try
          if role of e is "AXButton" and (name of e is wanted or description of e is wanted) then
            click e
            return
          end if
        end try
      end repeat
    end repeat
  end tell
  error "not found"
end run
A
}
# What was sent to move an issue.
moves() { curl -s "http://localhost:$PORT/_log" | python3 -c '
import json, sys
sent = [x[2] for x in json.load(sys.stdin) if x[1].endswith("/issue/" + sys.argv[1] + "/transitions")]; print("--- moves", sys.argv[1], json.dumps(sent))
sys.exit(0 if sent == json.loads(sys.argv[2]) else "FAIL: " + sys.argv[3])' "$1" "$2" "$3" || FAILED=1; }
FAILED=0
defaults delete io.github.idanso.zenjira 2>/dev/null

start; shot 1-guide; stop

defaults write io.github.idanso.zenjira "NSWindow Frame main" "12 80 1000 650 0 0 1024 768 "
NOW=$(date +%s)
cat > "$ZENJIRA_HOME/state.json" <<J
{"site":{"host":"localhost","base":"http://localhost:$PORT","email":"sam@example.com","accountID":"me-1","name":"Sam Lee"},
 "settings":{"doneStatuses":["Completed"],"featureTypes":["Product Feature"],"checkForUpdates":false},"tabs":["OPS-412","OPS-398"],"seen":{"OPS-388":1798300000},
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
# Drag in the table, and see that the view remembers it.
swiftc Tests/drag.swift -o "$T/drag"
python3 - "$ZENJIRA_HOME/state.json" <<'P'
import json, sys
s = json.load(open(sys.argv[1])); s["settings"]["needsInWindow"] = False; json.dump(s, open(sys.argv[1], "w"))
P
start 9; go view/Everything; shot 2-hidden 3
"$T/drag" 669 143 709 143; shot 2-wider 1
"$T/drag" 878 143 563 143; shot 2-moved 1
"$T/drag" 78 188 78 482; shot 2-group-moved 1
python3 - "$ZENJIRA_HOME/state.json" <<'P'
import json, sys
s = json.load(open(sys.argv[1])); v = s["views"][-1]
print("--- after dragging", v.get("widths"), v.get("columns"), v.get("groupOrder"))
ok = v.get("widths", {}).get("status", 0) > 150 and v["columns"][0] == "key" and v.get("groupOrder")
s["settings"]["needsInWindow"] = True; json.dump(s, open(sys.argv[1], "w"))
sys.exit(0 if ok else "FAIL: a drag was not remembered")
P
[ $? = 0 ] || FAILED=1
stop; start 9
go issue/OPS-412; shot 3-issue 6
alive 3-issue; "$T/drag" scroll 12; shot 3-files 2
"$T/drag" 540 300 440 300; shot 3-wider 2; alive "a wider agent"
grep -qE '"agentWidth":5[56]' "$ZENJIRA_HOME/state.json" || { echo "FAIL: the width of the agent's side was not remembered"; FAILED=1; }
wheel -8 700 "beside the issue"; shot 3-beside 1
"$T/drag" full; shot 3-full 3; alive "full screen"
wheel -8 600 "in full screen"; shot 3-table 1; "$T/drag" scroll -30 600; shot 3-prompt 2
"$T/drag" close; shot 3-back 2; alive "after full screen"
go issue/OPS-388; shot 3-thread 6
# The bar jumps to a part, and the button turns the order around and is remembered.
"$T/drag" 230 251 230 251; shot 3-jump 2; "$T/drag" 526 123 526 123; shot 3-oldest 2; alive "sorted comments"
grep -q '"oldestFirst":true' "$ZENJIRA_HOME/state.json" || { echo "FAIL: the order of comments was not remembered"; FAILED=1; }
"$T/drag" 397 71 397 71; shot 3-history 2; "$T/drag" 230 71 230 71; sleep 2; "$T/drag" 526 123 526 123; sleep 1
"$T/drag" 153 167 153 167; "$T/drag" type one/two; shot 3-comment 1; "$T/drag" start; sleep 3
curl -s "http://localhost:$PORT/_log" | python3 -c '
import json, sys
sent = [x[2] for x in json.load(sys.stdin) if x[1].endswith("/issue/OPS-388/comment")]; print("--- comments sent", sent)
sys.exit(0 if len(sent) == 1 and [n["type"] for n in sent[0]["body"]["content"][0]["content"]] == ["text", "hardBreak", "text"] else "FAIL: a comment with two lines was not sent")' || FAILED=1; shot 3-sent 1
# The new comment is on top. Its Edit button opens it with the cursor at the end.
"$T/drag" 559 228 559 228; sleep 1; "$T/drag" type /three; shot 3-edit 1; "$T/drag" start; sleep 3; shot 3-edited 1; alive "editing a comment"
curl -s "http://localhost:$PORT/_log" | python3 -c '
import json, sys
log = json.load(sys.stdin); sent = [x[2] for x in log if x[0] == "PUT" and "/issue/OPS-388/comment/" in x[1]]; print("--- comments changed", sent)
new = [x for x in log if x[0] == "POST" and x[1].endswith("/issue/OPS-388/comment")]
sys.exit(0 if len(sent) == 1 and len(new) == 1 and [n.get("text") for n in sent[0]["body"]["content"][0]["content"]] == ["one", None, "two", None, "three"] else "FAIL: a comment was not changed")' || FAILED=1
go issue/OPS-398; shot 3-twins 6
"$T/drag" 672 563 672 563; "$T/drag" type "roll back"; shot 3-answer 1; "$T/drag" type /; sleep 3
grep -q '"agent", "send", "orca_session_id:abc", "roll back"' "$ORCA_LOG" || { echo "FAIL: Return did not send the message to the agent"; FAILED=1; }
"$T/drag" 175 550 175 550; shot 3-large 4
N=$(osascript -e 'tell application "System Events" to count windows of (first process whose unix id is '"$PID"')'); [ "${N:-0}" -gt 1 ] || { echo "FAIL: a click on a picture showed nothing"; FAILED=1; }
"$T/drag" close; sleep 1
"$T/drag" 535 206 535 206; shot 3-used 3
ls -R "$ZENJIRA_HOME/files" | head -20; [ -f "$ZENJIRA_HOME/files/501/errors-during-rotation.png" ] || { echo "FAIL: a picture was not loaded"; FAILED=1; }
[ -e "$ZENJIRA_HOME/files/504" ] && { echo "FAIL: a big file was loaded before anybody asked"; FAILED=1; }
go start/OPS-420; shot 4-start 6
"$T/drag" start; sleep 5
grep -q '"--surface", "terminal", "--model", "opus", "--effort", "high"' "$ORCA_LOG" || { echo "FAIL: Orca was not asked for the terminal, model and effort"; FAILED=1; }
alive Start
# A message to a session whose terminal is asleep: it is woken, and then gets the message.
stop; ORCA_MODE=asleep start 9; go issue/OPS-412; sleep 5; "$T/drag" 672 563 672 563; "$T/drag" type "go on/"; shot 4-waking 1; sleep 6; shot 4-woken 1
grep -q '"terminal", "send", "--terminal", "term_9", "--text", "go on", "--enter"' "$ORCA_LOG" || { echo "FAIL: a sleeping session did not get the message"; FAILED=1; }
# The issue has the field that this step needs, so nothing is asked.
stop; start 9; go issue/OPS-388; sleep 5; "$T/drag" 98 164 98 164; shot 4-steps 1; "$T/drag" type Comp/; shot 4-moved 4
moves OPS-388 '[{"transition": {"id": "Completed"}}]' "a move asked for a field that the issue already has"
# Here one of two fields is missing. This workflow then wants both.
go issue/OPS-405; sleep 5; "$T/drag" 98 164 98 164; sleep 1; "$T/drag" type Done/; shot 4-ask 3
press Choose; shot 4-choose 2; press Fixed; shot 4-chosen 2; press Move; shot 4-done 4; alive "moving an issue"
moves OPS-405 '[{"transition": {"id": "Done"}, "fields": {"resolution": {"id": "Fixed"}}}, {"transition": {"id": "Done"}, "fields": {"resolution": {"id": "Fixed"}, "customfield_4": {"id": "Kubernetes"}}}]' "the answers were not sent"
stop; start 7; go new-view; shot 5-view 4
stop; start 7; go switcher; shot 6-switcher 2
stop; start 9; go menu; shot 6-menu 3
stop; start 7; go settings; shot 7-settings 3
stop
defaults write -g AppleInterfaceStyle Dark 2>/dev/null; osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true' 2>/dev/null
start 9; shot 8-home-dark; go issue/OPS-412; shot 9-issue-dark 4; stop
defaults delete -g AppleInterfaceStyle 2>/dev/null
kill $MOCK 2>/dev/null
echo "--- what the pretend Orca was asked"; sort "$ORCA_LOG" | uniq -c
rm -rf "$T"
exit $FAILED
