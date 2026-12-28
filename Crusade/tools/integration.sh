#!/usr/bin/env bash
# Integration check across all modules. Usage: tools/integration.sh [quick]
# Runs every battle mode headless, reports script errors and perf, then takes screenshots.
cd "$(dirname "$0")/.."
OUT="$PWD/tools/out/integration"
mkdir -p "$OUT"
G=tools/godot.sh
fail=0
run() { # name, timeout, args...
  local name=$1 to=$2; shift 2
  timeout "$to" $G "$@" > "$OUT/$name.log" 2>&1
  local errs=$(grep -cE "SCRIPT ERROR|Parse Error|Invalid call|Invalid access|Nonexistent function|null instance" "$OUT/$name.log")
  local bench=$(grep "^BENCH" "$OUT/$name.log" | tail -n 3 | sed 's/^/    /')
  local mods=$(grep "^MODULE" "$OUT/$name.log" | sed 's/MODULE //' | tr '\n' ' ')
  echo "== $name: errors=$errs"
  echo "   modules: $mods"
  grep -E "^TIMING setup|^BATTLE_READY|^BATTLE_ENDED|^QUIT_AFTER" "$OUT/$name.log" | sed 's/^/   /'
  [ -n "$bench" ] && echo "$bench"
  if [ "$errs" -gt 0 ]; then fail=1; grep -E -A2 "SCRIPT ERROR|Parse Error" "$OUT/$name.log" | sort | uniq -c | sort -rn | head -n 12 | sed 's/^/   ! /'; fi
}
run field_headless 240 --headless -- --mode field --autoplay --quit-after 90 --bench
run conquest_headless 300 --headless -- --mode conquest --autoplay --timescale 4 --quit-after 120 --bench
run siege_headless 240 --headless -- --mode siege --autoplay --quit-after 60 --bench
if [ "$1" != "quick" ]; then
  run field_big 300 --headless -- --mode field --autoplay --scale 2.5 --quit-after 90 --bench
  run shot_field 200 --resolution 1600x900 -- --mode field --autoplay --shot "$OUT/field.png" --shot-at 35 --shots 3 --shot-every 8
  run shot_conquest 200 --resolution 1600x900 -- --mode conquest --shot "$OUT/conquest.png" --shot-at 5
fi
echo "RESULT: $([ $fail -eq 0 ] && echo PASS || echo FAIL)  logs in $OUT"
