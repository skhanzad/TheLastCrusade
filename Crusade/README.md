# The Last Crusade — Holy War 1187

An RTS battle game set in the war between the Kingdom of Jerusalem and the Ayyubid Sultanate.
You start each battle from one castle, gather resources, build, recruit and send armies of
thousands, then take direct control of any soldier and fight in third person: on foot, on
horseback or on a camel.

Early build 0.1.0. The grand-strategy campaign map is not built yet; the menu shows it as "Soon".

## Running it

- **Built game:** run `Release/TheLastCrusade.exe` (keep `TheLastCrusade.pck` next to it).
- **From source:** after `git lfs pull`, open `Crusade/project.godot` in Godot 4.8 and press F5. For Bash, set `GODOT` to the executable path or put `godot` or `godot4` on PATH. Run `Crusade/tools/import.sh` once, then `Crusade/tools/godot.sh`.
- The first battle after an install builds caches for soldier animations and the ground
  textures. Later battles load faster. Caches live in `%APPDATA%/Godot/app_userdata/The Last Crusade/`.

## Battle modes

| Mode | What happens |
|---|---|
| **Conquest** | You get one keep, six workers and your general. Gather food, wood, stone and gold, build farms, barracks, ranges, stables, workshops, towers and walls, raise regiments and siege engines, and destroy the enemy keep. The enemy AI does the same. |
| **Field battle** | Two full armies drawn up about 500 m apart. No economy: pure tactics. A side loses when its army breaks. |
| **Siege** | One side holds a walled town; the other brings trebuchets, mangonels, rams and siege towers. |

New Battle lets you choose the mode, your side, the land (Levant hills, desert, river valley,
coast), map size, difficulty, time of day, army scale (up to about 4,000 soldiers), the map seed
and whether blood and gore are shown.

## Controls

**Command view (RTS)**

| Action | Keys |
|---|---|
| Pan / rotate / zoom | WASD or arrows, Q/E, mouse wheel (zooms toward the cursor); middle-drag orbits |
| Select | Left-click, drag a box, Shift adds, double-click selects that unit type on screen, Ctrl+A all |
| Order | Right-click: move, attack, gather, build, garrison or repair depending on the target |
| Battle line | Right-drag draws the formation line; Shift queues orders |
| Stances | R run, H halt, F fire at will, G guard, L loose formation, Delete twice to disband |
| Groups | Ctrl+0-9 to set, 0-9 to recall |
| Build | Pick a building in the worker panel, wheel or , . to rotate, click to place; drag for walls |
| Camera | Home recentres on your keep, T follows the selection |
| Game | Space or P pause, = / - game speed (½ to ×4), . next idle worker, F1 help, F2 banners, Esc menu |

**Take the field (embodied)**: select a regiment and press **B**.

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
- Useful launch flags (after `--`): `--mode conquest|field|siege`, `--seed N`, `--biome levant|desert|river|coast`,
  `--scale F`, `--autoplay` (AI plays both sides), `--timescale F`, `--bench`, `--quit-after S`,
  `--shot file.png --shot-at S`, `--size 1024|1536|2048`, `--dump-nodes file.json` (resource and building layout).
- Measured on an RTX 4080 SUPER at 1920x1080: about 85 fps with 4,075 soldiers on the field.
