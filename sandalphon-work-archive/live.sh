#!/bin/bash
# Types a passage into a new TextEdit document in chunks, only while TextEdit is frontmost; captures the
# document window around the look-back fix; prints the resulting text; closes the document unsaved.
S=$HOME/.cache/sandalphon-work/shots
front() { osascript -e 'tell application "System Events" to return name of first process whose frontmost is true'; }
osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to make new document' >/dev/null
sleep 1.5
[[ "$(front)" == "TextEdit" ]] || { echo "TextEdit is not frontmost: aborting"; exit 1; }
osascript -e 'tell application "TextEdit" to set bounds of window 1 to {80, 80, 780, 380}' >/dev/null
type_chunk() {
  [[ "$(front)" == "TextEdit" ]] || { echo "focus left TextEdit: stopping"; return 1; }
  osascript - "$1" <<'OSA'
on run argv
  tell application "System Events"
    repeat with c in characters of (item 1 of argv)
      keystroke c
      delay 0.04
    end repeat
  end tell
end run
OSA
}
type_chunk "we got it form the " || exit 1
( for i in 1 2 3 4 5 6 7 8; do screencapture -x -R80,80,700,300 "$S/live-$i.png"; done ) &
type_chunk "store today and teh unibveraiyt was closed. " || exit 1
wait
type_chunk "put it in te box and close it please " || exit 1
sleep 0.6
screencapture -x -R80,80,700,300 "$S/live-final.png"
echo "RESULT: [$(osascript -e 'tell application "TextEdit" to get text of document 1')]"
osascript -e 'tell application "TextEdit" to close document 1 saving no' >/dev/null
