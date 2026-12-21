#!/bin/bash
# Helpers for live tests in TextEdit. Every typing step first checks TextEdit is frontmost.
S=$HOME/.cache/sandalphon-work/shots
front() { osascript -e 'tell application "System Events" to return name of first process whose frontmost is true'; }
newdoc() {
  osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to make new document' >/dev/null
  sleep 1.2
  osascript -e 'tell application "TextEdit" to set bounds of window 1 to {80, 80, 880, 380}' >/dev/null
  [[ "$(front)" == "TextEdit" ]] || { echo "TextEdit not frontmost"; return 1; }
}
typ() {
  [[ "$(front)" == "TextEdit" ]] || { echo "focus left TextEdit: stopping"; return 1; }
  osascript - "$1" <<'OSA'
on run argv
  tell application "System Events"
    repeat with c in characters of (item 1 of argv)
      keystroke c
      delay 0.045
    end repeat
  end tell
end run
OSA
}
key() { # key code, modifiers e.g. "control down, option down"
  [[ "$(front)" == "TextEdit" ]] || { echo "focus left TextEdit: stopping"; return 1; }
  if [[ -n "$2" ]]; then osascript -e "tell application \"System Events\" to key code $1 using {$2}"; else osascript -e "tell application \"System Events\" to key code $1"; fi
}
text() { osascript -e 'tell application "TextEdit" to get text of document 1'; }
shot() { screencapture -x -R80,80,800,300 "$S/$1.png"; }
closedoc() { osascript -e 'tell application "TextEdit" to close document 1 saving no' >/dev/null; }
