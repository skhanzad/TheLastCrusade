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

- **Baking.** Each GLB's clips are sampled straight from the Animation tracks at 30 fps into an RGBA32F
  texture: 3 texels (a 3x4 matrix) per skin bind per frame, one row per frame. Row 0 is the rest pose.
  The clip table `vec4 clips[32]` holds (start row, frames, flags, fps). Root XZ motion is stripped from
  looping clips. Results are cached in `user://crowd_cache/<key>_<glb mtime>_v3.bin`, so a re-exported
  GLB re-bakes automatically.
- **Missing clips.** These fallbacks apply until real clips exist:
  - Run → Walk×1.8, Attack2 → Attack1, Cheer → Idle×1.6, and so on (`HUMAN_FALLBACK`/`MOUNT_FALLBACK`).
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
- **Instance record.** A raw MultiMesh buffer, 20 floats: position, yaw, velocity, write time,
  clip t0/speed/previous-clip time, tint, mount clip data and 3 packed bitfields. The layout is
  documented at the top of `crowd_common.gdshaderinc`. The shader extrapolates position from
  velocity between writes. That lets the CPU rewrite NEAR every frame, MID every 2 frames, FAR every 4,
  and settled corpses (dead > `settle_time`) every 20. Each dirty batch is uploaded with one
  `multimesh_set_buffer`.
- **Crossfades.** A clip change blends 0.15 s from the frozen previous pose.
  A speed change rebases t0, so the clip keeps its phase.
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
`far_stagger` 4, `cpu_budget_ms` 2.5 (over budget: MID/FAR stagger ×2..×4 automatically), `frozen_stride` 20, `settle_time` 6, `blend_time` 0.15, `mid_shadows`, `far_shadows`,
`preload_models` (bake every model of the cultures in play during `start()`).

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

`--lab api` prints `API PASS/FAIL` lines. It covers clip lengths, `bone_world` on foot and mounted,
`make_skinned` loop modes, `make_mount`, highlight, hiding and instance counts.

## Known gaps

- No unit clips exist yet, so humans stand in bind pose (riders' legs hang straight). Clips, `_far.glb` and
  `manifest.json` are picked up automatically when they arrive.
- The low LOD shows some colour patchiness where clothing layers overlap. This is fine at the >120 m it is used.
- No impostors. Bands are not spatially culled: each batch's AABB is the camera box, so MID/FAR proxies
  render into every shadow cascade.
- Portrait (face) surfaces render only in NEAR. MID and LOW show the face from the base texture.
