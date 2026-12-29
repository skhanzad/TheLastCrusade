# The Last Crusade — Architecture & Module Contracts

Godot 4.8, Forward+ renderer, Jolt physics, GDScript. Windows target (Steam later).
Project root: `d:/myGame/TheLastCrusade/Crusade`. The old prototype in `../Frontier` is frozen; do not edit it.

## Vision (what every module serves)

A realistic, brutal, hyper-scale holy war between the **Crusaders** (Kingdom of Jerusalem) and the **Ayyubid Sultanate**, c. 1187.

- **RTS battle** (Age of Empires × Total War): each side starts with **one castle** and a few workers on a **large map** (1.5–2 km). Gather food/wood/stone/gold, build farms, houses, barracks, stables, siege works, walls and towers, recruit **regiments** (12–40 men), expand, and destroy the enemy keep with **siege engines** (rams, towers, mangonels, trebuchets, ballistae).
- **Hyper scale**: target **4,000 soldiers** on the field at 60 fps (RTX 4080 SUPER, i9-14900K, 1440p). Field-battle mode starts with ~1,500 per side.
- **Embodiment** (Mount & Blade): take over any soldier (on foot, horse or camel) and fight in third person; the battle keeps running around you.
- **Realism, gore and destruction**: blood spray and pools, severed heads and limbs, corpses that stay, arrows sticking in bodies and shields, fire spreading through buildings, walls collapsing into rubble with physical debris, boulders bowling through ranks, cavalry charges throwing men.
- **Living maps**: villages with peasants, herds, birds and vultures, smoke from hearths, rivers, wind in the olive groves, day/night.
- **Later**: a grand-strategy campaign map that launches these battles. `BattleSetup` is the seam; keep it serialisable.

## Layout and ownership

Each agent owns exactly one folder and must not write anywhere else (except its own test outputs under `tools/out/<module>/`).

| Folder | Module | Entry script (must extend) | Owner |
| --- | --- | --- | --- |
| `core/`, `Main.tscn`, `Battle.tscn`, `project.godot`, `ARCHITECTURE.md` | Contracts, hub, nav, data | — | Integrator only |
| `world/` | Terrain, water, sky, vegetation, resource nodes, ambient life | `world/world.gd` → `TerrainApi` | World agent |
| `render/` | Crowd renderer: GPU-skinned instanced soldiers, mounts, corpses, LOD | `render/crowd.gd` → `CrowdApi` | Crowd agent |
| `sim/` | Soldiers, regiments, formations, melee, missiles, morale, siege engines, tactical AI | `sim/sim.gd` → `SimApi` | Sim agent |
| `rts/` | Buildings, construction, workers, production, population, towers, victory, strategic AI | `rts/economy.gd` → `EconomyApi` | RTS agent |
| `fx/` | Blood, gore, fire, smoke, dust, debris, destruction, ragdolls, decals | `fx/fx.gd` → `FxApi` | FX agent |
| `ui/` | RTS camera, selection, orders, HUD, minimap, menus, loading screen | `ui/command.gd` → `CommandApi`, `ui/menu.tscn` | UI agent |
| `avatar/` | Third-person embodiment, melee/bow/mounted combat | `avatar/avatar.gd` → `AvatarApi` | Avatar agent |
| `audio/` | Sound manager + generated sound banks and music | `audio/audio.gd` → `AudioApi` | Content agent |
| `assets/units/`, `assets/animals/` | Animated, LOD'd character and mount GLBs | — | Animation agent |
| `assets/generated/`, `assets/audio/` | ComfyUI art, props, decals, UI art; audio files | — | Content agent |

`assets/buildings`, `assets/props`, `assets/ground` are staged copies of the existing library (read-only for everyone).

## Core files (read these first)

- `core/game.gd` — autoload **Game**: event bus signals, module registry (`Game.terrain`, `Game.sim`, `Game.crowd`, `Game.fx`, `Game.audio`, `Game.economy`, `Game.command`, `Game.avatar`, `Game.nav`), factions, `Game.time` (scaled clock; also the `game_time` shader global), CLI args, screenshot/bench hooks.
- `core/defs.gd` — autoload **Defs**: cultures, body models, mounts, **UNITS**, **BUILDINGS**, upgrades, props, clip names, asset paths. All balance numbers live here.
- `core/soldier.gd`, `regiment.gd`, `building.gd`, `faction.gd`, `siege_engine.gd`, `resource_node.gd`, `battle_setup.gd` — plain data classes shared by every module.
- `core/nav.gd` — `NavGrid`: native AStarGrid2D, 4 m cells, per-faction gates, `find_path`, `block_rect`, `set_gate`, `ground` (ground-speed bytes; bogs weighted and kept out of path smoothing).
- `core/api/*.gd` — the module contracts. **Each base class is also a working fallback**, so every module can be tested before the others exist. Read the doc comments; they are the spec.
- `core/battle.gd` — builds modules in order: terrain.build → nav bake → crowd, fx, audio, sim, economy, avatar, command `.start()` → `economy.setup_battle(setup)` → `Game.running = true`, `battle_started`.

## Conventions

- Metres, +Y up, yaw 0 faces +Z, `yaw = atan2(dir.x, dir.z)`. The map is square, centred at the origin, `|x|,|z| <= map_size/2`.
- Faction ids index `Game.factions`; 0 = player side by default, 1 = AI. `-1` = neutral (villagers, herds, villages).
- Time: use `Game.step(delta)` (pause- and time-scale-aware) for simulation. Shaders use the global uniform `game_time` (never `TIME`) so pausing freezes animation.
- Process priorities: economy/AI −20, avatar −15, sim −10, command 0, crowd +10, fx +20.
- Physics layers: 1 Terrain, 2 Buildings, 3 Units (avatar/ragdolls), 4 Debris, 5 Projectiles, 6 Water, 7 Props.
- Render layers: 1 World, 2 Units, 3 Effects, 4 Vegetation, 20 PortraitOnly.
- Global shader uniforms (project.godot): `game_time` float, `wind` vec4 (xz direction, z strength, w gust), `sun_dir` vec3. World updates `wind`/`sun_dir`.
- **Do not add `class_name` to new scripts** (the global class cache is only refreshed by an editor import and parallel agents would race on it). Use `const Foo = preload("res://<your folder>/foo.gd")`. The only global classes are the core ones.
- Gameplay data goes in `Defs`. If you need a new field, add it to your report; the integrator merges it. You may read optional keys with `.get(key, default)`.
- Never block on missing assets: check `ResourceLoader.exists()` and fall back.

## Data model (summary; the files are authoritative)

- **Soldier**: identity (type, faction, regiment, role, model, mount), kinematics (pos, vel, yaw, radius, mass, knock, airborne), stats copied from Defs, behaviour (state, target, goal, slot, cooldown, morale, embodied), **render block** (anim, anim_t0, anim_speed, mount_anim…, blood, gore, visible, tint), economy (carry, job), `user` scratch dict (namespace keys, e.g. `"fx.bleed"`). Use `s.play(&"Attack1")` to start a clip.
- **Regiment**: soldiers, leader, order (MOVE/ATTACK/CHARGE/HOLD/FIRE_AT/ASSAULT/FOLLOW/GARRISON), order_pos/yaw/target, queued orders, run, stance, fire_at_will, loose, formation (files, spacing), live state (center, facing, path, morale, fatigue, engaged, routing), selected, siege_engine.
- **Building**: type, faction, pos, yaw, size (footprint), hp, progress/complete, node, body, queue, rally, garrison, builders, fire, damage_stage (0 intact, 1 damaged, 2 heavily damaged, 3 ruined), gate_open.
- **SiegeEngine**: type/prop, crew regiment, pos/yaw/vel, hp, deployed, reload, target, ammo kind, docked, node, parts.
- **ResourceNode**: kind (food/wood/stone/gold), source (tree/rock/gold/berries/fish/sheep/farm), pos, radius, amount, infinite, gatherers. World creates them in `Game.resource_nodes`; economy harvests via `take()`; depletion emits `Game.resource_depleted` and world removes the visual.

## Signals (core/game.gd) — who emits

| Signal | Emitter | Typical listeners |
| --- | --- | --- |
| `soldier_spawned`, `soldier_removed` | sim | crowd, ui |
| `soldier_hit(s, attacker, dmg, pos, dir, kind)` | sim (also avatar via sim.damage) | fx (blood), audio, ui |
| `soldier_died(s, killer, dir, kind)` | sim | fx (pools, gore, ragdoll), audio, ui, economy (pop) |
| `blocked(s, attacker, pos)` | sim | fx (sparks), audio (clang) |
| `regiment_created/destroyed/routing/rallied` | sim | ui, audio, economy AI |
| `charge_impact(r, pos, strength)` | sim | fx (dust, shake), audio |
| `missile_fired(kind, from, to, faction, count)` | sim | audio (volleys) |
| `projectile_impact(kind, pos, radius, faction, surface)` | sim | fx, audio, world (`scorch`) |
| `engine_fired`, `engine_destroyed` | sim | audio, fx |
| `building_placed/completed/damaged/stage_changed/destroyed` | rts | fx, audio, ui, world, sim |
| `resource_depleted` | ResourceNode.take | world |
| `resources_changed`, `unit_trained` | rts / Faction | ui |
| `message(text, faction, pos, kind)` | anyone via `Game.say()` | ui toast, audio stinger |
| `embodied_changed(s)` | avatar | ui, crowd, command |
| `selection_changed` | command | ui |
| `loading_progress(stage, fraction)` | battle | ui loading screen |
| `battle_started`, `battle_ended(winner)` | Game | everyone |

Rule: **fx and audio react to signals**. Do not call `fx.blood_hit` for an ordinary hit; emit/let the sim emit `soldier_hit`. Call fx/audio methods directly only for effects with no signal (cavalry dust trail, fire on a burning siege engine, camera shake, footsteps).

## Assets

### Humans — `assets/units/<Model>.glb`
24 bodies (see `Defs.MODELS`), one shared 23-joint rig:
`Root Hips Spine Chest UpperChest Neck Head Shoulder.R UpperArm.R LowerArm.R Hand.R UpperLeg.R LowerLeg.R Foot.R Toes.R Shoulder.L UpperArm.L LowerArm.L Hand.L UpperLeg.L LowerLeg.L Foot.L Toes.L`.
Weapons, shields and banners are fused to the hands. Metres, +Y up, +Z forward, origin between the feet.
After the animation pass each GLB contains these clips (names exact): `Idle Walk Run Attack1 Attack2 Block Hit Death1 Death2 Shoot Ride RideAttack RideShoot Work Cheer Brace Push Guard Attack3 Thrust`. One-shot clips hold their last frame (`Defs.ONE_SHOT_CLIPS`). Melee semantics: `Guard` is the looping combat stance the sim plays between strikes (`M_FIGHT`, standing); the strikes in `Defs.STRIKE_CLIPS` are Attack1 = forehand cut from the right, Attack2 = backhand from the left, Attack3 = overhead, Thrust = straight thrust. They start and end on the Guard pose. Embodied mode maps mouse directions overhead/left/right/down to Attack3/Attack2/Attack1/Thrust on the upper body. Rigs without the newer clips fall back in the crowd (Guard to Idle, Attack3 to Attack1, Thrust to Attack2) and in `avatar/melee.gd`. The animation pass also writes `<Model>_far.glb` (crowd LOD, same skeleton), `<Model>_head.glb` (severed-head gib) and `assets/units/manifest.json` (triangles, clip lengths, fps, bone names, seat offset for riding). Until then the GLBs have no clips: code must cope (bind pose).

### Mounts and herds — `assets/animals/<Name>.glb`
Destrier, Courser (27 joints incl. `RiderSocket`, `Stirrup_L/R`), Camel (24 joints; seat ~2.05 m), Ox, Sheep, Goat (24 joints). Current clips: horses `Idle Walk Trot`; others `Idle Walk`. After the pass: mounts get `Gallop Death Rear` (+`Trot` for the camel), herds get `Graze`. `assets/animals/manifest.json` gives the seat transform per clip.

### Buildings and props
`assets/buildings/<Model>.glb` (24 buildings, ~12–16 m footprints; `bounds.json` beside them). `assets/props/<Prop>.glb` (44 props: siege engines with moving parts listed in `Parts.json`, wall kit with 6 m segments along local X, field and supply props). Ground textures in `assets/ground/`.

### Audio banks (`Game.audio.play(&"name", pos)`)
`sword_clash sword_hit axe_hit spear_stab blunt_hit shield_block parry arrow_loose arrow_volley arrow_whiz arrow_hit_flesh arrow_hit_shield arrow_hit_ground scream_death scream_pain grunt war_cry_crusader war_cry_sultanate horse_gallop horse_neigh horse_scream camel_grunt charge_impact trample bone_crunch gore_splat decapitate trebuchet_release ballista_fire mangonel_release boulder_impact boulder_roll wood_crash stone_crash building_collapse fire_loop fire_ignite fire_whoosh ram_hit gate_break horn_crusader horn_sultanate drums bell ui_click ui_build ui_train ui_error ui_select chop_wood mine_stone farm_work build_hammer footsteps_march ambient_wind ambient_birds ambient_village ambient_battle vultures water_river`.

## Cross-module agreements (beyond the API base classes)

**Animation manifest** — `assets/units/manifest.json` (animation agent writes; crowd, sim, avatar read; tolerate absence):
```json
{ "fps": 30,
  "clips": { "Walk": {"loop": true, "speed": 1.4}, "Run": {"loop": true, "speed": 3.5}, "Attack1": {"loop": false} },
  "models": { "Knight": { "tris": 12000, "far_tris": 3000, "hips_rest_height": 0.98, "head": "Knight_head.glb",
                          "clips": { "Attack1": {"length": 1.0, "impact": 0.45}, "Shoot": {"length": 1.6, "release": 0.7},
                                     "Death1": {"length": 1.4, "ground": 0.8} } } } }
```
`speed` = metres/second covered at anim_speed 1 (set `anim_speed = velocity / speed` to stop foot sliding). `impact`/`release`/`ground` are normalised times (0..1) of the strike landing, arrow release, body hitting the ground. Riding clips keep the hips at `hips_rest_height`; the renderer lifts the rider by `seat - hips_rest_height`.
`assets/animals/manifest.json`: per mount `{ "seat": 1.69, "clips": {"Gallop": {"length": 0.6, "speed": 11.0, "seat_curve": [[dy, pitch, dz] x16]} } }` (RiderSocket motion relative to the rest seat, 16 evenly spaced samples).

**Generated asset manifests** (content agent writes; world, fx, ui read; tolerate absence):
- `assets/generated/props/manifest.json`: `{ "OliveTree_A": {"file": "OliveTree_A.glb", "category": "tree|shrub|rock|house|tent|ruin|farm|misc", "tris": 6200, "size": [w, h, d], "radius": 1.2, "biomes": ["levant", "river"]} }`
- `assets/generated/ground/manifest.json`: `{ "DryGrass": {"albedo": "DryGrass_albedo.png", "normal": "DryGrass_normal.png", "rough": "DryGrass_rough.png", "scale_m": 4.0} }`
- `assets/generated/decals/manifest.json`: `{ "blood_splat_1": {"file": "blood_splat_1.png", "normal": "blood_splat_1_n.png", "kind": "blood_splat|blood_pool|blood_smear|scorch|crater|hoofprints"} }`
- `assets/generated/ui/`: `key_art.png`, `loading_1.png`..`loading_3.png`, `crest_crusader.png`, `crest_sultanate.png`, `icon_food.png`, `icon_wood.png`, `icon_stone.png`, `icon_gold.png`, `parchment.png`.

**Avatar blocking**: while embodied the avatar sets `s.user["avatar.blocking"] = true/false` and `s.user["avatar.block_yaw"]` (world yaw the guard faces). The sim must treat blows on an embodied soldier arriving within ±60° of `block_yaw` while blocking as blocked (emit `Game.blocked`, no damage, small stamina cost in `s.stamina`).

**Building fire**: economy owns fire state (`b.fire`, damage over time, spread, burn-out) and drives visuals through `Game.fx.start_fire(pos, radius, intensity, -1, b.node)` / `set_fire` / `stop_fire`. Fire sources: projectiles with kind `&"fire"` (`projectile_impact`) and infantry torching (`damage_building(..., &"fire")`).

**Siege-engine and missile visuals** belong to the sim (it owns their data): engine props with animated parts, arrows/bolts/stones in flight (instanced). Fx handles what happens on impact (signals) and stuck arrows (`fx.stick_arrow`, called by the sim).

**Collapse hand-off**: economy calls `Game.fx.collapse(b)` from `destroy_building`; fx owns and frees `b.node`. Walls leave the culture's ruin prop.

**Optional API methods** (added during integration; baselines exist, callers still use `has_method` where noted):
- `TerrainApi.water_surface(x, z)` (-INF when dry), `time_of_day()` 0..1, `is_night()`, `set_weather(&"clear|haze|sandstorm|overcast")`, `obstacles()` → `[{pos, size: Vector2, yaw}]` baked into the nav grid (village houses, wells). `is_water` = deep impassable water only; fords have `water_depth > 0`.
- Ground speed (mud, marsh, wading): `TerrainApi.ground_speed(x, z)` returns 1 for firm ground. Mud gives 0.55; wading gives `1 - 0.7*depth` (minimum 0.3); sand 0.85; ploughed field 0.92. `bake_ground_speed(n, half, cell)` → bytes (speed*255, rows along z); the world module overrides it with a fast full-resolution version. `NavGrid` bakes it once (`nav.ground`). It adds path weight `3*(1-g)` and keeps smoothed paths out of bogs (`g < 0.67`) unless an end is in one. The sim reuses it (`grid.gspd`, `grid.ground(x,z)`). Foot soldiers are capped at `g`, cavalry at `g*(0.55+0.45g)`, siege engines at `g²`. Regiment anchors slow the same way, and slogging through mud or water (g < 0.8) adds fatigue `(1-g)*0.008/s` (cavalry 0.012). The avatar slows in mud (×0.6 on foot; ×0.45 at a canter or faster when mounted).
- `SimApi.knock(s, impulse)`: velocity change in m/s, callers scale by mass. `SimApi.disband(r)` optional (UI has a fallback).
- `EconomyApi.placement_reason(type, faction, pos, yaw)` → "" when placeable, else a short reason for the placement ghost.
- `AudioApi.reload_settings()`: re-read volumes from `user://settings.cfg`.
- Garrison: UI sets `Regiment.Order.GARRISON`; the sim walks the men in, hides them (`State.GARRISON`, `visible = false`) and fills `b.garrison`; economy turns garrison into tower arrows and ejects it on destruction.
- `BattleSetup.sides[i]` may carry `"army"` and `"siege_role"` from the battle-setup menu. `Regiment.user` keys used by UI: `ui.run`, `ui.group`, `ui.prev_stance`.

**Default key map** (UI owns RTS keys, avatar owns embodied keys; both create InputMap actions at runtime with prefixes `rts_` / `avatar_`):
- Command view: WASD/arrows pan, Q/E rotate, wheel zoom, middle-drag orbit, LMB select/box, double-click select type, RMB move/attack, RMB-drag formation line, Ctrl+0-9 / 0-9 groups, R run, H halt, F fire at will, G guard, L loose formation, Delete disband, B embody selected unit, Home focus keep, period cycle idle workers, Space/P pause, Esc menu, F1 help.
- Embodied: WASD move (mounted: W/S gait up/down, A/D steer), mouse look, LMB attack (direction from mouse motion), RMB block (with a bow: aim, LMB draw/release), Shift sprint, Space jump, Tab next soldier in regiment, 1 follow me, 2 hold here, 3 charge, 4 form line, wheel camera distance, V shoulder swap, B or Esc return to command.

## Round 4 contracts (Dec 2026: variety, construction, fire, destruction, controls, cinema)

**Fire arrows.** `Regiment.fire_arrows` (bool) and `fire_ammo` (fire volleys left) are set at spawn from the Defs unit key `"fire_arrows"` (int, bow and crossbow units only). `SimApi.set_fire_arrows(regs, on)` switches them on and off. The real sim fires `fire = true` projectiles while ammo lasts and spends one per volley.

**Fire spread.** `TerrainApi.fuel(x, z)` gives how readily the ground burns (0..1), and `TerrainApi.burn(center, r)` chars the ground and grass. The fire module owns a heat and fuel grid: it ignites from fire arrows, fire pots, burning buildings and collapses; spreads with wind and fuel; and pre-heats neighbouring cells, so areas near a fire catch more easily. Burning cells damage and panic soldiers (via `sim.damage(..., &"fire")` and morale) and ignite buildings through `economy.ignite`.

**Pre-fractured buildings.** `assets/buildings/<Model>_frac.glb` is optional. Its children are `MeshInstance3D` nodes named `chunk_<n>`, in the same model space as `<Model>.glb`, with each pivot at the chunk centroid. The chunks are closed meshes, and their inner faces use a material named `Inner`. Together they rebuild the silhouette. Use 20–150 chunks, bigger at the base. The destruction code detaches chunks as damage stages rise (holes, breaches) and simulates the rest on collapse. With no `_frac` file it falls back to the procedural collapse.

**Construction.** `rts/visuals.gd` shows staged construction driven by `Building.progress` 0..1: marked ground, foundation, walls rising in courses inside scaffolding (with a crane or treadwheel on big buildings), roof framing, finished. Workers on the site play Work.

**Selection.** Selected soldiers are no longer tinted. The command module draws a ring or disc on the ground under each selected soldier, plus banner highlights. `render/crowd.gd set_regiment_highlight` stays only for hover pulses, if anything.

**Siege engines.** Idle engines (no order) pick their own targets only while `Regiment.fire_at_will` is on (the hold-fire toggle); a ram ordered on a gate lines up on its axis, rolls into the passage and batters the doors.
- `SimApi.engine_fire_now(engine_or_regiment, aim) -> bool`: a siege engine looses at `aim` now, ignoring reload, deployment and ammo (a ram swings at the gate or wall it is battering); false for towers, dead or missing engines.
- `TerrainApi.set_time_of_day(hours)`: sets the clock (0..24); a running day cycle continues from there.
- `TerrainApi.waders() -> Array` and `TerrainApi.wildlife_spots() -> PackedVector3Array`: read-only ambient wildlife (wading birds as dicts `{pos, yaw, fly, t, from, to, dur}`, and their wading spots).

**Ownership this round.** Edit Defs only inside your own section with small `Edit` calls, and re-read before each edit.
- **units:** Defs `UNITS`/`MODELS`, `assets/units` (new models), `ui/roster.gd`.
- **animation:** `Workflows/Animation`, `render/crowd*` and its shaders, avatar animation blending, `assets/units/manifest.json` clip data.
- **buildings:** Defs `BUILDINGS` visual and size fields, `assets/buildings`, `rts/visuals.gd`.
- **fire and destruction:** `fx/**`, `sim/projectiles.gd`, fire state in `rts/economy.gd`, burn masks in `world/veg`.
- **controls:** `ui/command.gd`, `ui/hud/**`, `ui/markers.gd`, order execution in `sim/regiments.gd`.
- **performance:** `sim/sim.gd` hot paths, `sim/grid.gd`, `core/nav.gd`, world build time, vegetation draw calls.
- **cinema:** `cinema/**`, `Cinema.tscn`, `Workflows/Trailer`.

## Testing

Wrappers (bash): `tools/godot.sh <godot args>` runs the project; `tools/import.sh` re-imports assets under a lock (run it after adding importable files). Never run `--import` or the editor any other way.

User args go after `--`:

| Arg | Effect |
| --- | --- |
| `--mode conquest\|field\|siege` | battle type (`--battle` alone = conquest) |
| `--seed N`, `--biome levant\|desert\|river\|coast\|marsh`, `--side crusader\|sultanate`, `--weather clear\|haze\|overcast\|storm\|sandstorm`, `--size 1536`, `--scale 1.0`, `--time 0.36` | setup |
| `--stub sim,fx,...` or `--stub all` | force API base classes for those modules |
| `--autoplay` | every side is AI controlled |
| `--bench` | print `BENCH fps=… frame_ms=… soldiers=… draw_calls=…` every second |
| `--shot C:/abs/out.png --shot-at 8 [--shots 4 --shot-every 3]` | screenshot(s) at game time, then quit (needs a window: omit `--headless`) |
| `--cam px,py,pz,tx,ty,tz` | fixed camera (base command module honours it; keep honouring it) |
| `--quit-after S` | quit after S wall-clock seconds |
| `--timescale F` | game speed |

Headless smoke test: `tools/godot.sh --headless -- --mode field --quit-after 20`
Screenshot: `tools/godot.sh --resolution 1600x900 -- --mode field --cam 0,60,-200,0,0,0 --shot C:/…/shot.png --shot-at 10`
Look at screenshots with your image viewer tool. Put outputs under `tools/out/<module>/`.

Only one GPU: keep windowed runs short. ComfyUI jobs are queued serially by the content agent.

## Performance budgets (per frame at 4,000 soldiers)

sim ≤ 6 ms (stagger AI thinking, spatial hash, no per-frame allocations in hot loops, typed GDScript) · crowd ≤ 3 ms CPU (bulk `MultiMesh.buffer` writes) · fx ≤ 1.5 ms · economy + AI ≤ 1 ms amortised · ui ≤ 1 ms. GPU: units via instancing with LOD; ≤ 400 draw calls typical.

## Definition of done for a module

1. Entry script extends its API, keeps every public signature, parses cleanly.
2. Works with every other module stubbed (`--stub all` except yours) and with the real ones present.
3. Headless smoke test passes with no script errors; a screenshot proves the visuals.
4. A `README.md` in your folder: what exists, controls, tuning knobs, known gaps.
5. Report back: files, how to test, contract additions you need (Defs keys, signals, project settings), known issues.
