#!/usr/bin/env bash
# Copy packed flipbooks into the game and give them VRAM-compressed, mipmapped import settings
# (no alpha-border fix: the flame atlases keep emission where the soot alpha is 0).
# Usage: bash Workflows/FX/install_flipbooks.sh <pack_dir>
set -e
SRC=${1:-$(dirname "$0")/out/pack}
DST=$(cd "$(dirname "$0")/../../Crusade" && pwd)/fx/textures/flipbooks
mkdir -p "$DST"
for f in fire_big fire_puff grass torch smoke_light smoke_density; do
  [ -f "$SRC/$f.png" ] || continue
  cp "$SRC/$f.png" "$DST/$f.png"
  if [ ! -f "$DST/$f.png.import" ]; then
    cat > "$DST/$f.png.import" <<IMP
[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality=true
mipmaps/generate=true
process/fix_alpha_border=false
detect_3d/compress_to=0
IMP
  fi
done
cp "$SRC/flipbooks.json" "$DST/../../../../Workflows/FX/flipbooks.json" 2>/dev/null || true
ls -la "$DST"
