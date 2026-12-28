#!/usr/bin/env bash
# Dev helper: world/tools/shot.sh <name> <cam px,py,pz,tx,ty,tz> [extra args...]
# Writes tools/out/world/<name>.png (game time 3 s). Env: MODE (conquest), RES (1600x900).
cd "$(dirname "$0")/../.."
name="$1"; cam="$2"; shift 2
mkdir -p tools/out/world
timeout 150 tools/godot.sh --resolution "${RES:-1600x900}" -- --mode "${MODE:-conquest}" --wcam "$cam" --shot "$PWD/tools/out/world/$name.png" --shot-at "${AT:-3}" "$@" 2>&1 | grep -E "WORLD|SCRIPT ERROR|ERROR: .*world|at: .*world|SHOT|Parse|shader|SHADER" | grep -v set_cursor | head -30
