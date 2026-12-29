# render/ — crowd renderer

`crowd.gd` (`extends CrowdApi`) draws every `Soldier` and its mount as GPU-skinned MultiMesh
instances. It keeps every public signature of `core/api/crowd_api.gd`. Animation runs entirely on the GPU,
driven by `global uniform float game_time`. The CPU writes only a 20-float record per soldier,
and only when it changes or is due.

## Files

| File | What it does |
| --- | --- |
| `crowd.gd` | Module entry. Batches, bands, instance bookkeeping, staggered updates, CPU API. |
| `crowd_asset.gd` | One rig (body or mount): bakes clips into a bone-matrix texture, builds near/mid/low meshes and materials, CPU pose sampling for `bone_world`. |
| `crowd_common.gdshaderinc` | Skinning, crossfades, gore collapse, procedural deaths, rider seating/falling, blood, highlight. |
| `crowd_opaque.gdshader` / `crowd_alpha.gdshader` | Thin wrappers (opaque double-sided / depth-prepass alpha for face "portrait" surfaces). |
| `tests/crowd_lab.tscn` | Isolated lab (base terrain, no sim): `models`, `riders`, `gore`, `clips`, `bench`, `api`. |
| `tests/inspect*.tscn`, `tests/probe.tscn` | Dev dumps of GLB structure/materials, and the shader-capability probe. |

## Design

- **Baking.** Each GLB's clips are sampled straight from the Animation tracks into an RGBA16F texture
  (half the bandwidth of RGBA32F): 3 texels (a 3x4 matrix) per skin bind per frame, one row per frame. Loops
  are sampled at 30 fps, one-shots (strikes, parries, hits, deaths) at 60 fps. The texture is linearly filtered
  along the rows, so the GPU interpolates between baked frames for free (no 30 fps stepping in slow motion or
  at high frame rates). Row 0 is the rest pose. The clip table `vec4 clips[32]` holds (start row, frames, flags,
  fps). Root XZ motion is stripped from looping clips. Results are cached in
  `user://crowd_cache/<key>_<glb mtime>_v4.bin`, so a re-exported GLB re-bakes automatically.
- **Missing clips.** These fallbacks apply until real clips exist:
  - Run → Walk×1.8, Attack2 → Attack1, Cheer → Idle×1.6, ParryL/ParryR → Block, Idle2 → Idle, and so on
    (`HUMAN_FALLBACK`/`MOUNT_FALLBACK`).
  - A missing Death clip gets a procedural topple: humans fall backwards, mounts roll onto their side.
  - Anything else falls back to the rest pose. Lengths come from the asset, then the manifest, then `CrowdApi`.
- **Meshes and bands.** Each rig has three meshes:
  - **near**: the full GLB mesh, with the portrait (face) alpha surfaces.
  - **mid**: `<Model>_far.glb` when it exists, otherwise the coarsest Godot auto-LOD with at least 3k tris.
  - **low**: about 1k tris, vertex-clustered (10 cm cells, 14 cm for mounts). The albedo, AO, roughness and metal are
    baked per vertex, so it needs no textures. It is cached as `..._low3.bin`.

  Each (rig, band) pair is one MultiMeshInstance3D:
  - **NEAR** (< `near_dist`): the near mesh. It casts no shadow itself; a mid-mesh shadow-only proxy does.
  - **MID** (< `mid_dist`): the mid mesh, with a low-mesh shadow proxy.
  - **FAR**: the low mesh, casting its own shadows.

  Proxies share the batch's instance buffer. Band switches use hysteresis. `near_budget` (160) shrinks
  the near radius when too many soldiers crowd the camera.
- **Map tiles.** MID and FAR batches are further split per `tile_size` (40 m) map tile, i.e. one
  MultiMeshInstance3D per (rig, band, tile). Each tile's bounds are its square plus 8 m, over the terrain
  height range of the tile (a soldier standing outside, e.g. on a wall, grows them). The camera and every
  directional shadow split then cull whole tiles: with one map-wide FAR batch, every far soldier was drawn
  into all 4 shadow splits. A soldier keeps its tile until 4 m outside it. `far_shadow_dist` (0 = off) can
  stop tiles wholly beyond that distance from casting; measured ~0 gain at the RTS bench, so off. Emptied
  tile batches are re-keyed to the next tile the same rig and band needs, so the node count follows the
  tiles occupied now, not every tile visited. Each soldier caches the region where neither a tile change
  nor a box growth is due (`_sr`), so the per-update cost is one bounds test; only the MID/FAR batches due
  this frame are visited. Measured (field 2.75, 1080p, bench cam, in-process A/B): GPU 13.95 -> 11.02 ms,
  shadow primitives 22.2M -> 6.2M, crowd CPU unchanged (1.74 -> 1.67 ms).
- **Instance record.** A raw MultiMesh buffer, 20 floats: position, yaw, velocity, write time,
  clip t0/speed/previous-clip time, tint, mount clip data and 3 packed bitfields. The layout is
  documented at the top of `crowd_common.gdshaderinc`. The shader extrapolates position from
  velocity between writes. That lets the CPU rewrite NEAR every frame, MID every 2 frames, FAR every 4,
  and settled corpses (dead > `settle_time`) every 20. Each dirty batch is uploaded with one
  `multimesh_set_buffer`.
- **Crossfades.** A clip change cross-fades from the previous clip, which keeps playing (its local time at
  t0 and its speed are in the record), with a smoothstep weight. The blend time is per transition
  (`_blend_index`, table `BLEND_DUR` 0.08–0.5 s): 0.08 s into a flinch, 0.12 s into guard/parry/death,
  0.2 s into a strike from walking, 0.25 s walk↔run and recovery to guard, 0.3 s start/stop, 0.4 s
  idle↔guard. A future t0 (a scheduled strike or parry) keeps the old clip running until it starts.
  The same scheme drives the mount's gait under a rider.
- **Locomotion.** Walk↔Run cross-fades are foot-phase matched (each loop's left heel strike phase is measured at
  bake time, `sync_phase`). Speed changes and the sim's t0 rebases are folded into a per-soldier phase offset
  (`INSTANCE_CUSTOM.x`), so a soldier never restarts or skips his stride. Every other soldier idles on `Idle2`
  (a second mocap take) and idles start at a random phase, so ranks do not breathe in lockstep.
- **Turning.** The displayed yaw eases toward the sim yaw (`turn_k`, capped at `turn_max`; horses ×0.45) and
  the shader extrapolates it between staggered writes with the exact rate. Bodies lean into turns
  (`lean_gain` × yaw rate × speed, max 12°), riders together with their horse.
- **Melee pairs.** `parry_clip(model, strike)` names the defence that meets a strike (Attack1/Thrust → ParryL,
  Attack2 → ParryR, Attack3 → Block). The sim starts it so its contact frame (`impact` in the manifest) lands
  on the attacker's impact frame.
- **Ground.** Foot soldiers' skinned vertices are clamped at the model's ground plane (long hems in deep crouches
  pile on the ground instead of sinking).
- **Riders and mounts.** One mount atlas holds Destrier, Courser and Camel. A rider samples the mount's
  `RiderSocket` (the camel uses `Back` plus the Defs/manifest seat) on the GPU, so it bobs with the gait.
  A dead rider slides off sideways; a dead mount rolls over. Riders whose mount is dead lie beside it.
- **Gore.** `GORE_HEAD`/`GORE_ARM_R`/`GORE_ARM_L` collapse the Head / UpperArm chains to their joints and
  draw flesh-coloured stumps.
- **Blood.** `s.blood` drives an arterial-red noise mask, wet then drying. It is weighted to legs, belly and
  the weapon arm, and is roughness-aware.
- **Highlight.** `set_regiment_highlight` uses a 15-entry palette. It draws a rim up close and fades in a
  flat tint with distance.
- **Visibility.** `s.visible=false` collapses the instance, which is used for ragdoll handoff.

## Tuning knobs (`Game.crowd.<name>`)

`near_dist` 30, `near_budget` 160, `near_min` 8, `mid_dist` 120, `hysteresis` 5, `mid_stagger` 2,
`far_stagger` 4, `cpu_budget_ms` 2.5 (over budget: MID/FAR stagger ×2..×4 automatically), `frozen_stride` 20, `settle_time` 6, `turn_k` 14, `turn_max` 9, `mid_shadows`, `far_shadows`,
`preload_models` (bake every model of the cultures in play during `start()`), `tile_size` 40 (0 = untiled),
`far_shadow_dist` 0. Dev: `--crowd-tiles N`, `--crowd-wab tiles=A/B|farshadow=D` (in-process GPU A/B, prints
`CWAB` lines with GPU ms and shadow-pass primitives per state; `tools/out/anim2/perf/cab.sh`).

Shader uniform `lean_gain` (0.045). `blend_time` is a legacy knob (per-transition times are fixed in the table).

`stats()` returns `instances soldiers batches near mid far lists near_radius stagger_x cpu_ms cpu_peak_ms updates bodies mounts load_ms`.
With `--bench`, a `CROWDBENCH` line is printed every 2 s. Dev only: `--crowd-cam D` (see Tests).

## Measured (RTX 4080 SUPER)

| Scene | Result |
| --- | --- |
| lab, 2560×1440, 4,000 moving soldiers (10% mounted) + 3,000 corpses | 70–71 fps, crowd 2.4–2.5 ms, 151–167 draw calls, 48.7M prims |
| field `--scale 2.5`, 1600×900 (3,644 soldiers, 670 mounts) | 82–89 fps, crowd 2.1–2.6 ms, 150 draw calls, 33M prims |
| field `--scale 1` / `--scale 2.5` autoplay battle, headless | crowd 1.1 ms / 1.8 ms (with corpses) |

## Tests

```
# real game (headless CPU numbers; CROWDBENCH line every 2 s)
tools/godot.sh --headless -- --mode field --quit-after 30 --bench
tools/godot.sh --headless -- --mode field --scale 2.5 --autoplay --timescale 3 --bench --quit-after 75
# real game screenshots; --crowd-cam D keeps the --cam camera D m from the soldier nearest its target
tools/godot.sh --resolution 1920x1080 -- --mode field --scale 2.5 --autoplay --timescale 3 \
    --cam 14,30,-30,15,0,-5 --crowd-cam 4.5 --shot D:/…/field_close.png --shot-at 150 --shots 3 --shot-every 15
# lab
tools/godot.sh --resolution 1600x900 res://render/tests/crowd_lab.tscn -- --lab models|riders|gore|clips|api \
    [--cam px,py,pz,tx,ty,tz] [--near M --mid M] --shot D:/…/x.png --shot-at 3
tools/godot.sh --resolution 2560x1440 res://render/tests/crowd_lab.tscn -- --lab bench --n 4000 --corpses 3000 \
    --cam 0,90,150,0,0,0 --bench --quit-after 25
```

Animation labs and dev flags:

```
# matched strike/parry pairs (Knight/Faris/Spearman/...); --parry late reproduces unmatched timing
tools/godot.sh --resolution 1920x1080 --fixed-fps 30 res://render/tests/crowd_lab.tscn -- --lab duel --pairs 4 [--parry late]
# marching column: idle, walk, wheel, run, slow, halt (camera follows; --cam-off x,y,z)
tools/godot.sh --resolution 1920x1080 --fixed-fps 30 res://render/tests/crowd_lab.tscn -- --lab column
# real game melee close-up: --crowd-cam-fight prefers fighting soldiers, --crowd-cam-hold S keeps the pick,
# --realtime-at T drops --timescale to 1 at game time T
tools/godot.sh --resolution 1920x1080 --fixed-fps 30 -- --mode field --sim-clash --sim-clash-gap 50 --timescale 2 \
    --realtime-at 21 --crowd-cam 4 --crowd-cam-fight --crowd-cam-hold 20 --shot D:/…/m.png --shot-at 22 --shots 60 --shot-every 0.0333
# GPU A/B against the previous shader (tests/legacy/, dev only)
tools/godot.sh ... --bench --wgpu --crowd-ab legacy
```

`--lab api` prints `API PASS/FAIL` lines. It covers clip lengths, `bone_world` on foot and mounted,
`make_skinned` loop modes, `make_mount`, highlight, hiding and instance counts.

## Known gaps

- The low LOD shows some colour patchiness where clothing layers overlap. This is fine at the >120 m it is used.
- No impostors. Bands are not spatially culled: each batch's AABB is the camera box, so MID/FAR proxies
  render into every shadow cascade.
- Portrait (face) surfaces render only in NEAR. MID and LOW show the face from the base texture.
