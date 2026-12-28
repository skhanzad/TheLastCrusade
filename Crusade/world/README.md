# World module (`res://world/`)

Entry: `world.gd` (`extends TerrainApi`). Builds the battlefield for a `BattleSetup`
(seed, biome `levant|desert|river|coast`, `map_size` rounded to 128 m, 512..4096) and answers
all `TerrainApi` queries from the exact heightfield.

## Layout
| file | role |
|---|---|
| `gen/terrain_gen.gd` | generator: plan (bases, coast, rivers/wadis, villages, pads) -> 8 m noise -> 4 m coarse features (river valleys, coast, pads) -> A* roads (8 m grid, reuse bonus, graded) -> B-spline 1 m fine heights + detail tiles + road/river carving + fords -> 2 m control maps. All hot loops run on worker `Thread`s (`Ctx` subclasses touching only their own members: GDScript serialises cross-object access). |
| `render/terrain_render.gd` | 128 m chunks x 4 LOD grid meshes (1/2/4/8 m, skirts) switched by visibility ranges, GPU-displaced from an R32F height texture (texelFetch, exact); chunked `HeightMapShape3D` collision (layer 1); coarse outer ring + far rings to the horizon. |
| `render/ground_textures.gd` | 13-layer Texture2DArrays (albedo BC1, normal BC5, roughness) from `assets/generated/ground` (+ library fallbacks); cached in `world/cache/` (shipped) or `user://world_cache/`. Layer order = `terrain.gdshader` contract. |
| `shaders/terrain.gdshader` | splat: biome rules + control maps -> top-4 layers, height blending, triplanar cliffs, rotated farmland furrows, macro breakup, distance re-tiling, wet banks, burn/char channel. |
| `render/water.gd`, `shaders/water.gdshader` | river ribbons along the analytic river frames (flow UVs), sea plane (coast), refraction + depth absorption + shore foam; bridges (Bridge prop chained, stone piers, deck collision) |
| `render/atmosphere.gd`, `shaders/sky.gdshader` | sun path for 32 N in July, moon, 40-min day (`DAY_SECONDS`), Preetham sky + stars + moon + clouds + dust, fog/height mist/volumetrics, AgX, SSAO/SSIL/glow, weather, shadow distance follows camera height, pushes `sun_dir` and `wind` globals |
| `veg/vegetation.gd`, `veg/plant_meshes.gd`, `shaders/foliage.gdshader`, `shaders/grass.gdshader` | olive groves (generated olive near / leaf-card olive mid / blob far), cypress (leaf cards), palms (generated `DatePalm_A/B` where the biome allows), shrubs (generated `Shrub_A/B` or cards near, leaf-textured blobs far), berry bushes (cards + fruit), rocks/stone (generated `DesertBoulder_A/B` near, faceted stand-in far), gold veins, river reeds (`Reeds_A`); MultiMesh blocks per (species, LOD, variant) — 64/128/256 m by LOD range — with an exact per-instance LOD switch in the vertex shader (`instance uniform lod_range`, main-camera distance), so the block only decides what is submitted; GPU grass around the camera (no CPU cost); resource nodes, fair start kits |
| `life/life.gd`, `shaders/bird.gdshader` | villages (procedural Levantine houses + generated `LevantHouse_A/B`/`MudBrickHouse`, `VillageWell`, `MarketStall`s, a `Watermill` on the nearest river bank, carts, fields, hearth smoke), civilians (`Fellah`/`Peasant`, faction -1, wander), herds (Sheep/Goat food nodes, animated near), bird flocks, vultures over killing grounds |
| `tools/` | dev helpers: `preview.gd` (headless hillshade map), `probe_pt.gd`, `inspect.gd`, `shot.sh` (screenshots with `--wcam`) |

## Contract notes for other modules
- `height(x,z)` is the exact LOD0 surface (and the deck on bridges); `normal`, `slope`, `ground`.
- `is_water` = deep (impassable) water only; shallow streams/fords are wadeable (`surface` = `&"water"`,
  `water_depth` > 0). Bridges are dry and walkable. Extra: `water_surface(x,z)` (or `-INF`).
- `surface()` returns `grass dry sand rock dirt road mud water field` from the control maps.
- `pick()` analytic ray march + bisection (no physics); `start_slots()` ~70 % of the diagonal apart.
- `can_build()` samples the footprint (water, bridges, slope range, village houses).
- `flatten(center,size,yaw)` levels to the footprint mean with a 3 m shoulder and updates the GPU
  height texture, collision chunks and vegetation heights. `clear_area()` removes trees/shrubs/rocks
  (their ResourceNodes are dropped from `Game.resource_nodes`) and grass.
- `scorch(pos,r)` paints burn/char; if a `boulder`/`stone` `projectile_impact` happened there within
  0.6 s it also digs a crater (heights + collision). Building destroyed -> burn mark. Burnt trees go black.
- Extras: `time_of_day()`, `is_night()`, `set_weather(&"clear|haze|sandstorm|overcast")`,
  `set_quality(0..3)`, `nodes_near(p, r, kind)`.
- World resource nodes carry `user["world"] = true`; depletion hides trees/rocks/animals.

## Command line
`--quality 0..3`, `--weather haze|sandstorm|overcast`, `--time 0..1`, `--noday`,
`--wcam px,py,pz,tx,ty,tz [--wcamrel]` (dev camera, heights relative to the ground),
`--wveg 0,1` (dev: draw only these vegetation species ids), `--wnear` (dev: print the nearest item of
each species to the `--wcam` target, and watermill placements).

## Foliage shading notes
Leaf cards carry outward "crown" normals and are wound clockwise from outside; their material sets
`two_sided_normal` so back faces keep the outward normal (Godot flips back-face normals, which made
canopies seen from above near-black). Leaf textures keep their alpha coverage in every mip
(`PM._keep_coverage`), so far canopies don't thin out or shimmer.
