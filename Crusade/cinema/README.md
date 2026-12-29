# cinema: in-engine film director (trailer)

Entry: `Cinema.tscn` (`cinema/cinema.gd`). It stages a real battle (`Battle.tscn` with a `BattleSetup` built from a
shot list), hides the game UI, then films scripted shots with a cinematic camera, grade, letterbox and title cards.
It uses only the public module APIs (SimApi, EconomyApi, FxApi, AudioApi, TerrainApi), Game signals and the shared data
classes (wading birds come from `TerrainApi.waders()`). No `class_name`.

```
tools/godot.sh --fixed-fps 30 --disable-vsync res://Cinema.tscn -- --cinema res://cinema/shotlists/trailer.gd --seq field \
    [--stills DIR] [--out DIR] [--from N] [--to N] [--res 1920x1080] [--ssaa 1.5] [--cseed S] [--cbiome B]
tools/godot.sh res://Cinema.tscn -- --cinema <list> --dump-terrain <stem>   # height/water/surface grids for scouting
tools/godot.sh --headless res://cinema/tools/parse_check.tscn               # parse every cinema script + shot list
```
Without `--seq` the sequence names are printed. `--stills` saves one review frame per shot. `--out` writes the film
frames (`frames/NNNNNN.png`, numbered by engine frame) and `cuts.json`. Run it with `--write-movie out/audio.avi` too: the
AVI is used only for its sound. The whole pipeline is `Workflows/Trailer/render.sh` and then `assemble.py`.

## Files

| File | Role |
|---|---|
| `cinema.gd` | Window size, shot list loading, BattleSetup (mode conquest, both sides without player or AI, fixed time of day and weather, `army_scale`), terrain dump, then builds Stage, CameraRig and Director. It hides the battle's CanvasLayers, disables `Game.command`, mutes the Music and UI buses, and keeps `Game.running` on. |
| `stage.gd` | Named actors: regiments, buildings, points and groups. It resolves position specs against the live battle, records events (`charge:`, `fired:`, `destroyed:`, `stage<N>:`, `hit_<kind>:<bld>`, `impact_<kind>`, `rout:`) and runs every shot-list action. |
| `camera_rig.gd` | Camera3D with CameraAttributesPractical. Moves: `static`, `path` (Catmull-Rom), `orbit`, `track`, `drift`. Each move takes `ease`, `lag`, `look_lag`, `shake`/`shake_freq` (noise on yaw, pitch and roll), `roll`, `fov`, `dof` (focus pull with HIGH-quality circle bokeh), `min_agl` and `unclamped`. |
| `director.gd` | State machine: BOOT (sync flash), SETUP, PREROLL (2x), then per shot PRE, WAIT (black, fast-forward up to 3x), SETTLE (3 black frames), RECORD. Handles event-synced cuts (`sync`: the in-point is `event - lead`), speed ramps (`speed` keys drive `Engine.time_scale`), timed and sync-relative actions, titles and fades. Captures frames on `frame_post_draw` using worker-thread PNG writes, then writes `cuts.json`. |
| `overlay.gd`, `grade.gdshader` | Screen grade (exposure, lift/gamma/gain, split toning, saturation, contrast, vignette, chromatic aberration, grain, fade, 2.39:1 letterbox, sync flash) and the title cards. Cards use the game fonts and emblems from `ui/style.gd`: Cinzel, UnifrakturMaguntia, Reem Kufi and Amiri, with `cross_jerusalem` and `star8`. |
| `shotlists/trailer.gd` | "The Last Crusade — Holy War 1187". Six sequences: dawn (marsh), field (the two hosts and the clash), dusk (fire arrows), siege (citadel), night (burning fortifications), aftermath (title). |
| `shotlists/test.gd` | `test`: three-shot pipeline test. `siege_dbg`: headless probe of the siege tower and ram (`--headless --seq siege_dbg`, prints `PROBE` lines every 3 s). |

## Shot list format (summary; see the headers of stage.gd and trailer.gd)
A shot list is a script with `sequences() -> {name: seq}`. A seq has `biome`, `seed`, `time`, `weather`, `scale`,
`preroll`, `grade`, `setup: [actions]`, `rules: [{on: event, do...}]` and `shots`. A shot has `name`, `dur`, `pre`,
`wait` (`time` / `near` / `far` / `event` / `docked` / `deployed` / `dead` / `engaged`, with `max`), `ff`, `sync`
(`event` or `cond`, with `lead`, `tail`, `max`), `speed: [[t, scale]...]`, `cam`, `grade`, `actions` (`at` / `at_sync`),
`on`, `title`, `fade_in` and `fade_out`.
Position specs: `Vector3(x, agl, z)`, `{"abs": V}`, or `[anchor, Vector3(right, up, fwd), "abs"?]`. Anchors are
`reg:`, `lead:`, `front:`, `sol:N:K`, `eng:`, `bld:`, `pt:`, `wader:` and `cam`.
Actions:
- Places and props: `point`, `find`, `sunward`, `props`, `citadel`, `building`, `wall`.
- Forces and orders: `reg`, `army`, `move`, `attack`, `attack_bld`, `ai`, `halt`, `stance`, `fire_arrows`, `anim`,
  `kill_share`, `remove`.
- Missiles and buildings: `volley`, `boulder`, `damage`, `ram_hit` (a staged ram blow on a building: damage, sound, shake,
  debris and a `fired:<as>` event), `ignite`, `destroy`.
- Effects and sound: `fire`, `burn`, `clear` (TerrainApi.clear_area: hides trees, reeds and grass in front of a lens),
  `smoke`, `explosion`, `dust`, `debris`, `shake`, `sound`, `timescale`.
- Engines and clock: `engine_fire` (SimApi.engine_fire_now: an engine looses at `where` now), `clock` (TerrainApi.set_time_of_day).
- Debug: `probe` (prints regiment, engine and building state).

## Respect rules (enforced by the shot lists)
Only military fortifications are damaged, burnt or destroyed: walls, towers, gates, keeps, a bowyers' yard and a barracks (the domed signal tower was dropped: it could read as a minaret).
No mosque or church appears in any destruction shot. No Qur'an verses, shahada or names of God appear anywhere. Titles
are realm names and dates only. Both hosts are filmed with the same care.
