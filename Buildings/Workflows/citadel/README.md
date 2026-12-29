# Citadel building set (procedural, pure Python + numpy)

Builds every building, wall piece and gate of both cultures at true scale, with one shared material,
pre-fractured `_frac.glb` chunk files and `_site.glb` construction kits.

```bash
python Buildings/Workflows/citadel/textures.py [Name ...]   # ComfyUI (local Z-Image Turbo) source textures -> Textures/src
python Buildings/Workflows/citadel/pbr.py                   # -> Crusade/assets/buildings/look/albedo.png + normal.png (texture arrays)
python Buildings/Workflows/citadel/build.py [Model ...]     # -> <Model>.glb, _frac.glb, _site.glb, .import, bounds.json, meta.json
bash Crusade/tools/import.sh                                # import into Godot (locked; never run --import yourself)
bash Crusade/tools/godot.sh --resolution 1600x900 res://assets/buildings/lab/building_lab.tscn -- \
     --lab-models RoyalKeep --lab-out D:/abs/dir [--lab-views rts,mid,ground,close,top] [--lab-site 0.1,0.5,0.9] [--lab-frac 0.25]
```
The lab writes `<dir>/<Model>_<view>.png` (and `_siteNN_` for construction progress, exploded chunks with `--lab-frac`).

## Files
| File | What |
| --- | --- |
| `kit.py` | Geometry kernel: `Kit` builder, layers, construction classes, tessellation, baked AO, GLB writer |
| `arch.py` | Architecture: sides/facades, arches (`arch_wall`), windows, slits, doors, battlements, machicolations, hoardings, roofs, domes, towers, curtains, talus |
| `props.py` | Yard props: barrels, crates, sacks, jars, hay, wood, stone, carts, wells, troughs, trees, gardens, fences, banners, flags, awnings, ovens, forges, racks, butts, noria |
| `export.py` | Main model export, Voronoi fracture, construction-site kit (scaffold, frames, crane, yard) |
| `crusader.py`, `ayyubid.py` | Building definitions + `TABLE` (`placeholder()` is the stub for new ones) |
| `walls.py` | Siege/town wall kit -> `assets/props`: Kingdom/Sultanate Wall (6.2 m segment, walk 6.0 m, merlons 8.6 m, outer face -Z), Tower (+Z = out of town, door -Z), Gate (8 x 7.4 m gate tower, 3.6 m passage, leaves at z 0.42), Ruin |
| `village.py` | Rural village houses -> `assets/buildings/village` (kind `village`, `PLAIN`: no fracture/site, Detail merged into Main): Levantine stone, lime-washed and mud-brick houses with earth roofs on beams, a courtyard farm, a domed qubba house, a two-storey house, an olive press, an animal pen, a hut; Frankish casale house, hall house, village chapel. Placed by `world/life/life.gd` (`HOUSE_MODELS`, one MultiMesh per model per village) |
| `build.py` | CLI; writes Godot `.import` files mapping material `Masonry` -> `look/building.tres`, `Inner` -> `look/building_inner.tres` |
| `pbr.py`, `textures.py` | Texture arrays and their sources (`pbr.PICK` chooses the candidate, `pbr.GRADE` tones it down) |

## Conventions
- Metres, Godot axes: +Y up, **the entrance faces +Z**, origin at ground level in the centre of the footprint.
- Stay inside the footprint given in the building's `TABLE` entry (overhangs <= 0.5 m; yard props may sit
  on the edge). Under-ground skirts go down to y = -1.2 so slopes never show gaps.
- One material for everything. Each face carries a **layer** (`L['FrankAshlar']` ... see `kit.LAYERS`; texture
  scale in metres is in that table, UVs are world-scale and continuous across faces) and a **class**:
  `STRUCT` masonry (default) · `ROOF` coverings (tiles, lead, shingle, dome skins) · `DECOR` props, appear when
  finished · `TIMBERWORK` hoardings/galleries (go on with the roof) · `CLOTH` banners (team colour, wind) ·
  `FOLIAGE` trees (wind). Use `with K.cls_as(ROOF):` etc.
- **Solids** (`solid=True`, the default for `box/block/hexa/prism/prism_y/lathe/cyl/beam`) must be closed and
  **convex**; they are what the fracture cuts. Anything non-convex is built from several convex solids
  (`arch_wall` does this for arched openings). `solid=False` pieces are details (attached whole to a chunk).
  Small DECOR pieces go to the `Detail` node automatically (drawn up to 260 m).
- Ayyubid pieces never get cross-shaped loops (oillets are Frankish): use `walls.ay_loop` / `walls.loop_niche`
  (tall plain slit, splayed cheeks, plain ring with no dark voussoirs beside the slit) and keep putlog holes clear
  of loops (`putlogs(..., skip=...)`).
- Faces must be planar convex polygons; `quad()` is one-sided (counter-clockwise seen from the front), use
  `two_sided=True` for cloth/leaves.
- Frames: `with K.at(x, y, z, yaw):` composes translation + yaw. Facade helpers work in a frame whose plane is
  z = 0 facing +Z; `for w, width in sides(K, sx, sz):` visits the four faces of a centred block.
- Construction site: register big masses for scaffolding with `K.mass_rect/mass_round` (towers, curtains and
  `tower_*` do it themselves) and roof frames with `K.frame(...)` (the roof helpers do it). `K.no_scaffold = True`
  for single-storey sheds.
- Gates: `door(..., node_prefix=True)` creates `LeftDoor`/`RightDoor` nodes hinged at the jambs (the game swings them).
- Respect: churches keep their crosses; Islamic buildings get geometric/vegetal ornament only — **no inscriptions,
  no Qur'an verses, shahada or names of God** anywhere.

## Output (per model)
- `<Model>.glb`: nodes `Main`, `Detail` (+ `LeftDoor`/`RightDoor`, other marked nodes); one primitive each, material `Masonry`.
  Vertex data: UV = texture coords, UV2 = (layer, class), COLOR = baked AO x tint (rgb), sway weight (a).
- `<Model>_frac.glb`: `chunk_<n>` nodes (20-150, bigger at the base), pivot at the chunk centroid, same model space;
  primitives `Masonry` (outer skin) and `Inner` (cut faces, `RubbleCore` layer). Voronoi sites get denser with
  height and near the outer faces (parapets and merlons shatter, the base breaks in big blocks); cut faces larger
  than 0.5 m2 are displaced into broken-stone relief (boundary kept exact, so chunks stay closed and fit at rest).
  A module can force counts with a `CHUNKS = {Model: n}` dict (walls.py does). The `.import` uses the `keep`
  importer: fx/frac.gd parses the raw .glb at runtime (the lab does the same with `--lab-frac`).
- `<Model>_site.glb`: `Ground`, `Footing`, `Scaffold`, `Frame`, `Crane` + `CraneWheel` (pivot on the axle), `Yard`.
- `meta.json` (in `assets/buildings`): size, bounds, `struct` (masonry top), `roof` (roof top), tris, chunks, crane axis.
  `rts/visuals.gd` stages construction from it.
