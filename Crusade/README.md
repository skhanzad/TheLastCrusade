# The Last Crusade — Holy War 1187

An RTS battle game set in the war between the Kingdom of Jerusalem and the Ayyubid Sultanate.
You start each battle from one castle, gather resources, build, recruit and send armies of
thousands, then take direct control of any soldier and fight in third person: on foot, on
horseback or on a camel.

Around the battles runs the **Grand Campaign**: a 3D map of the Levant in 1187, built from real
elevation data. Your lord's warband rides between cities, castles and villages. You grow your
castle with buildings and recruits and fight in the wars of five realms. Every encounter can be
fought as a real-time battle.

Early build 0.1.0.

## Running it

- **Built game:** run `Release/TheLastCrusade.exe` (keep `TheLastCrusade.pck` next to it).
- **From source:** after `git lfs pull`, open `Crusade/project.godot` in Godot 4.8 and press F5. For Bash, set `GODOT` to the executable path or put `godot` or `godot4` on PATH. Run `Crusade/tools/import.sh` once, then `Crusade/tools/godot.sh`.
- The first battle after an install builds caches for soldier animations and the ground
  textures. Later battles load faster. Caches live in `%APPDATA%/Godot/app_userdata/The Last Crusade/`.

## Grand Campaign

Main menu → **Grand Campaign** → New Campaign: choose your realm and your name. You can also
start as the realm's ruler.
- **Your castle (the Age of Empires half):** villages produce food, wood, stone and gold. You put
  up buildings that unlock better troops (keep levels as "ages", walls, barracks, archery range,
  stables, siege workshop, market, church or mosque, hospital and more) and recruit from the
  local pool.
- **Your warband (the Bannerlord half):**
  - Left-click a place or a party to travel, enter or attack; right-click for more orders.
  - Space pauses; time runs at 1×, 3× or 6×.
  - P opens the party, F your fiefs, K the realms, L the lords, F5 saves, Esc opens the menu.
- **The world:** 54 historical and generated lords raise armies, besiege, raid, ransom
  prisoners and make war and truce. Marshes (Hula, Ghab, Amuq, the coastal fens) slow armies,
  blunt cavalry and breed fever.
- **Encounters:**
  - Fight from your camp: a Conquest battle, with your warband plus a war chest.
  - Pitched battle: a Field battle.
  - Storm the walls: a Siege battle.
  - Send in your captains: resolved automatically.
  - Retreat.
  After the battle its survivors, captured lords and captured towns carry back to the
  campaign map.
- Saves go to `user://saves/`, with an autosave before every battle.

## Battle modes

| Mode | What happens |
|---|---|
| **Conquest** | You get one keep, six workers and your general. Gather food, wood, stone and gold, build farms, barracks, ranges, stables, workshops, towers and walls, raise regiments and siege engines, and destroy the enemy keep. The enemy AI does the same. |
| **Field battle** | Two full armies drawn up about 500 m apart. No economy: pure tactics. A side loses when its army breaks. |
| **Siege** | One side holds a walled town; the other brings trebuchets, mangonels, rams and siege towers. |

New Battle lets you choose:
- the mode and your side;
- the land: Levant hills, desert, river valley, coast or marshes;
- map size, difficulty, time of day and weather;
- army scale (up to about 4,000 soldiers);
- the map seed, and whether blood and gore are shown.

In marshes, mud and standing water slow men, tire them faster, and bog down horses and siege
engines even more.

**Armies.** 49 unit types across both sides, each rated heavy, medium or light: foot soldiers,
knights and horsemen, camel riders, archers, crossbowmen, horse archers and siege crews. Each has
its own armour, speed, morale, stamina and charge. Press F2 for the unit roster with every type's
stats.

**Fire.** Fire arrows (Ctrl+F) and mangonel fire pots set dry grass, brush, reeds and wooden roofs
alight. Fire spreads with the wind and the fuel: fast through dry grass, slowly in towns, not at all
across water, roads or burnt ground. Men caught in it are hurt and step out of it; standing in the
flames kills.

**Destruction.** Walls, towers, gates and buildings break apart into stone and timber, crumble
and collapse in dust, leaving rubble that slows the men climbing over it. Gates are broken by
rams; siege towers dock against the walls.

## Controls

**Command view (RTS)**

| Action | Keys |
|---|---|
| Pan / rotate | WASD, arrows or screen edge (hold Shift for faster), Q/E; middle-drag orbits and tilts |
| Zoom | Mouse wheel, toward the cursor (also over the HUD and minimap); trackpad pinch works too |
| Camera | Home flies to your keep or army, T follows the selection, O cinematic orbit |
| Select | Left-click or drag a box; Shift adds, Ctrl removes; Alt+click selects all of that type on screen; Ctrl+A the whole army |
| Groups | Ctrl+1-9 to set, 1-9 to recall (twice to fly there) |
| Order | Right-click: move, attack, gather, build, garrison or repair depending on the target; double right-click runs |
| Battle line | Right-drag sets width and facing; turn the wheel while dragging to cycle layouts (in order, wings, screen, two lines) |
| Direction of attack | Alt+right-drag on an enemy draws the arrow your men attack along (flank or rear charges) |
| Path / attack-move | Ctrl+right-drag marches along a drawn path; Ctrl+right-click attack-moves |
| Queue | Shift+any order (shown as numbered pennants) |
| Command wheel | Hold Tab, point, release |
| Formations | Z line, X column, V wedge, L loose order |
| Missiles | F hold fire / fire at will; Ctrl+F looses fire arrows (limited volleys; dry grass and brush catch and spread) |
| Stances | K stance, G guard, R run/walk, H halt, Delete twice to disband |
| Build | Pick a building in the worker panel, wheel or , . to rotate, click to place (Shift keeps placing); drag for walls. Buildings rise in stages as workers build them |
| Game | Space or P pause, - / = game speed, . next idle worker, F1 field manual, F2 unit roster, F3 floating banners, Esc menu |

The camera, zoom speed, zoom toward cursor and invert zoom are in Settings → Camera.

**Take the field (embodied)**: double-click any soldier to become him, or select a regiment and press **B**.

| Action | Keys |
|---|---|
| Move | WASD (mounted: W/S change gait, A/D steer), Shift sprint, Space jump |
| Fight | Left mouse attacks (swing direction follows the mouse); right mouse blocks |
| Bows | Right mouse aims, left mouse draws and releases |
| Your men | 1 follow me, 2 hold here, 3 charge, 4 form line |
| Other | Tab next soldier in the regiment, X switch weapon, V shoulder swap, wheel camera distance |
| Leave | B or Esc returns to the command view |

## Settings

Audio volumes, graphics quality, gore, camera and key options are saved in `user://settings.cfg`.

## For developers

- `ARCHITECTURE.md` describes the modules, contracts and signals.
- `bash tools/integration.sh` runs all three battle modes headless and reports script errors and
  performance; `bash tools/integration.sh quick` skips the windowed screenshots.
- Useful launch flags (after `--`): `--mode conquest|field|siege`, `--seed N`, `--biome levant|desert|river|coast|marsh`, `--side crusader|sultanate`,
  `--scale F`, `--autoplay` (AI plays both sides), `--timescale F`, `--bench`, `--quit-after S`,
  `--shot file.png --shot-at S`, `--size 1024|1536|2048`, `--dump-nodes file.json` (resource and building layout).
- Campaign flags:
  - `--campaign` starts on the campaign map; add `--campaign-faction jerusalem|ayyubids|tripoli|antioch` to choose the realm.
  - `--campaign-days N` runs headless for N days. `--campaign-battle conquest|field|siege|auto|retreat` answers encounters automatically, and `--campaign-return-after S` leaves a battle after S seconds.
  - `--campaign-test siege|field|join|api` stages an encounter.
  - `--cshot file.png --cshot-at S` takes a screenshot.
  - `--csim-stuck` logs parties that make no headway.
  - `--cbench` prints campaign timings, including the UI refresh each day.
- Test and debug flags for the battle systems:
  - `--ui-test controls|zoom|rings|orders` runs the scripted controls tests; `--avatar-test` the embodied-combat tests.
  - `--test-fire`, `--test-blaze N`, `--test-collapse TYPE` and `--fxdebug` exercise fire and destruction; `--test-engine` the siege engines.
  - `--dbg-ram` traces rams approaching a gate; `--hitch` reports frame spikes; `--no-prewarm` skips the shader pre-warm.
  - `cinema/README.md` covers the trailer tool; the 2-minute trailer renders to `Release/Trailer/`.
  - `campaign/CAMPAIGN.md` is the campaign contract and lists the map, sim and UI flags.
- Measured on an RTX 4080 SUPER at 1920x1080: about 85 fps with 4,075 soldiers on the field.
