# sim/ — battle simulation (extends SimApi)

Soldiers, regiments, melee, cavalry, missiles, siege engines, morale and the AI field general.
Entry: `sim.gd` (`extends SimApi`). No `class_name` here; helpers are preloaded.

| file | what |
|---|---|
| `sim.gd` | public contract (spawn, orders, damage/kill/knock, queries, fire_projectile), per-frame loop, struct-of-arrays kinematics, spatial hash, steering, think, melee, charges, shooting, profiling, battle summary |
| `unit.gd` | `Unit extends Soldier`: sim-private per-soldier state (mode, melee/missile timers, path, slot) |
| `troop.gd` | `Troop extends Regiment`: formation, live state, combat, morale inputs, AI scratch |
| `grid.gd` | 2 m grid: terrain height cache, blockers (terrain / buildings), building raster |
| `regiments.gd` | formation slots, anchor marching (nav path once per order), wheel / about-face, orders, engagement, charges, volleys, skirmish, brace, rout / rally |
| `projectiles.gd` | arrows, bolts, stones, boulders (bounce + roll through ranks), naphtha pots; MultiMesh rendering |
| `siege.gd` | engines from `assets/props` (parts from Parts.json), crews, movement, deploy, aim, fire, rams, towers (dock + unload over the wall), damage / wrecks |
| `morale.gd` | morale model, auras, horse fear, rout / rally, healing, burning |
| `tactics.gd` | `ai_command` (attack/defend/hold/retreat) and the FIELD GENERAL for AI factions in field mode / `--autoplay` |

## Frame loop (all inside `_process`, times printed with `--bench`)
1. `_integrate` — every soldier, every frame: accelerate toward the steering velocity, knock and airborne
   physics, blocker slide, terrain height, turn toward the facing. It runs on **WorkerThreadPool chunks
   of 256** (`--sim-nothreads` turns that off). Knocked men and moves into blocked cells go to a serial
   pass. The spatial hash (2 m cells, `_heads/_nxt`) is incremental: a man is relinked only when he
   changes cell.
2. `regs.step` — the formation anchor moves every frame; regiment ticks run at 10 Hz, staggered.
3. `siege.step`, then `_steer_batch` — round-robin at 10 Hz. Men in formation steer at about 5 Hz, and
   men settled on their slot at about 2 Hz. The pure part (`_steer`) runs on up to 5 worker threads.
   Anything with shared side effects comes back as an action code and runs afterwards on the main thread:
   strike start, arrival, re-path, lost target.
   GDScript property access contends inside the engine when many threads use it. Measured on a 14900K,
   steering scales about 2.5x at 4–6 threads and collapses past 8, so the thread counts are capped.
4. `_think_batch` (4 Hz) → melee strikes, charges, shooters → projectiles → morale (2 Hz) → tactics (1 Hz).

Hot kinematics live in packed arrays indexed by `Soldier.idx` (`_vx _vz _dvx _dvz _face _yw _acc _trn _kf`).
Use `set_vel()`, `set_face()`, `mark_knock()` and `freeze()` when you change motion outside the integrator.
`s.vel` always holds the real ground velocity, which the crowd renderer uses to extrapolate.

## Conventions other modules rely on
- `Death1` = falls backward (blow from the front), `Death2` = falls forward (blow from behind).
  `s.knock` carries the death or shove impulse, which fx ragdolls can use.
- `sim.knock(s, impulse)` is the public shove (avatar contract). `impulse` is a velocity change in m/s;
  callers scale it by mass themselves (`* 80 / s.mass`). `y > 2` throws a man on foot into the air,
  and dead men fly as corpses.
- Avatar agreement:
  - The guard works within `s.user["avatar.block_arc"]` (half-angle, default 60°) of `avatar.block_yaw`,
    for both melee and missiles.
  - An embodied shooter's `fire_projectile` flies the flat direct solution through `to`, with no lob and
    no sim scatter.
  - AI men fight a lone embodied enemy who comes within reach + 2.5 m (riders + 3.5 m). Archers in formation
    shoot him inside 80% of their range, even while marching.
- Optional Defs keys: units may add `weapon_kind` and `reach` (otherwise the `WEAPONS` table in `sim.gd`
  is used). The sim also reads `heal`, `aura`, `mass` and `horse_fear`, engine `carries`, and CULTURES `crew_model`.
- In field mode the field general owns its faction. `ai_command()` on that faction is ignored, except `retreat`.
  A side has lost the field when its standing (not routing) men fall below 15% of what it fielded,
  or below 20% of the enemy's standing men. If that holds for 8 s, the sim calls `Game.end_battle`.
- Audio banks used directly: `horse_gallop`, `war_cry_*`, `boulder_roll`, `ram_hit`, `trebuchet_release`,
  `mangonel_release`, `ballista_fire`, `wood_crash`.

## Tuning knobs
`STEER_HZ`, `THINK_HZ` and `INTEG_CHUNK` are at the top of `sim.gd`. `WEAPONS` and `LEADER_WEAPONS`
set reach, weapon kind and attack interval. Hit chance is `0.45 + (atk-def)*0.035`, and damage is
`(6 + atk*1.6) * rand(0.7..1.3)`. Shields block from the front; flank hits deal ×0.6 and rear hits ×0.25.
The charge bonus decays over 2.5 s. Morale targets live in `morale.gd: _update`.
`max_corpses` caps the bodies left on the field.

## Testing
```
tools/godot.sh --headless -- --mode field --autoplay --quit-after 180 --bench --scale 2.5
  --bench      : SIM line every 5 s (soldiers, fighting, sim_ms avg/max, regiment modes) + per-section profile
  --simprof    : adds steering cost per mode / per section
  --simbench   : one-off micro-benchmark at frame 400
  --timescale 3: reach the clash sooner
  --sim-clash [--sim-clash-gap 260] : test aid, slides both field armies to 260 m apart at battle start
  --simcam fight|cav|siege|army0|army1 [--simcam-dist 30 --simcam-h 9 --simcam-yaw 0.6] with --cam ...:
                 the fixed test camera follows the densest fight (for --shot screenshots)
  --sim-nothreads: run integration and steering on the main thread only
```
On exit, a battle summary prints casualties per side and role, kills, routs, rallies, fled, arrows,
sim ms by soldier count, and the winner. Timings are wall-clock. On a hybrid CPU with other jobs
running, pin the run to the P-cores: `tools/out/sim/pbench.cmd out.txt <godot args>`.

## Known gaps
- Trample only happens during charges. Garrison is basic: men are hidden inside and do not shoot from walls.
- Engine arm swing direction and the tower bridge drop have only been checked in screenshots, not in a full siege.
- Melee pairs are matched one-to-one within 3x3 cells. There is no true shield-wall push simulation beyond mass-weighted separation.
