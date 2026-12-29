# Workflows/Animation — unit animation pipeline

Python (numpy) + Blender batch pipeline that turns a rigged body GLB into the game's unit GLBs:
`Crusade/assets/units/<Model>.glb` (main, ~12.5k tris), `<Model>_far.glb` (~3k tris), their `.import` files
(loop flags) and the model's entry in `Crusade/assets/units/manifest.json`. The crowd renderer bakes the
clips into bone-matrix textures at runtime (cache keyed by the GLB mtime), and the embodied avatar plays the same
clips through an AnimationTree.

## Run

```
cd Workflows/Animation
python build.py lod   Model[,Model..]|P0|P1|ALL      # Blender decimation -> out/lod/<Model>_main|_far.glb
python build.py bake  Model[,Model..]|ALL            # all CLIPS -> out/stage/<Model>.glb/_far.glb/.json (verified)
python sheets.py      Model[,..] stage               # contact sheet of every clip -> sheets/<Model>.png (CHECK IT)
python build.py ship  Model[,Model..]                # into Crusade/assets/units + .import + manifest entry
bash ../../Crusade/tools/import.sh                   # Godot import (locked; the only allowed import path)
```

`bake` runs one process per model (12 at most): ~45 s for most bodies, ~200 s for the heavy ones (King,
Axeman, Monk). `ship` is atomic per file (write `.tmp`, `os.replace`).

## Adding a new body model

1. **Source.** `Rigged/Units/<Name>.glb` (or `Sultanate/Rigged/Units/`): one mesh, one skin with the 23 joints of
   `build.JOINTS23` (same names), metres, Y up, facing +Z, feet on y = 0, weapon/shield props skinned to the
   hands. Floor-length robes skinned to `Hips` are fine: `assemble.hem_lift` shortens them to ankle length.
   Props may carry stray weights of the bones they rest against in the bind pose (a poleaxe butt on the toes, a
   shield on the thigh): `assemble.rigid_props` keeps only the hand weights inside each prop's volume
   (`stage/<Name>.json` `rigid_prop_verts` = vertices fixed; on a haft also partly hand-weighted vertices over
   0.3 m from the wrist), and `assemble.prop_seams` drops the triangles welding a rigid prop to the body where
   they touched in the bind pose (they would stretch into slivers). Off-hand shaft grips scale with arm length
   (`clips.GRIP_REF_ARM`) and slide along the shaft when out of reach (`solve.SLIDE_MIN`). Bows: the facing is
   found from the string (tip-to-tip chord), the bow hand rolls freely except in the shooting keys.
2. **Class.** Add `'<Name>': '<class>'` to `rig.CLASS`. Classes: `sword_shield`, `lord` (one-handed sword,
   free hand), `cane`, `greatsword`, `dane_axe`, `poleaxe`, `tool`, `staff`, `spear`, `banner`, `bow`,
   `carry`. If both hands share one fused prop (greatswords, carried books/baskets), add it to `rig.TWO_HANDED`.
   The class picks the weapon family (`combat.FAM`, `library.FAMILY`), the arm handling of the mocap clips
   (`mclips` tables) and the off-hand grip on shafts (`SHAFT_L`).
3. **Lists (optional).** Add it to `CRUSADER`/`SULTANATE` in `common.py` if it should be part of `ALL`. Any
   name works on the command line.
4. `python build.py lod <Name>`, then `bake`, check the `sheets.py` sheet and `out/stage/<Name>.json` `diag`:
   - `arm` = worst hand reach error in m (anything over ~0.05 shows as a hand off its grip),
   - `wrist` = worst wrist bend in degrees (over ~75 looks broken),
   - `<Clip>_sink` = deepest body vertex below the ground (the crowd shader clamps the rest at y = 0).
5. `python build.py ship <Name>` and `bash Crusade/tools/import.sh`. The crowd picks the model up by name
   (Defs/roster entries are owned by the gameplay side).
6. Roster bodies (`Workflows/Roster/animate.py Name:class ..`, e.g. Crossbowman:cane Pilgrim:staff
   Javelineer:spear) run this same bake from their own work dirs: re-run it after changing clips here.
   Recoloured variants (`Workflows/Roster/variants.py`, manifest entries with `variant_of`) copy the shipped base
   GLBs: re-run their `build` + `ship` after a base model is re-baked (`build.py ship` prints a NOTE listing them).

## Clips (`build.CLIPS`)

| Clip | Loop | Source / notes |
| --- | --- | --- |
| Idle | yes | CMU 137_41 4.17–7.93 s, torso neutralised, class arms |
| Idle2 | yes | CMU 86_04 11.77–16.70 s (other performer/rhythm); every other soldier idles on it |
| Walk / Run | yes | CMU 07_01 / 09_01 cycles, speed-matched (1.4 / 3.5 m/s in the manifest) |
| Work | yes | CMU 80_71 chopping loop (carry family: keyed) |
| Guard | yes | keyed combat stance (Liechtenauer-style high guard for swords, shield covering), breathing |
| Attack1/2/3, Thrust | no | keyed: forehand, backhand, overhead (one-handed chamber beside the head), lunge. Hip-led, lead-foot step, follow-through, recovery to Guard. `impact` = contact phase |
| Block | no | `impact` 0.30 = shield/blade meets the blow |
| ParryL / ParryR | no | blow arriving on the defender's left / right; `impact` 0.34. Shield punches out (left) or blade parries with shield support (right); two-handers parry blade-up; spears beat the blow aside with the shaft |
| Hit, Death1/2 | no | keyed reactions; deaths carry `ground` |
| Shoot, Ride, RideAttack, RideShoot, Cheer, Brace, Push | | keyed (`library.py`, `mounts.py`) |

The sim matches defence to attack (`sim._schedule_parry`): the defender's parry clip is chosen by
`Game.crowd.parry_clip(model, strike)` (Attack1/Thrust → ParryL, Attack2 → ParryR, Attack3 → Block) and started
so its `impact` frame coincides with the attacker's `impact` frame. Keep `impact` meta accurate when re-authoring.

Melee body mechanics (`combat.body_keys`): `A1/A2/A3/T` cuts and lunge, `ST` bladed lunge (spears, two-handed
thrusts, carry shoves: the left shoulder leads so the front hand stays on the shaft), `B` block, `PL/PR` parries,
`H` hit. Weapon arcs are per family (`r_cuts`, `l_shield`, `spear_keys`, `bow_keys`, `carry_keys`,
`parry_arms`). Hands are keyed in world space relative to the moving shoulder (`wH`/`wa`/`we`), so a key puts the
weapon exactly where it is drawn whatever the torso does.

## Mocap

Only CMU Graphics Lab mocap (free for any use, attribution in `Workflows/Generated/LICENSES.md`) is used:
`mocap/cmu/*.bvh`, loaded by `mocap.py` (parsed as data, never executed). Do NOT add non-commercial datasets
(Bandai Namco, LaFAN1, AMASS, ...). Loop windows are found with `mclips.find_cycle(take, a, b, pmin, pmax)`.

## Manifest

`assets/units/manifest.json` has other writers (roster variants, other tools). `build.update_manifest(fn)` does a
read-modify-write under the lock file `manifest.json.lock` (O_EXCL create; stale after 300 s) and an atomic
replace. `manifest()`/`ship` only update the entries of the models given and the global `clips` table; other
models' entries and unknown keys are kept. Use the same helper (or lock) from any other tool that writes it.
