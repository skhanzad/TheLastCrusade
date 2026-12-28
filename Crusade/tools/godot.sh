#!/usr/bin/env bash
# Run Godot 4.8 (console build) on this project. Usage: tools/godot.sh [godot args...]
# Examples:
#   tools/godot.sh --headless --quit-after 600 -- --mode field --bench
#   tools/godot.sh --resolution 1600x900 -- --mode conquest --shot /abs/path/shot.png --shot-at 8
PROJ=$(cd "$(dirname "$0")/.." && pwd) || exit 1
if [[ -z "${GODOT:-}" ]]; then
  GODOT=$(command -v godot || command -v godot4 || true)
  if [[ -z "$GODOT" ]]; then
    GODOT="$HOME/Downloads/Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64_console.exe"
  fi
fi
if ! command -v "$GODOT" >/dev/null; then
  echo 'Set GODOT to the path of your Godot 4.8 executable.' >&2
  exit 1
fi
exec "$GODOT" --path "$PROJ" "$@"
