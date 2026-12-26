#!/bin/sh
# Shows that the app starts: installs what scripts/build.sh built, opens the main screens one after another on the built-in sample
# recipes, and fails if a screen stays empty or the app stops. It taps nothing, so what is on the pictures is for people to judge.
# Usage: scripts/smoke.sh <simulator-udid> <output-name> [screen...]   (all screens without names; pictures in .build/ui/<output-name>)
set -eu
cd "$(dirname "$0")/.."
sim=$1 out=.build/ui/$2 id=dk.frankbille.mealie failed="" small=$(mktemp); shift 2; only=" $* "
trap 'rm -f "$small"' EXIT
rm -rf "$out"; mkdir -p "$out"
xcrun simctl bootstatus "$sim" -b >/dev/null
xcrun simctl install "$sim" .build/dd/Build/Products/Debug-iphonesimulator/Mealie.app

# Whether there is more on a picture than the background: some different colours below the status bar.
drawn() {
  sips -Z 200 -s format bmp "$1" --out "$small" >/dev/null 2>&1 && python3 -I - "$small" <<'P'
import struct, sys
data = open(sys.argv[1], "rb").read()
start, (width, height), depth = struct.unpack_from("<I", data, 10)[0], struct.unpack_from("<ii", data, 18), struct.unpack_from("<H", data, 28)[0] // 8
row = (width * depth + 3) // 4 * 4
lines = [data[start + y * row:start + y * row + width * depth] for y in range(abs(height))]
if height > 0: lines.reverse() # stored from the bottom up
colours = {line[x:x + 3] for line in lines[len(lines) // 10:] for x in range(0, width * depth, depth)}
sys.exit(len(colours) < 30)
P
}

picture() { xcrun simctl io "$sim" screenshot "$out/$name.png" >/dev/null 2>&1; }

# <name> <launch arguments...>
open() {
  name=$1; shift; began=$(date +%s) state="stayed empty"
  pid=$(xcrun simctl launch --terminate-running-process "$sim" "$id" "$@" -AppleLanguages "(en)" -AppleLocale en_US | sed 's/.*: //')
  # A simulator on GitHub can take a minute.
  while [ "$state" != ok ] && [ $(($(date +%s) - began)) -lt 60 ]; do
    sleep 1
    if picture && drawn "$out/$name.png"; then sleep 2; picture || true; state=ok; fi # the rest of the screen may still be on its way
    # Apps in a simulator are processes of the Mac.
    kill -0 "$pid" 2>/dev/null || { state="the app has stopped"; break; }
  done
  echo "$name: $state ($(($(date +%s) - began)) s)"
  # Where its main thread is stuck.
  [ "$state" != "stayed empty" ] || sample "$pid" 1 -mayDie 2>/dev/null | awk '/Thread_/ { n++ } n == 1' | sed 's/^[ +!:|]*//' | cut -c1-160 | tail -40
  [ "$state" = ok ]
}

# Opens a screen that stays empty once more, because the simulator itself sometimes stalls on GitHub. A crash counts at once.
look() {
  case $only in "  "|*" $1 "*) ;; *) return 0;; esac
  open "$@" || { [ "$state" = "stayed empty" ] && open "$@"; } || failed="$failed $1"
}

look library -preview
look favorites -preview -screen favorites
look cookbooks -preview -screen cookbooks
look search -preview -screen search
look settings -preview -screen settings
look recipe -preview -recipe rigatoni -resetCooking
look cooking -preview -recipe rigatoni -cook 1 -timers -noPermission -resetCooking
look first-launch -resetCooking
xcrun simctl terminate "$sim" "$id" 2>/dev/null || true
[ -z "$failed" ] || { echo "Failed:$failed"; exit 1; }
