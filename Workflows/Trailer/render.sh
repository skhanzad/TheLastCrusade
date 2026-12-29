#!/usr/bin/env bash
# Render the trailer sequences for assemble.py: 1920x1080 PNG frames (cinema's own capture) and the
# game sound (Godot Movie Maker AVI, used only for its PCM track), fixed 30 fps.
# Usage: Workflows/Trailer/render.sh [seq ...]        default: dawn field dusk siege night aftermath
# Env:   SSAA=1.5  supersample the 3D render (slower)
# The GPU is shared with other work: check nvidia-smi before a full render.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
GAME="$ROOT/Crusade"
OUT="$HERE/renders"
SEQS=("$@")
[ ${#SEQS[@]} -eq 0 ] && SEQS=(dawn field dusk siege night aftermath)
for s in "${SEQS[@]}"; do
  d="$OUT/$s"
  rm -rf "$d"
  mkdir -p "$d"
  win=$(cygpath -m "$d" 2>/dev/null || echo "$d")
  extra=()
  [ -n "${SSAA:-}" ] && extra+=(--ssaa "$SSAA")
  t0=$(date +%s)
  (cd "$GAME" && timeout 3000 tools/godot.sh --write-movie "$win/audio.avi" --fixed-fps 30 --disable-vsync \
      res://Cinema.tscn -- --cinema res://cinema/shotlists/trailer.gd --seq "$s" --out "$win" "${extra[@]}") > "$d/log.txt" 2>&1
  rc=$?
  n=$(ls "$d/frames" 2>/dev/null | wc -l)
  echo "== $s: exit $rc, $n frames, $(( $(date +%s) - t0 )) s"
  grep -E "CINEMA   (cut|sync)|sync never|CINEMA_DONE" "$d/log.txt"
done
