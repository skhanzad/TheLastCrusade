# World module (`res://world/`)

Entry: `world.gd` (`extends TerrainApi`). Builds the battlefield for a `BattleSetup`
(seed, biome `levant|desert|river|coast|marsh`, `map_size` rounded to 128 m, 512..4096) and answers
all `TerrainApi` queries from the exact heightfield.

## Layout
| file | role |
|---|---|
| `gen/terrain_gen.gd` | generator: plan (bases, coast, rivers/wadis, villages, pads) -> 8 m noise -> 4 m coarse features (river valleys, coast, pads) -> A* roads (8 m grid, reuse bonus, graded) -> B-spline 1 m fine heights + detail tiles + road/river carving + fords -> 2 m control maps. All hot loops run on worker `Thread`s (`Ctx` subclasses touching only their own members: GDScript serialises cross-object access). Marsh (bid 4, Hula / Ghab / Kabbara): a low flat basin; an 8 m swamp field (`marsh_noise`: basins broken into ~100 m pools, mud and reed islands, winding leads and creeks, faded off the hills and the map edge) is cut to 0.2-0.9 m standing water below `water_level` 0 (deeper only in the leads); roads stay graded on top (causeways). `_marsh_firm_ground()` keeps the start areas, villages and the `KIT`/`EXPANSIONS`/contested resource sites (read from vegetation.gd, not changed) on firm ground. Outputs `gen.marsh` (swamp field per control cell, marsh only) and `gen.speed` (ground speed byte per control cell, all biomes). |
| `render/terrain_render.gd` | 128 m chunks x 4 LOD grid meshes (1/2/4/8 m, skirts) switched by visibility ranges, GPU-displaced from an R32F height texture (texelFetch, exact); chunked `HeightMapShape3D` collision (layer 1); coarse outer ring + far rings to the horizon. |
| `render/ground_textures.gd` | 13-layer Texture2DArrays (albedo BC1, normal BC5, roughness) from `assets/generated/ground` (+ library fallbacks); cached in `world/cache/` (shipped) or `user://world_cache/`. Layer order = `terrain.gdshader` contract. |
| `shaders/terrain.gdshader` | splat: biome rules + control maps -> top-4 layers, height blending, triplanar cliffs, rotated farmland furrows, macro breakup, distance re-tiling, wet banks, burn/char channel. Green season: lush sward in valleys / flats / by water, drier stony hill slopes and garrigue (weights shared with grass.gdshader), flower drifts readable from the RTS camera. Marsh: broad mud flats with puddles and wet sheen, peaty wet meadow, reed-bed tint (same pattern as the GPU reeds). |
| `render/water.gd`, `shaders/water.gdshader` | river ribbons along the analytic river frames (flow UVs), sea plane (coast), refraction + depth absorption + shore foam, explicit Fresnel sky reflection + sun glint; marsh plane (`marsh`: still tannin-brown water, duckweed/algae scum, lily pads with the odd flower, reed-bed mats in the shallows); bridges (Bridge prop chained, stone piers, deck collision) |
| `render/atmosphere.gd`, `shaders/sky.gdshader`, `shaders/atmo_post.gdshader` | gothic look: sun path for 32 N in July with a solar remap (menu Dawn/Dusk put the sun a few degrees up, noon unchanged), blood-orange low sun, moonlit-blue night, 40-min day (`DAY_SECONDS`); sky with a brooding cloud deck (quarter-res pass), storm towers on the horizon, crepuscular rays, stars, moon; weather presets `clear` (brooding broken overcast), `haze`, `overcast`, `storm` (lightning, rain streaks around the camera; dark sky but a lifted overcast fill and exposure so the ground stays readable), `sandstorm`, per biome; split-tone grade (cool shadows) + contrast. Full-screen post quad (`atmo_post`): drifting cloud shadows, ray-marched valley / river / marsh mist under a ceiling map (thickest at dawn, burns off), sun shafts through cloud gaps, slight vignette. Pushes `sun_dir` and `wind` globals |
| `veg/vegetation.gd`, `veg/plant_meshes.gd`, `shaders/foliage.gdshader`, `shaders/grass.gdshader` | olive groves (generated olive near / leaf-card olive mid / blob far), cypress (leaf cards), palms (generated `DatePalm_A/B` where the biome allows), shrubs (generated `Shrub_A/B` or cards near, leaf-textured blobs far), berry bushes (cards + fruit), rocks/stone (generated `DesertBoulder_A/B` near, faceted stand-in far), gold veins, river reeds (`Reeds_A`); MultiMesh blocks per (species, LOD, variant) — 64/128/256 m by LOD range — with an exact per-instance LOD switch in the vertex shader (`instance uniform lod_range`, main-camera distance), so the block only decides what is submitted; GPU grass around the camera (no CPU cost); resource nodes, fair start kits |
| `life/life.gd`, `shaders/bird.gdshader` | villages (procedural Levantine houses + generated `LevantHouse_A/B`/`MudBrickHouse`, `VillageWell`, `MarketStall`s, a `Watermill` on the nearest river bank, carts, fields, hearth smoke), civilians (`Fellah`/`Peasant`, faction -1, wander), herds (Sheep/Goat food nodes, animated near), bird flocks, vultures over killing grounds |
| `life/wildlife.gd` | wading herons and egrets in shallows / on wet banks (flushed by soldiers within 24 m via `Game.sim.query`, fly low to another pool), duck flocks over marsh and river, midges over wet ground (bright in low sun) and butterflies over meadows (GPU particles following a low camera) |
| `life/landmarks.gd`, `shaders/ruin_stone.gdshader` | procedural gothic set dressing: roofless Crusader chapel (two-centred lancets with hood moulds and bar tracery, rose window, buttresses between the bays, apse, broken chancel arch, churchyard), ruined watchtowers, a Roman/Byzantine colonnade, burnt farmsteads (scorch + smoke), battlefield remains (lances, heater and plain round shields, torn banners, bones, skulls on stakes), wayside calvaries and gibbets by the roads; crows. Ruin walls are built from thin vertical strips (organic broken tops with slanted breaks and chipped bevels, true arches, loose stones on the break, rubble heaps at the foot); `ruin_stone.gdshader` draws level ashlar courses, rounded/chipped arrises, moss and ivy (per biome). Each site builds from its own seed, so builder changes don't move later sites. Sited away from start areas, villages and gold/stone/food sites; nav obstacles + collision. Faith rule: no mosques or Arabic religious text. |
| `tools/` | dev helpers: `preview.gd` (headless hillshade map), `probe_pt.gd`, `inspect.gd`, `shot.sh` (screenshots with `--wcam`) |

## Contract notes for other modules
- `height(x,z)` is the exact LOD0 surface (and the deck on bridges); `normal`, `slope`, `ground`.
- `is_water` = deep (impassable) water only; shallow streams/fords are wadeable (`surface` = `&"water"`,
  `water_depth` > 0). Bridges are dry and walkable. Extra: `water_surface(x,z)` (or `-INF`).
- `surface()` returns `grass dry sand rock dirt road mud water field` from the control maps.
- `pick()` analytic ray march + bisection (no physics); `start_slots()` ~70 % of the diagonal apart.
- `can_build()` samples the footprint (water, bridges, slope range, village houses, landmark ruins).
- `bake_ground_speed(n, half, cell)` is overridden: full resolution from `gen.speed` (2 m control
  cells): wading 1 - 0.7 d (min 0.3) by depth, mud 0.55 (wet > 225, not desert), sand 0.85, fields
  0.92; roads, causeways, fords and bridges 1.0; deep water stays impassable through `is_water()`.
  Prints `WORLD ground speed bake ...`. Marsh maps run ~15-25 % slow cells, other green biomes ~4 %.
- `flatten(center,size,yaw)` levels to the footprint mean with a 3 m shoulder and updates the GPU
  height texture, collision chunks and vegetation heights. `clear_area()` removes trees/shrubs/rocks
  (their ResourceNodes are dropped from `Game.resource_nodes`) and grass.
- `scorch(pos,r)` paints burn/char; if a `boulder`/`stone` `projectile_impact` happened there within
  0.6 s it also digs a crater (heights + collision). Building destroyed -> burn mark. Burnt trees go black.
- Extras: `time_of_day()`, `is_night()`, `set_weather(&"clear|haze|sandstorm|overcast|storm")`,
  `set_quality(0..3)`, `nodes_near(p, r, kind)`.
- World resource nodes carry `user["world"] = true`; depletion hides trees/rocks/animals.

## Command line
`--quality 0..3`, `--weather clear|haze|sandstorm|overcast|storm`, `--time 0..1`, `--noday`, `--biome marsh`,
`--wcam px,py,pz,tx,ty,tz [--wcamrel] [--wcamwater]` (dev camera, heights relative to the ground;
`--wcamwater` shifts camera + target to the nearest shallow-water edge), `--wmarks` (print landmark sites),
`--wveg 0,1` (dev: draw only these vegetation species ids), `--wnear` (dev: print the nearest item of
each species to the `--wcam` target, and watermill placements), `--woff grass,grassmid,forbs,pebbles,reeds,
landmarks,wildlife,post,water` (dev: hide those layers for perf bisecting), `--wgpu` (dev: print the viewport's
measured GPU/CPU ms and camera height once a second).

## Ground cover (grass.gdshader)
GPU-placed MultiMeshes of identity instances centred on the camera's ground focus (where it looks):
mode 0 grass (dense near layer + coarser mid layer with a hole for the near one, distance thinning of
short blades), mode 1 weeds and flowers (8 habitat-weighted variants), mode 2 pebbles, mode 3 reeds
(common reed, bulrush, papyrus in the marsh, sedge; on wet ground and in marsh water up to ~0.75 m;
dry cells skip the per-instance work). Grids per quality tier (`_make_grass`) scale the cost; tier 0
has no ground cover. Each layer hides above a camera height (`covers`); the mid grass also shrinks
away between 62 and 86 m (`above_fade`) since from the default RTS height (~96 m) it is sub-pixel and
cost ~1 ms GPU.

## Foliage shading notes
Leaf cards carry outward "crown" normals and are wound clockwise from outside; their material sets
`two_sided_normal` so back faces keep the outward normal (Godot flips back-face normals, which made
canopies seen from above near-black). Leaf textures keep their alpha coverage in every mip
(`PM._keep_coverage`), so far canopies don't thin out or shimmer.
