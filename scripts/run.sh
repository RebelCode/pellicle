#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Quits only the copy this checkout built, never an installed or other worktree's Pellicle.
binary="$PWD/build/Pellicle.app/Contents/MacOS/Pellicle"
ours() {
  for pid in $(pgrep -x Pellicle); do
    [[ "$(ps -o comm= -p "$pid")" == "$binary" ]] && echo "$pid"
  done
  true
}
pids=$(ours)
if [[ -n $pids ]]; then
  kill $pids 2>/dev/null || true
  while [[ -n $(ours) ]]; do sleep 0.1; done
fi

open -g -j build/Pellicle.app
