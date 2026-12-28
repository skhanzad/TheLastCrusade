# avatar/ — embodiment (third-person combat)

Entry: `avatar.gd` (`extends AvatarApi`, public signatures unchanged: `start`, `can_embody`,
`embody`, `release`, `is_active`, `soldier`). Everything else is preloaded from here.

| file | role |
|---|---|
| `avatar.gd` | orchestrator: input (runtime `avatar_*` InputMap actions), embody/release, time-scale (hit-stop, death slow-mo), writes `s.pos/yaw/vel/anim/state` every frame, orders, death → next man |
| `motor.gd` | foot locomotion (accel, sprint, jump, slopes, water, building slide on layer 2, crowd push) and mounted gaits (W/S gait ladder, speed-dependent turning, crash, couched-lance/trample charge, braced spears) |
| `melee.gd` | Mount & Blade directional melee: mouse direction → overhead/left/right/thrust, hold windup, release strike, live arc sweep vs `Game.sim.query`, AI parries, cleave, crush-through, dismemberment, guard (`s.user["avatar.blocking"/"avatar.block_yaw"/"avatar.block_arc"]`), stagger, guard break |
| `archery.gd` | draw / hold fatigue / zoom / sway / spread, camera-aimed `fire_projectile(&"arrow")`, ammo |
| `weapons.gd` | per-model weapon table (reach, timings, arcs, damage kinds per direction) and bows |
| `rig.gd` | skinned body + mount via `Game.crowd.make_skinned/make_mount`, rider on `RiderSocket` (Camel: `Back` bone), blood overlay, AnimationTrees |
| `proc_pose.gd` / `poses.gd` | `SkeletonModifier3D` procedural fallback (walk cycle, ride pose, spine twist, arm key poses with weapon-axis wrist solve) |
| `camera_rig.gd` | third-person over-the-shoulder camera, collision (terrain + layer 2), zoom, shoulder swap, bow zoom, shake/punch, death orbit |
| `hud.gd` | health/stamina, gait, ammo, direction chevrons + guard arc, bow crosshair, compass with regiments, orders, kill feed, blood vignette, death prompt |
| `test_driver.gd` | `--avatar-test` functional test and `--shot` showcase |

## Controls
WASD move (mounted: W/S change gait, A/D steer) · Shift sprint · Space jump · mouse look ·
LMB attack (direction = last mouse movement, hold to wind up, release to strike; bow: hold to
draw, release to loose) · RMB block (bow: aim zoom) · X bow/melee · wheel camera distance ·
V shoulder · 1 follow me · 2 hold here · 3 charge · 4 form line · Tab next man in regiment ·
B / Esc back to command. Dead: Space take the next man, B command (auto after 5 s).

## Animation: clips vs. procedural
The human tree is `loco (Idle/Walk/Run) → Blend2 Ride → upper one-shots (bone-filtered to the
spine/arms) → full-body Death1/Death2`, advanced manually. Every slot checks the clip exists;
missing clips fall back to `proc_pose.gd` (weights are driven per slot, so a model with only
some clips mixes both). One-shot timing reads `assets/units/manifest.json` (`impact`,
`release`, length); mount gaits read `assets/animals/manifest.json`. Gallop/Death/Rear for
horses are procedural until the clips land, then picked up automatically.

## Tuning knobs
`weapons.gd` (all combat numbers) · `motor.gd` consts at top (accel, turn, charge damage) ·
`camera_rig.gd` (distances, FOV, sensitivity) · `avatar.gd` `hitstop()` / death slow-mo.
`--avatar-no-hitstop` disables hit-stop.

## Testing
```
tools/godot.sh --headless -- --mode field --scale 0.4 --avatar-test --quit-after 40
tools/godot.sh --headless -- --mode field --scale 0.4 --avatar-test --quit-after 70 --stub terrain,crowd,fx,audio,sim,economy,command
tools/godot.sh --resolution 1600x900 -- --mode field --scale 0.5 --avatar-test --shot D:/myGame/TheLastCrusade/Crusade/tools/out/avatar/real.png --shot-at 12 --shots 4 --shot-every 2
```
Prints `AVATAR_TEST PASS|FAIL name detail` and `AVATAR_TEST_SUMMARY ... avatar_cpu_ms=`.
The test keeps the body alive (god mode) except in the death step; `--avatar-mortal` turns
that off, `--keep-running` keeps the game open, `--avatar-show melee|block|mounted|camel|bow`
restricts the showcase. In the block step the harness points nearby foes at the avatar via
`sim._set_target` (the real sim only engages when regiment centres are close).

## Known gaps
- Procedural fallback is readable but stiff; no strafe/turn-in-place clips.
- Attack1/Attack2 are mapped to directions by guess (overhead/right → Attack1, left/thrust → Attack2).
- Horse hp is not separate from the rider; no friendly fire.
- Sim guard check is a fixed ±60° (ignores `avatar.block_arc`, shields cover 85° here).
