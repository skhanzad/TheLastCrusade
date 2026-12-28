# rts/ — buildings, economy, production, victory and strategic AI

Entry: `rts/economy.gd` (`extends EconomyApi`, every public signature kept). Helpers are
preloaded RefCounted scripts (no `class_name`):

| File | What |
| --- | --- |
| `economy.gd` | Placement + validation, construction ticks, nav blocking/gates, damage (armour + kind multipliers), damage stages, **fire** (DoT, spread, burn-out, douse), destruction (nav unblock, rubble weights, `fx.collapse` hand-off), population, victory for every mode, signals, log, public helpers |
| `visuals.gd` | Model instancing (buildings, wall-kit props scaled to segment length, composite camps, placeholder box), **construction sites** (foundation, procedural scaffolding mesh, Timber/Tools/Ladder props, model rising out of the ground), decor props around finished buildings, collision bodies (layer 2; gates = two piers + lintel + door slab), gate door animation (`LeftDoor*`/`RightDoor*` nodes), **farmland** (terrain-following mesh + furrow/crop-cycle shader; uses `assets/generated/ground/Farmland*` when present) |
| `workers.gd` | Worker jobs in `s.job`: gather loop (node -> Work clip -> carry 12 -> nearest drop-off -> back, re-target on depletion), farming (4 plots per farm), build/repair (repair costs 20% pro rata, douses fires), flee to keep/tower and shelter inside (adds arrows), auto-idle, manual-move detection |
| `production.gd` | Queues (max 5), training, spawn at the door + rally (resource rally = gather), pop reservation, Defs `limit`, research (forge upgrades applied to existing and future soldiers), tower/keep archery (`sim.fire_projectile` from the battlements, siege crews first, lead aiming), income, heal auras, hearth smoke, Wali gather aura, `morale_aura()` |
| `battle_start.gd` | `setup_battle` for conquest / field (battle line) / siege (walled octagonal town with towers, main gate + postern, houses, barracks, garrison, workers; besieger camp with army, siege train, tents, workshop) |
| `resource_spawner.gd` | Fallback resources when the world module provides too little near a start (forests, stone, gold, berries, sheep herd + contested mid-map clusters), drawn with MultiMesh/animal models |
| `fallback_siege.gd` | Adaptive building damage: only when regiments ordered against a building get no damage applied by the sim for 12 s (sim stubbed) |
| `ai.gd` | Conquest strategic AI (one per `is_ai` faction, also under `--autoplay`) |
| `ai_battle.gd` | Field and siege army AI |

## Rules and numbers (tuning knobs at the top of each file)

- Population counts men at army_scale 1 (regiment = Defs `size`, worker = 1). Defs `pop` of a
  building is multiplied by `POP_SCALE` (1; Defs `pop` already carries the scale) and capped at
  `POP_MAX` (1000).
- Build range: within 75 m of one of your buildings (keep 130, camp 55, farm 45); camps may go
  4x as far (expansion: 520 m from a keep, 220 m from another camp), towers/walls 2x. AI keeps 3-4 m lanes between buildings.
- Construction speed: `n_builders^0.75 / Defs time`. Sites start at 10% hp.
- Damage: `amount * KIND_MULT[kind] * 20 / (20 + armour)` (crush halves armour; arrows x0.1,
  blades x0.5, chop x0.8, boulder x0.4, stone x0.5 - engine shots already carry `vs_building`).
  Stages at 66% / 33%.
- Masonry (keep/wall/tower/gate, or Defs `flammable` < 0.3) takes hand weapons at x0.15 and
  ram crush at x0.8 (`MASONRY_HAND_MULT`, `MASONRY_RAM_MULT`; gates take rams in full).
  Repairs run at x0.3 while the building was hit in the last 8 s (`REPAIR_UNDER_FIRE`).
- Fire: `b.fire` 0..1 grows with flammability, burns `1.2%/s * max_hp * flammability`, fuel lasts
  ~110 s at full blaze, spreads within ~10 m, workers repairing douse it. Flammability by role
  (camp/farm 1.0, house 0.9, military 0.75, keep 0.25, stone wall 0, palisade 1.2) unless Defs
  has `flammable`.
- Workers: carry 12, rates (per s) tree .66, rock/gold .52, berries .7, sheep .9, farms Defs
  `farm.rate`; they jog trips longer than 22 m.

## Strategic AI (`ai.gd`, conquest)

- Difficulty from `side.difficulty` / `setup.difficulty` (easy, normal, hard, brutal). Table
  `DIFF` at the top: worker target 30/50/60/70, first attack window 720/420/380/340 s, wave size,
  counter-picking (normal+), towers (hard+), walls (brutal), workshop time, trebuchet count.
  Handicaps (gather/build/train speed, start stock) in `battle_start.gd` `_handicaps`.
- Personality per AI (`STYLES`): balanced / rush (fewer workers, attacks at 0.7x the window
  with smaller waves) / boom (more workers, 1.4x later, 1.6x bigger waves, +1 trebuchet).
  Rolled from the battle seed and offset by faction so rival AIs differ; force with
  `--ai-style rush|boom|balanced`.
- With the real sim (`Game.sim.tactics`) waves hand engagements to the sim's per-regiment
  tactical layer through `ai_command(&"attack", pos)`; long approaches are forced-march legs
  (`quick`) with halts when fatigue > 0.6. The idle army waits at a forward post (about a
  fifth of the way to the enemy) once the attack window opens.
- Work is sliced (economy 1.5 s, build 2 s, train 2 s, strategy 2 s, scouting 5 s; one slice
  per frame) so a brain costs a few hundredths of a ms per frame.
- Economy: workers trained at the keep up to the target; worker allocation is demand driven
  (wish-list building costs + ~3 regiments of the usual mix + wanted siege engines - stock,
  blended 55/45 with a time baseline; banked >1200 cuts a resource to 30%); exhausted kinds
  are skipped for 30 s; mining/lumber camps follow the resources (expansion camps up to 520 m),
  farms replace exhausted berries/sheep.
- Build order: houses ahead of the cap, camps, farms, barracks -> range -> stables -> workshop,
  second barracks/stable/range, temple, forge upgrades, towers/walls when threatened (hard+).
  Failed site searches are cached per type (20 s, camps 60 s).
- Army: weighted unit picks with counters to the scouted enemy mix; the workshop trains first.
  **Siege priority**: from `workshop_t` until the siege works is placed, and then until the
  first engine (a ram, wood only) is queued, its cost is held in reserve for as long as it
  takes - only camps, farms and a house that unblocks training may jump it, the army stops
  outbidding it (`army_first` off) and at the population ceiling regiments leave room for its
  crew. Later engines reserve their cost 90 s at a time. The siege works is placed on the
  enemy-facing edge (45-150 m out, 10 m clearance) and other buildings keep 18 m off it, so
  engines can roll out. Mid-game (t > 600 s, wood < 400) the worker target grows by 20%.
- Waves: launched when home power >= `wave_regs * 45 * (1 + 0.3 * waves)` (or pop-capped, or
  late); gather at a staging point, march in <=160 m legs, engage armies met on the way
  (`ai_command attack`), then siege the keep (or raid economy on early waves): breach walls
  found blocking the path, engines first on towers, retreat at 35% strength. Fresh regiments
  reinforce the wave in the field every 20 s; after two waves the general joins and the guard
  is dropped. Threats at home recall far waves.
- **Siege column** (real sim only): every engine finished joins a column that leaves at once
  with up to 6 escorts (topped up from home before any wave is reinforced), swings 320 m wide
  of the mid-map battle line to a flank point, **musters** there until the escort's power beats
  0.9x the enemy's power within 350 m of its keep (150 s at most), then **strikes**: engines run
  for their stand-off point (rams 14 m, others 0.8x range) with the escort (up to 10) defending
  a point just ahead of them; engines halt (45 s max) when foes reach them and the escort does
  not. Within 650 m of the keep the field wave retargets the keep as well. If the engines die
  inside 650 m of the keep, the escort storms on as an all-in wave.
- **Stuck engines**: the sim drives engines straight between 4 m nav waypoints and stops dead
  when the next 2 m sim cell is a building (no slide, no re-path). The AI watches each of its
  engines (`sim.blocked` growing while it does not move) and splices in a path found by A*
  over the sim's own blocker grid in a 60 m box (exact line checks, 0.6 m side clearance);
  after 6 fruitless tries it heaves the engine onto the nearest free cell centre. The `AI`
  log line shows `unstuck=paths/nudges`.
- Events: `AIEV F<n> t=<s> ...` lines for workshop placement, engines queued (and how long the
  wood was saved), column formed / musters / strikes / engine lost (with the enemies near it) /
  escort storms on. `--ai-debug` adds `COLDBG` engine traces. `--test-ram-hp N` (balance
  experiments only) gives the AI's new rams N hp.

## Public helpers (UI may call with `has_method`)

`placement_reason(type, faction, pos, yaw) -> String`, `spot_reason(...)`, `cost_reason(cost, faction)`,
`buildable_for(faction)`, `trainable_at(b)`, `researchable_at(b)`, `queue_reason(b, unit)`,
`research_reason(b, up)`, `try_build(type, faction, pos, yaw, workers)`,
`try_build_wall(type, faction, from, to, workers)`, `wall_plan(type, faction, from, to)` (ghosts),
`cancel_site(b)`, `assign_garrison(workers, b)`, `ungarrison(b)`, `idle_workers(f)`,
`workers_of(f)`, `worker_status(s)`, `pop_of(unit)`, `unit_count(unit, f)`, `morale_aura(pos, f)`,
`footprint(type)`, `exit_point(b)`.

## Testing

```
tools/godot.sh --headless -- --mode conquest --autoplay --timescale 4 --quit-after 400 --bench
tools/godot.sh --headless -- --mode siege --autoplay --timescale 4 --quit-after 200
tools/godot.sh --headless -- --mode field --autoplay --timescale 4 --quit-after 120
# isolation (everything but rts stubbed):
... --stub terrain,crowd,fx,audio,sim,avatar,command
# parse check of every rts script:
tools/godot.sh --headless res://tools/out/rts/check.tscn
```
The log prints `ECON t=...` lines (resources, pop/cap, worker jobs, buildings, regiments, keep
hp, CPU ms/frame) every 60 s (30 s with `--bench`), per-faction building/army lists, an `AI ...`
line per brain (difficulty/style, waves as `state#id power/start d=distance-to-enemy-keep`),
`RTS keep ... damage by kind {...}` when a keep falls, and `RTS_VICTORY` / `RTS_END` at the end.
CPU column: ms/frame, peak, ms per game-second and the split [sites work prod misc ai].
Passive-player test: drop `--autoplay` (faction 0 is then an idle human).

## Contract expectations of other modules

- sim: respect `Soldier.State.WORK` (do not override the `Work` clip or move the worker) and
  `State.GARRISON` / `visible = false` (sheltered workers: not targetable). Call
  `Game.economy.damage_building()` for melee, rams and engine hits (the rts fallback steps aside
  as soon as it sees external damage). Optionally read `Game.economy.morale_aura(pos, faction)`.
- fx: `collapse(b)` owns `b.node`; walls should leave the culture ruin prop (rts keeps the rubble
  cells passable at nav weight 3). `start_fire(..., b.node)` is attached to the building node.
- world: resource nodes in `Game.resource_nodes`; rts sets `node.user["slain"] = true` on sheep
  being butchered.

## Measured (headless, full stack, real world resources as of the expansion-sites update)

`--mode conquest --timescale 8 --quit-after 420 --bench` (55 game-min cap), normal AIs:
- Passive player (`--seed 1187`, no `--autoplay`): keep destroyed at 28.1 min (29.1 min on the
  previous resource layout).
- AI vs AI, seeds 1187 / 7 / 42: workshops placed at 10-13 min, first ram queued 13-17 min,
  the column leaves at once and rams reach the enemy keep (13-15 m) at 31-37 min in about half
  the columns, but arrive at 15-215 hp and are hacked apart within seconds (logged killers:
  men-at-arms/sergeants/ghilman/jandariya and the defender's parked ballistas, mangonels and
  trebuchets). No keep fell within 55 min on the new layout (keeps 82-100% at the cap). On the
  previous layout two runs ended at 50.4 and 50.9 min (escort storm, ram crush).
- Both sides use their full camp caps (6 lumber, 4 mining) - remote expansion sites included.
- CPU: rts module ~22-24 ms per game-second with 4 games sharing the machine
  (about 0.4 ms per frame at 1x), AI brains ~7-8 ms per game-second for two factions.

## Known gaps

- No fog of war: the AI's scouting reads enemy regiments within ~260 m of its scouts/base.
- Workers fight only through the sim's loner logic; they flee/shelter rather than militia up.
- Siege mode has no economy pressure on the attacker (fixed army + workshop).
- Mirrored AI-vs-AI conquest games are not reliably decided inside 40 min: 1.5 km between keeps
  at 1.2-1.6 m/s engine speed puts the first ram at the enemy keep at 31-37 min at best, and a
  lone covered ram (1200 hp, armour 25) dies to the first regiment that reaches it. Rams with
  2400 hp (`--test-ram-hp 2400`) died the same way.
- The sim's engine movement stops dead on a blocked 2 m cell (no slide/re-path); the AI works
  around it for its own engines (see "Stuck engines"), player engines are not covered.
