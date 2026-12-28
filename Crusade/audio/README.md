# Audio module (`res://audio/`)

`audio.gd` extends `AudioApi` and is the battle sound manager. Every sound effect is synthesised offline
by the Python DSP generators in `Workflows/Audio/gen/`, which use physically based models and no samples.
The music was generated locally with ACE-Step 1.5. All sources are listed in `Workflows/Audio/LICENSES.md`.

| File | What |
| --- | --- |
| `audio/audio.gd` | Sound manager (buses, voice pool, signal reactions, intensity, beds, music, listener) |
| `audio/banks_data.gd` | Generated copy of `banks.json`, used when the json is absent (exports do not ship `.json` unless the export filter includes it) |
| `assets/audio/banks.json` | Bank manifest: `{bank: {files, volume_db, pitch_var, max_concurrent, min_interval, priority, kind, bus, unit_size, max_distance, loop, positional, layers}}` |
| `assets/audio/sfx/*.wav` | One-shots: 44.1 kHz, 16-bit, mono. Trimmed, DC-blocked, normalised to a per-category BS.1770 max-momentary target, peaks ≤ −1 dBFS |
| `assets/audio/loops/*.ogg` | Seamless loops (Vorbis). Ambience beds are stereo; positional loops are mono |
| `assets/audio/music/*.ogg` | `menu_1`, `peace_1/2`, `tension_1/2`, `battle_1/2`, `victory_1`, `defeat_1`, normalised to −16 LUFS, each 97–172 s. Looping cues have a 4 s crossfaded seam. The victory and defeat stingers (84 s raw) were lengthened by repeating one section at a spectrally matched, onset-aligned splice (`pick_music.extend`) |

## Banks (348 files in 69 banks)
Melee: sword_clash 12, parry 8, sword_hit 8, axe_hit 6, spear_stab 6, blunt_hit 6, shield_block 8.
Archery: arrow_loose 6, arrow_volley 5, arrow_whiz 6, arrow_hit_flesh 10, arrow_hit_shield 6, arrow_hit_ground 6.
Gore: bone_crunch 6, gore_splat 8, decapitate 5, body_fall* 5.
Voices: scream_death 12, scream_pain 12, grunt 8, war_cry_crusader 4 ("Deus vult!"), war_cry_sultanate 4 ("Allahu akbar!"), crowd_panic* 3, crowd_cheer* 3.
Mounts: horse_gallop 5, horse_neigh 5, horse_scream 5, horse_snort* 4, camel_grunt 5, charge_impact 5, trample 5, cavalry_gallop* (loop) 3.
Siege & destruction: trebuchet_release 4, ballista_fire 4, mangonel_release 4, boulder_impact 6, boulder_roll 4, wood_crash 5, stone_crash 5, building_collapse 4, ram_hit 5, gate_break 3, fire_loop (loop) 3, fire_ignite 4, fire_whoosh 4.
Signals: horn_crusader 4, horn_sultanate 4, drums 5, bell 3. UI: ui_click 4, ui_select 4, ui_build 3, ui_train 3, ui_error 3.
Economy: chop_wood 5, mine_stone 5, farm_work 4, build_hammer 6, footsteps_march (loop) 4.
Ambience: ambient_wind 3 (levant, desert, altitude), ambient_birds 3 (levant, river with frogs, desert), ambient_village 3,
ambient_battle 3 layers (far, mid, near), melee_din* 3, water_river 3, vultures 5, sheep_goat* 6, splash* 4, heartbeat* 3 (slow, mid, fast).
Banks marked * are extras that go beyond the ARCHITECTURE list. Other modules may call them.

How the sounds are made: steel uses modal synthesis (free-bar ratios plus dense detuned high modes and scrape resonators). Shields and wood use damped plank modes with a contact pulse. Flesh is pitch-dropping body thumps, resonant wet sweeps and droplets. Voices are formant-shaped additive glottal sources with jitter, shimmer, subharmonic roughness, breath, drift and soft-clip distortion. War cries layer 28–44 phonetically sequenced voices with distance cues and outdoor reverb. Drums use membrane and kettle mode sets, the bell uses bell partials, and horns use brass spectral enrichment with lip scoop, bell cutoff and valley echoes. Fire is a roar bed with Pareto crackles and resonant pops, the river is thousands of Minnaert bubbles, and debris is a granular Poisson rubble stream.

## Signals the module reacts to (with no calls needed)
| Signal | Sound |
| --- | --- |
| `soldier_hit` | blade→sword_hit, chop→axe_hit, blunt→blunt_hit, pierce→spear_stab, arrow/bolt→arrow_hit_flesh, crush→bone_crunch, fire→fire_whoosh, trample→trample. Heavy blows add bone_crunch or gore_splat. Victims cry `scream_pain` (28 %, pitch per soldier, higher for female models) or the attacker grunts |
| `soldier_died` | scream_death (65 %); decapitate when `s.gore & GORE_HEAD` (fx sets it first); crush→bone_crunch+gore; riders→horse_scream/camel_grunt; delayed body_fall |
| `blocked` | shield_block (shielded men) or parry/sword_clash, plus an occasional grunt |
| `missile_fired` | arrows/bolts are grouped per 32 m cell and side over 0.15 s. Five or more make one `arrow_volley`, which gets louder with log(count); fewer play `arrow_loose`. A trajectory passing within 14 m of the listener schedules `arrow_whiz` at the closest point |
| `projectile_impact` | arrows: at most 2 per 16 m cell and surface per 0.12 s. shield→arrow_hit_shield, wood/building→thock, water→splash, stone→bright ground hit. stone/boulder/carcass→boulder_impact, or stone_crash/wood_crash on buildings. fire→fire_ignite |
| `charge_impact` | charge_impact (strength sets the level), trample, horse screams, war cry of the regiment's culture |
| `engine_fired` / `engine_destroyed` | trebuchet_release / mangonel_release / ballista_fire / ram_hit; wood_crash + fire_whoosh |
| `building_damaged` / `_stage_changed` / `_destroyed` | throttled per building (0.3 s): ram_hit on gates, stone_crash or wood_crash by material, chop_wood or mine_stone for melee; stage crashes; building_collapse (+gate_break) |
| `regiment_routing` / `_rallied` | crowd_panic / quiet war cry |
| `message` | error→ui_error, alert/siege→horn of the culture (as a UI sting when it is yours, throttled 10 s), general_dead→horn + drums, info→soft click |
| `battle_started` / `battle_ended` | biome beds, music (field/siege→tension, conquest→peace), horns and drums from each army. Then victory/defeat music, crowd_cheer and the winner's horn |
| `selection_changed`, `building_completed`, `building_placed` | ui_select, ui_build (+church bell for crusader temples), build_hammer |

Other modules already call `play()` for some of these: the sim for engines, ram and charge war cries; rts for fire loops; the avatar for cries and grunts. Spatial de-duplication (`DEDUPE`, by radius and time per bank) drops the second copy of the same event.

## Scale: how 4,000 men become a roar, not 4,000 clips
- **Voice pool**: 64 `AudioStreamPlayer3D` + 8 UI players. A request is culled past the bank's `max_distance` or when its estimated level is below −46 dB. It is dropped when it comes within `min_interval` of the bank's last start or when the bank already has `max_concurrent` voices and none is weaker. Score = priority + boost + 1.5×estimated dB. A new sound steals the weakest voice, and a voice's score falls as it plays out.
- **Intensity**: every hit, death, block, volley and impact adds weight to a global rate and to a focus-weighted local rate (events/s, smoothed over 1.6 s). It also adds to 48 m cells that decay over 2 s.
- **Beds**: the three `ambient_battle` stereo layers crossfade on log intensity: far = any battle on the map, mid = local fighting, near = heavy local fighting when zoomed in. Up to 3 positional `melee_din` hotspots follow the loudest cells, so the roar comes from where the fighting is. Birds fade out as intensity rises, and the altitude wind fades in as the camera climbs.
- Hits beyond about 300 m skip the one-shot logic entirely and feed only the estimator.

## Listener and attenuation (RTS 3 m–600 m)
An own `AudioListener3D` uses the camera orientation. It sits at the camera when close. When the camera is more than 30 m from its ground focus, the listener moves along the view ray so its distance to the focus becomes `30 + 0.12 × (d − 30)`: 34 m at 70 m and 94 m at 600 m. Players use inverse-distance attenuation with the bank's `unit_size` (12 m for hits, 40–80 m for siege, horns and cries) and `max_db` +3. A distance high-shelf (cutoff 16 kHz/(1+d/90)) dulls distant sounds. Panning softens and banks with priority below 70 duck by up to 5 dB at high zoom.
**Embodied** (`Game.avatar.is_active()`): the listener sits halfway between the camera and the body's head. Hits and blocks by or on the avatar get +60 priority and +4 dB. Below 45/30/15 % hp in heavy fighting a heartbeat loop (slow/mid/fast) starts.

## Music
States are `menu peace tension battle victory defeat`. `music(state)` crossfades (4 s, 2.5 s into battle) between two players on the Music bus. Looping states alternate between their tracks at each loop wrap. The automatic driver runs once a second. It goes to **battle** when the global rate is above 6 events/s or 4 or more regiments are engaged. It goes to **tension** when the rate is above 0.7, enemy regiments are within 320 m, a siege event happened in the last 20 s, or any regiment is engaged. Otherwise it plays **peace**. Moving up needs the state wanted for 2 s; moving down steps one level after 25 s. External calls to peace, tension or battle keep the driver on. menu, victory and defeat are sticky until the next call; victory and defeat return to peace 20 s after they end. Battle music ducks by up to 4 dB under heavy local fighting.

## Buses (created at runtime and idempotent)
Master: compressor −12 dB 2.5:1, then a hard limiter at −0.5 dB.
SFX: reverb (wet 0.10) and compressor −14 dB 3:1.
Voice: reverb (wet 0.12) and compressor.
Ambience: gentle compressor.
Music and UI have no effects.
Volumes come from `user://settings.cfg [audio]` (master, music, sfx, ambience, voice, ui as linear 0..1); `reload_settings()` re-reads it. Helpers: `set_master_volume(linear)`, `set_bus_volume(bus, linear)`, `get_bus_volume(bus)`. When `Game.paused`, 3D voices, loops, hotspots and battle beds pause; music, wind and birds keep playing.

## Other world reactions (scanned, cheap)
- **4 Hz**: marching loops for the 4 nearest moving infantry regiments (within 220 m) and 3 cavalry regiments (`cavalry_gallop`, within 450 m). Loops follow `r.center` and their volume follows the regiment's size. Idle cavalry near the camera snort, neigh or grunt (camels). Workers with `anim == Work` near a low camera chop, mine, farm or hammer.
- **1 Hz**: music driver; `Game.terrain.is_water` ring around the focus (up to 180 m), which moves a `water_river` loop. Town life: the `ambient_village` loop sits at the centroid of houses and farms near the focus. Fire loops for burning siege engines, and for buildings the rts module does not already voice (`b.user["rts.fire_snd"]`). Vultures and crows over corpses once a battle has cooled down.

## Tuning knobs
- `banks.json` per bank: `volume_db`, `pitch_var`, `max_concurrent`, `min_interval`, `priority`, `unit_size`, `max_distance`. Edit the registry in `Workflows/Audio/gen/make_banks.py` and re-run it.
- `audio.gd` constants: `VOICES`, `MAX_LOOPS`, `CELL`, `HIT_BANK`, `DEDUPE`, music thresholds in `_drive_music`, bed curves in `_update_beds`, listener compression in `_update_listener`.
- `auto_ui_sounds = false` turns off selection, message and completion stingers if the UI plays its own.

## Testing
```
tools/godot.sh --headless -- --mode field --scale 0.4 --quit-after 30 --audio-debug
tools/godot.sh --headless -- --mode field --scale 1.0 --autoplay --timescale 4 --quit-after 70 --audio-debug
tools/godot.sh --headless -- --mode field --stub terrain,crowd,fx,sim,economy,avatar,command --quit-after 25 --audio-debug
```
`--audio-debug` prints `AUDIO ... started/dropped/culled/dedup/events/voices/loops/local/global/music/cpu` every second, plus an `AUDIO_PROF` per-section breakdown.
Measured: a full-scale field battle (~3,000 men, up to 750 events/s) costs 0.15–0.25 ms per frame, 30–85 µs of it in signal handlers. Bank loading takes about 0.3 s at `start()`.

Regenerate the assets with `python Workflows/Audio/gen/make_banks.py [banks] [--sheet]` (sheets are spectrograms in `Workflows/Audio/raw/sheets/`), `gen_music.py` (needs ComfyUI with ACE-Step 1.5) and `pick_music.py --write`, then `tools/import.sh`.

## Menu music
`Game.audio` exists only inside a battle (Battle.tscn builds it), so `ui/menu.gd` calling `Game.audio.music(&"menu")` does nothing on first launch. The menu or Main can create the manager:
```gdscript
var a: AudioApi = load("res://audio/audio.gd").new(); add_child(a); Game.audio = a; a.start(); a.music(&"menu")
```
`start()` is safe without a battle (it guards every null module).

## Known gaps
- I could not listen to anything. The sounds are checked by metrics and spectrograms only.
- Voices are synthetic. Massed crowds and distant voices are convincing; a close single scream is the weakest asset.
- There is no coast surf bank (the coast uses the river loop near water), no rain or weather, and no day/night bird schedule beyond the start time.
- Footsteps for the embodied soldier and their own mount's hooves are left to the avatar module (`play(&"horse_gallop")`, `loop(&"footsteps_march")`).
