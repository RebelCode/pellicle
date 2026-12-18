#!/bin/bash
# Launches a Debug build in quiet mode, screenshots every window a pellicle:// debug route opens, then quits it.
#
#   scripts/shot.sh <app-path> <out-dir> <name> <pellicle-url> [wait-seconds] [extra app arguments]
#   scripts/shot.sh build/Pellicle.app shots editor "pellicle://debug/open-editor?file=$PWD/docs/images/editor.png&demo=1" 3 -appearance dark
#
# The copy runs from its binary, so it gets its own PID and never touches another running Pellicle.
# Quiet mode keeps it behind other windows, never active, and on scratch settings and history.
set -euo pipefail

if [[ $# -lt 4 ]]; then
  sed -n '4p' "$0" | sed 's/^# *//'
  exit 2
fi

app=$1 out=$2 name=$3 url=$4
wait_seconds=${5:-2}
extra=("${@:6}")

root="$(cd "$(dirname "$0")/.." && pwd)"
helper="$root/build/pellicle-windows"
source="$root/scripts/pellicle-windows.swift"
if [[ ! -x $helper || $source -nt $helper ]]; then
  mkdir -p "$root/build"
  swiftc -O "$source" -o "$helper.$$"
  mv -f "$helper.$$" "$helper"
fi

executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Contents/Info.plist")
binary="$app/Contents/MacOS/$executable"
[[ -x $binary ]] || { echo "No executable at $binary" >&2; exit 1; }
mkdir -p "$out"
log="$out/$name.log"

"$binary" -pellicleQuiet YES -pellicleURL "$url" ${extra[@]+"${extra[@]}"} >"$log" 2>&1 &
pid=$!
disown "$pid"
container="${TMPDIR:-/tmp}"
container="${container%/}/pellicle-quiet-$pid"

quit() {
  if kill -0 "$pid" 2>/dev/null; then
    kill -TERM "$pid" 2>/dev/null || true
    for _ in $(seq 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$pid" 2>/dev/null || true
  fi
  rm -rf -- "$container"
}
trap quit EXIT

frontmost=0
polls=$(awk -v s="$wait_seconds" 'BEGIN { print int(s * 5) }')
for _ in $(seq "$polls"); do
  kill -0 "$pid" 2>/dev/null || { echo "Pellicle exited early, see $log" >&2; exit 1; }
  [[ $("$helper" frontmost) == "$pid" ]] && frontmost=$((frontmost + 1))
  sleep 0.2
done

count=0
while read -r id size placement; do
  count=$((count + 1))
  file="$out/$name-$count.png"
  screencapture -l "$id" -o -x "$file"
  echo "$file $size window=$id $placement"
done < <("$helper" list "$pid")

(( count > 0 )) || echo "No windows on screen for PID $pid, see $log" >&2
if (( frontmost > 0 )); then echo "WARNING: Pellicle was frontmost in $frontmost samples" >&2; else echo "frontmost: never"; fi
(( count > 0 ))
