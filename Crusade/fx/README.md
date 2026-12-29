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
| Fire & smoke | `fire.gd`, `shaders/fire_card.gdshader`, `fire_sprite.gdshader`, `smoke_flip.gdshader`, `heat_haze.gdshader`, `flipbook.gdshaderinc`, `ember.gdshader`, `smoke_fog.gdshader` | Real fluid-sim flipbooks (`textures/flipbooks/`, Blender Mantaflow + Cycles, `Workflows/FX/`): big timber fire, low grass-fire strip, flame tongue (all looping, 8x8 frames, premultiplied HDR emission + soot alpha) and a billowing smoke puff with 4-way light maps. Building fires sit on the real roof (surface samples from the mesh on a worker thread, top-surface height map) and spread between hotspots; each hotspot carries an anchored looping flame card (one MultiMesh for every fire, Froude-scaled playback, wind lean, fades in/out when a hotspot moves), flames lick out of 1-3 upper windows / hoardings once well alight, FLAMES particles (flame-tongue flipbook) add loose licks; grey-then-black smoke columns lit by the sun from the right side, orange from the fire lights below (4-way light maps in `light()`), visible from >1 km (far LOD = fewer, bigger puffs); burning ruins keep a dense column (`smoke_source(..., &"column")`); embers; ground fires (naphtha), smoulder, steam; heat shimmer (screen refraction, drawn before smoke and flames) over the 3 biggest fires within 150 m; 8 flickering lights (2 shadowed); thin FogVolume columns for the 2 nearest big fires when volumetric fog is on. `--fx-procedural` = the previous procedural flames / puffs (side-by-side comparisons). |
| Impacts | `impacts.gd` | Per-surface dust / clods / splinters / sparks, arrows, bolts, boulder craters (+ `Game.terrain.scorch`, shake), fire arrows, naphtha explosions (fireball, ground fire, scorch with embers), shield sparks + splinters on `Game.blocked`, charge dust waves + shake, cavalry dust trails (round-robin scan of moving cavalry). Stone lethality (`sim/projectiles.gd _stone_hits`): a landing mangonel stone kills in a 1.2 m core (boulder 1.8 m), then bounces on along a 6-10 m x ~0.8 m lane in its travel direction hitting the men in it hard (85% to 45% of its damage, knocked down; no lane on water, boulders roll physically instead), and only bruises with fragments / dust out to the old splash radius (<= 15 hp); building damage unchanged. |
| Destruction | `destruction.gd`, `shaders/section.gdshader`, `building_damage.gdshader` | `collapse(b)`: fx owns `b.node`; shudder, building split into clip-shader sections (base + toppling wedges / X-split walls), physical debris (≤300 RigidBody3D, layer 4, freeze when settled, sink after 60 s), dust cloud, rubble pile, culture ruin prop for walls, smoulder / ground fire. Damage stages add soot + crack overlays, dust, debris and small fires. `debris()`, `explosion()`. |
| Fractured buildings | `frac.gd`, `shaders/frac.gdshader`, `section_look.gdshader` | `<Model>_frac.glb` (ARCHITECTURE.md "Pre-fractured buildings"): parsed with GLTFDocument on a worker thread when a building is placed (never read back from the GPU: ~14 ms a surface), chunks merged into one mesh per material (CUSTOM0 = chunk id) drawn from a per-site RGBAF pose texture: a whole collapsing citadel is 2 draw calls. Every chunk has a Jolt body (26-point hull shrunk 8%, mass from its closed volume) frozen while attached. Crush hits knock 1-3 chunks loose near the impact, stages 1/2 shed merlons / roof covering / open wall breaches, unsupported pieces follow (support graph to the ground). Collapse: jagged stump, imploding middle, tall towers topple about a hinge on the hit side and break up mid-fall; impacts throw dust, pebbles, `stone_crash` and shake; a dust wave rolls out; settled pieces freeze (static batched rubble); a piece resting above the heap profile (flat top ~0.26 H, ~40° flanks) slides off, twice, then breaks up, and big masonry landing hard from a collapse may shatter into stones and dust, so rubble lies in a believable heap instead of a stack; debris resting on the building is woken as its support goes, arrows stuck in its walls are cleared; timber smoulders (charred, glowing fissures, spot flames, ground fire). Slow motion (`Engine.time_scale`) needs nothing: Godot steps physics at the real-time rate with a scaled delta. Without a `_frac` file: the section collapse (`section_look.gdshader` for the shared building look). Engines and gate doors break into box-body mesh parts. |
| Wildfire | `wildfire.gd`, `shaders/wildfire_flame.gdshader`, `wildfire_ground.gdshader`, `wildfire_front.gdshader` | 4 m heat/fuel grid on the nav grid (fuel from `TerrainApi.fuel` x patch noise). Fire arrows, fire pots / naphtha, burning buildings, collapses ignite cells; heat spreads with wind (spotting downwind in strong wind) and slope, pre-heating dries cells, burnt cells are ash for good; rain / storm suppress. Flame front: 2 flipbook cards per cell (MultiMesh, envelope on the GPU) — a wide low grass-fire strip (0.3-0.8 m flames by fuel, ends feathered, neighbours overlap into one continuous ribbon) and tall timber flames (1.5-3 m) where brush burns; sunk into slopes. Pitch-dependent billboarding: as the camera looks down the cards turn to face it fully (screen-aligned above ~45 deg, never an edge-on line); from above a grass strip narrows to a clump (a window of its flipbook), jittered off the 4 m grid with varied size. From the RTS camera the fire reads through the ground: a glowing front line (`wildfire_front`, one projected box over the burning area: the contour of the burn mask where burning meets unburnt fuel, read at a noise-warped position, ragged and flickering, no line against ash) and the burning ground behind it (`wildfire_ground`, one projected box per burning cell weighted by a tent that sums to 1 over the grid, so cells blend into one field and never print as blobs; warm patchy glow while fresh, then patchy dull red, then a few embers, then ash). Smoke is lit from below near the flames (`smoke_flip under_glow`). Far away cards grow and brighten (from 220 m) and 2 far warm lights sit over the biggest fire clusters (90 m bins) once the camera is beyond ~160 m, so a burning town reads from across the map. Flipbook samples are inset by the mip footprint (no bleed from the neighbouring frame at distance). Fuel flames out fast (full flames for the first third of a grass cell's burn, half for brush), then breaks up into a few low smouldering flickers: the flaming zone is a band at the front. Wind-driven smoke, low rolling smoke near the camera, smouldering wisps from the fresh ash behind the front, sparse fine ember specks in the ash decals (own material on the ash layer), embers, 4 lights; burning grass blades glow (grass.gdshader, burn mask G). Ash: `TerrainApi.burn` batched every 6 s, ash decals, grass burn mask (`vegetation.set_fire_mask`). Men in flames burn by exposure: a passing grass front scorches (a few hp, some shock), the burn rate ramps up over ~8 s of standing in it (brush hotter than grass), long exposure may set a man alight; men on walls / towers / engines above the flames are untouched. Regiments holding or shooting in formation step out of the fire (anchor to the nearest clear ground, scored over their footprint); routing men swerve out of it, workers walk out. Settlements burn poorly: trampled ground around every building (fuel x0.06 at the walls rising to x1 at 13 m, 7 m for wall pieces) and the whole interior of a walled circuit (convex hull of a faction's chained wall pieces, fuel x0.3), so a fire pot in a town burns its target and the yard, not the town. Nav cost x6 under the flames; buildings and engines in the front ignite. |
| Stuck arrows | `arrows.gd` | Static MultiMesh ring (5000) + dynamic set (384) following soldiers / ragdoll chests, converted to static on settled corpses. |
| Ragdolls | `ragdoll.gd` | PhysicalBoneSimulator3D on `crowd.make_skinned()` copies, ≤12 simulating, ≤80 frozen (poses baked), deaths within ~35 m of the camera, released back to the crowd when far / over cap. |
| Camera / screen | `screen.gd`, `shaders/screen_blood.gdshader` | Trauma camera shake through `h_offset`/`v_offset` only; screen blood + pain vignette while embodied. |

## Knobs (on the fx node)

`particle_quality` (0.25–1.5), `auto_ragdolls`, `gore_enabled`, `frac.enabled` (`--no-frac`),
`wildfire.enabled`, `wildfire.char_every` (6 s); frac caps: 240 moving bodies (`MAX_ACTIVE`, overflow pieces
crumble into particles), 32 body creations a frame, 10 fractured sites; wildfire: soft cap 1100 / hard cap 2600
burning cells; caps: `particles.amounts` /
`frame_cap`, `decals.blood_cap` 2500 / `pool_cap` 1500 / `scorch_cap` 256 / `ground_cap` 600 (hoofprints), `destruction.max_debris`
300, `ragdolls` 12 active / 80 frozen, arrows 5000 static / 384 dynamic, gibs 48, fountains 10,
fires 200, lights 8 (2 shadowed) + 4 wildfire, anchored flame cards 192, heat haze quads 3, fog volumes 2, damage overlays 16.

## Testing

* Parse check (run after every edit): `tools/godot.sh --headless res://fx/tools/parse_check.tscn`
  -> `PARSE_CHECK done, failures=0`.
* Showcase (real battle + scripted gore, volleys, fires, boulders, naphtha, collapses):
  `tools/godot.sh --resolution 1600x900 res://fx/test/fx_showcase.tscn -- --view 2 --nohud --shot D:/myGame/TheLastCrusade/Crusade/tools/out/fx/show2.png --shot-at 8.5 --shots 4 --shot-every 2.5`
  views: 0 overview, 1 melee close-up, 2 buildings + collapse, 3 far (smoke columns),
  4 low, 5 fire close-up, 6 fire farther, 7 ground marks (crater/scorch/blood from above); `--night`, `--nogore`, `--collapse-at S`, `--bench`, `--fxdebug`,
  `--fxhide Decals,Smoke,...` (hide fx nodes by name to bisect a visual problem).
* Fire / destruction lab (`test/fire_lab.gd`, added on battle start):
  * `--test-fire`: two archer regiments loose fire volleys into dry grass at a held regiment and
    three buildings downwind. `--fire-view 0..6` (5 = RTS camera default zoom, 6 = RTS max zoom-out), `--fire-direct` (ignite without archers),
    `--fire-recam`.
    `tools/godot.sh --resolution 1600x900 -- --mode conquest --time 0.71 --test-fire --fire-view 3 --nohud --shot D:/myGame/TheLastCrusade/Crusade/tools/out/fire/v3.png --shot-at 14 --shots 4 --shot-every 8`
  * `--test-collapse TYPE` (default RoyalKeep): once the fracture is loaded, six boulders pound it,
    it burns from 7 s and collapses at `--collapse-at` (14). `--view 0..4`, `--slowmo F`,
    `--no-lab-fire`.
    `--lab-burn`: no boulders, no collapse, it just burns (fire close-ups).
  * `--test-engine`: five engines smashed or burnt.
  * `--test-blaze N` (siege mode): the N buildings nearest the defenders' centre are set alight;
    `--view 0` RTS camera, `1` far (citadel at night), `2` street level. With `--bench`: `FIRELAB blaze` lines.
  * Photoreal fire evidence, new vs `--fx-procedural`: `bash tools/out/fire/real/capture.sh [scenario ...]`
    (`rts_default_day|dusk`, `rts_far_day|dusk`, `seq_rts` from the RTS camera; `--fxhide WildfireFront,WildfireGround,...` to bisect).
  * `--fx-glow screen|additive` tries other glow settings on the world environment.
  * `--wf-open-town`: settlements burn like open country (tests the step-out / exposure rules).
  * `--fxdebug`: `WILDFIRE kill` lines (exposure, intensity, fuel of each man the wildfire kills) and
    `SPLASHDBG` lines naming the source (kind, impact, engine faction) of every crush / splash death, and one
    line per stone / boulder landing: `killed N (core a, lane b, fragments c hit)`.
  * `--lab-orbit`, `--lab-free`, `--nohud`; `--bench` prints `FIRELAB` lines (with `worst_frame`) and
    `FXSLOW` for destruction / frac handlers over 3 ms; `--frac-debug` lists rubble left high after a collapse.
* Bench: `tools/godot.sh --headless -- --mode field --scale 2 --quit-after 40 --bench` prints
  `FXBENCH cpu_ms=... peak=...` every 2 s, followed by `FXDEATHS t=... wildfire stepped_out=N kills=N
  town_cells=N | f0 lost=N [blade=.. crush=.. fire=..] fire=..% | f1 ...` (deaths by kind per faction,
  printed once more on exit, bench or not).
* Textures: `python fx/tools/gen_textures.py` then `tools/import.sh`.
* Flipbooks: `Workflows/FX/fire_flipbooks.py` (Blender 5.3 headless, `-- <preset> <out> [--quick]`),
  `pack_flipbooks.py <raw> <pack> presets...`, `install_flipbooks.sh <pack>` (copies, sets VRAM BPTC +
  mipmaps, no alpha-border fix), `tools/import.sh`; then copy the printed `hdr` values into `fx.gd FLIP_HDR`.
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
