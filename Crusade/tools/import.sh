#!/usr/bin/env bash
# Re-import assets and refresh the global class cache. Serialised by a lock directory
# so parallel agents never run two imports at once. Usage: tools/import.sh
set -o pipefail
PROJ=$(cd "$(dirname "$0")/.." && pwd) || exit 1
LOCK="$PROJ/.import_lock"
locked=false
for i in $(seq 1 900); do
  if mkdir "$LOCK" 2>/dev/null; then locked=true; break; fi
  # stale lock (> 20 min) is broken automatically
  if [ -d "$LOCK" ] && [ $(( $(date +%s) - $(stat -c %Y "$LOCK") )) -gt 1200 ]; then rmdir "$LOCK"; fi
  sleep 2
done
if [[ "$locked" != true ]]; then echo "Import lock timeout" >&2; exit 1; fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
echo "IMPORT start $(date +%T)"
"$PROJ/tools/godot.sh" --headless --import 2>&1 | grep -v "^$" | tail -n 40 || exit 1
echo "IMPORT done $(date +%T)"
