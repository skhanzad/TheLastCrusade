# fx: visual effects module

Entry: `fx/fx.gd` (`extends FxApi`). Everything else in this folder is preloaded by it; no
`class_name`. Reacts to Game signals (soldier_hit/died/removed, blocked, charge_impact,
projectile_impact, engine_fired/destroyed, building_damaged/stage_changed,
embodied_changed) and implements every FxApi call. Process priority +20, uses `Game.step()`,
shaders use the `game_time` / `wind` globals, so pause and time scale work everywhere.

## What exists

| Area | File | Notes |
|---|---|---|
| Particle channels | `particles.gd`, `shaders/particles_process.gdshader` | 9 GPUParticles3D (drops, mist, sparks, dust, chunks, splinters, smoke, flames, embers), CPU-fed via `emit_particle()` only: one draw call per family for the whole battle. Gravity, drag toward the wind, buoyancy, turbulence, growth, streaks / tumbling meshes, analytic ground collision (die / settle / bounce). |
| Decals | `decals.gd`, `shaders/decal_blood.gdshader`, `decal_scorch.gdshader` | Projected-box decals in 3 MultiMesh rings (blood splats, blood pools, scorch/craters). Depth-buffer reconstruction, slope mask, thin film over the ground only (corpses are not painted), lit at the surface (wet gloss). Pools spread over ~20 s and oxidise to brown-black over minutes, GPU-side. Uses the art set in `assets/generated/decals/` (manifest.json: splats on hits, pools under corpses, smears for knocked/dragged bodies, scorch for fire/naphtha/burning buildings, crater for boulders, hoofprints behind galloping cavalry; decal size = `size_m`, roughness from `rough`) packed at load into Texture2DArrays; falls back to the procedural atlases if missing or with `--fx-procedural-decals`. |
| Blood | `blood.gd` | Per-kind sprays (droplet streaks, mist, flesh bits), predicted landing spatter (appears when the droplet lands), bleeding trails, growing pools under the dead, `s.blood` on victim and attacker, embodied screen blood. Distance LOD, per-frame caps. |
| Gore | `gore.gd` | Only with `Game.setup.gore`. Decapitation / arm loss by kind and damage, `dismember()`, gibs (RigidBody3D, layer 4): `<Model>_head.glb` heads (threaded preload) or procedural culture heads, procedural arms, stump fountains with heartbeat pulses, trails and pools. |
| Fire & smoke | `fire.gd`, `shaders/flame.gdshader`, `puff.gdshader`, `ember.gdshader`, `smoke_fog.gdshader` | Building fires sit on the real roof (surface samples from the mesh on a worker thread, top-surface height map) and spread between hotspots; flames lick out of upper windows; procedural HDR flame tongues with soot tips; grey-then-black smoke columns visible from >1 km (far LOD = fewer, bigger puffs); embers; ground fires (naphtha), smoulder, steam; 8 flickering lights (2 shadowed); thin FogVolume columns for the 2 nearest big fires when volumetric fog is on. |
| Impacts | `impacts.gd` | Per-surface dust / clods / splinters / sparks, arrows, bolts, boulder craters (+ `Game.terrain.scorch`, shake), fire arrows, naphtha explosions (fireball, ground fire, scorch with embers), shield sparks + splinters on `Game.blocked`, charge dust waves + shake, cavalry dust trails (round-robin scan of moving cavalry). |
| Destruction | `destruction.gd`, `shaders/section.gdshader`, `building_damage.gdshader` | `collapse(b)`: fx owns `b.node`; shudder, building split into clip-shader sections (base + toppling wedges / X-split walls), physical debris (≤300 RigidBody3D, layer 4, freeze when settled, sink after 60 s), dust cloud, rubble pile, culture ruin prop for walls, smoulder / ground fire. Damage stages add soot + crack overlays, dust, debris and small fires. `debris()`, `explosion()`. |
| Stuck arrows | `arrows.gd` | Static MultiMesh ring (5000) + dynamic set (384) following soldiers / ragdoll chests, converted to static on settled corpses. |
| Ragdolls | `ragdoll.gd` | PhysicalBoneSimulator3D on `crowd.make_skinned()` copies, ≤12 simulating, ≤80 frozen (poses baked), deaths within ~35 m of the camera, released back to the crowd when far / over cap. |
| Camera / screen | `screen.gd`, `shaders/screen_blood.gdshader` | Trauma camera shake through `h_offset`/`v_offset` only; screen blood + pain vignette while embodied. |

## Knobs (on the fx node)

`particle_quality` (0.25–1.5), `auto_ragdolls`, `gore_enabled`; caps: `particles.amounts` /
`frame_cap`, `decals.blood_cap` 2500 / `pool_cap` 1500 / `scorch_cap` 256 / `ground_cap` 600 (hoofprints), `destruction.max_debris`
300, `ragdolls` 12 active / 80 frozen, arrows 5000 static / 384 dynamic, gibs 48, fountains 10,
fires 200, lights 8 (2 shadowed), fog volumes 2, damage overlays 16.

## Testing

* Parse check (run after every edit): `tools/godot.sh --headless res://fx/tools/parse_check.tscn`
  -> `PARSE_CHECK done, failures=0`.
* Showcase (real battle + scripted gore, volleys, fires, boulders, naphtha, collapses):
  `tools/godot.sh --resolution 1600x900 res://fx/test/fx_showcase.tscn -- --view 2 --nohud --shot D:/myGame/TheLastCrusade/Crusade/tools/out/fx/show2.png --shot-at 8.5 --shots 4 --shot-every 2.5`
  views: 0 overview, 1 melee close-up, 2 buildings + collapse, 3 far (smoke columns),
  4 low, 5 fire close-up, 6 fire farther, 7 ground marks (crater/scorch/blood from above); `--night`, `--nogore`, `--collapse-at S`, `--bench`, `--fxdebug`,
  `--fxhide Decals,Smoke,...` (hide fx nodes by name to bisect a visual problem).
* Bench: `tools/godot.sh --headless -- --mode field --scale 2 --quit-after 40 --bench` prints
  `FXBENCH cpu_ms=... peak=...` every 2 s.
* Textures: `python fx/tools/gen_textures.py` then `tools/import.sh`.
* Particle emission capacity check: `res://fx/test/emit_test.tscn -- --n 400` then
  `python fx/tools/count_dots.py <png>` (verified: 400/400 particles from one frame of
  `emit_particle()` with `emitting=true, amount_ratio=0`).
* `--fxdebug` prints per-fire state (kind, intensity, visibility, hotspots) and per-channel
  emitted / dropped particle counts with `--bench`.

## Known gaps

* Mounted deaths are not ragdolled (rider + horse rig pairing not done).
* Severed arms are procedural (no per-model arm meshes); heads use content GLBs when present.
* Arrows stuck in ragdolled corpses follow the chest only (approximate on limbs).
* Hoofprints need the generated set (no procedural fallback); with the set missing they are skipped.
* Generated decals are repacked at load into Texture2DArrays (`get_image()` of the imported
  textures, ~30-90 ms once per battle); blood colour comes from the tuned palette with the
  generated albedo as detail (the raw crimson read as paint in full sun).
