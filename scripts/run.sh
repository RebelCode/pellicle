#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if pgrep -x Pellicle >/dev/null; then
  pkill -x Pellicle || true
  while pgrep -x Pellicle >/dev/null; do sleep 0.1; done
fi

open -g -j build/Pellicle.app
