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
  building is multiplied by `POP_SCALE` (2) and capped at `POP_MAX` (1000).
- Build range: within 75 m of one of your buildings (keep 130, camp 55, farm 45); camps may go
  3x as far (expansion), towers/walls 2x. AI keeps 3-4 m lanes between buildings.
- Construction speed: `n_builders^0.75 / Defs time`. Sites start at 10% hp.
- Damage: `amount * KIND_MULT[kind] * 20 / (20 + armour)` (crush halves armour; arrows x0.1,
  blades x0.5, chop x0.8, boulder x0.4, stone x0.5 - engine shots already carry `vs_building`).
  Stages at 66% / 33%.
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
- Army: weighted unit picks with counters to the scouted enemy mix; the workshop trains first
  and an unaffordable engine reserves its cost for up to 90 s.
- Waves: launched when home power >= `wave_regs * 45 * (1 + 0.3 * waves)` (or pop-capped, or
  late); gather at a staging point, march in <=160 m legs, engage armies met on the way
  (`ai_command attack`), then siege the keep (or raid economy on early waves): breach walls
  found blocking the path, engines first on towers, retreat at 35% strength. Fresh regiments
  reinforce the wave in the field every 20 s; after two waves the general joins and the guard
  is dropped. Threats at home recall far waves.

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

## Measured (headless, real sim/fx/crowd/audio, terrain + command stubbed, 1536 m map)

- Passive player vs normal AI: keep destroyed at 24.9 min (wave launched at 10 min, 7 min
  march over the 1.4 km between start slots, ~6 min storming the keep).
- AI vs AI (normal, balanced vs rush): 900-1000 men each by 35 min, 3-4 waves per side with
  big mid-map battles (~500 kills each), waves reach 550-650 m from the enemy keep, but no keep
  falls within 44 min - defenders fighting next to their production win the attrition.
- Siege (546 attackers + 2 trebuchets, 2 mangonels vs 338 defenders in a walled town): breach
  at ~4 min, defenders wiped / keep taken at 5-6 min.
- Field: the sim's field general runs both armies (this module stands aside); decided at 6.7 min.
- CPU: whole rts module 12-20 ms per game-second (about 0.2-0.35 ms per frame at 1x),
  of which the AI brains are 4-10 ms per game-second for two factions.

## Known gaps

- No fog of war: the AI's scouting reads enemy regiments within ~260 m of its scouts/base.
- Workers fight only through the sim's loner logic; they flee/shelter rather than militia up.
- Siege mode has no economy pressure on the attacker (fixed army + workshop).
- Mirrored AI-vs-AI conquest games tend to stalemate (see above); gold runs out around 25-30
  min on the fallback resource layout, after which armies are food/wood units only.
- Builders: masonry takes 0.15x hand-weapon and 0.35x ram damage (gates full) - rams are for
  gates, trebuchets for walls and keeps.
