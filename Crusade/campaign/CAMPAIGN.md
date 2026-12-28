# Grand campaign: contract

This is the strategic layer: Mount & Blade II: Bannerlord meets Age of Empires, set in the Levant in 1187.
- **Bannerlord:** you are a lord riding a warband across a 3D map of the Holy Land, in real time with pause, while AI lords campaign around you.
- **Age of Empires:** you begin with **one castle** and grow it. Fiefs produce food, wood, stone and gold, you construct and upgrade buildings, and buildings unlock and refill troops.
- **Battles:** when warbands meet, the battle is a full RTS battle in the existing battle game (`Battle.tscn`), and its result flows back.

## Scenes and modules

`Campaign.tscn` has root `core/campaign/campaign_root.gd`. It builds three modules from fixed paths and falls back to the API base class when one is missing or stubbed (`--stub cmap,csim,cui`):

| key | real module | API base (contract + fallback) | `Game.` |
|---|---|---|---|
| `cmap` | `campaign/map/campaign_map.gd` | `core/api/campaign_map_api.gd` (`CampaignMapApi`, Node3D) | `Game.cmap` |
| `csim` | `campaign/sim/campaign_sim.gd` | `core/api/campaign_sim_api.gd` (`CampaignSimApi`, Node) | `Game.csim` |
| `cui` | `campaign/ui/campaign_ui.gd` | `core/api/campaign_ui_api.gd` (`CampaignUiApi`, CanvasLayer) | `Game.cui` |

Build order:
1. `map.prepare()` (sync: geography and the travel grid, so `geo_to_map`/`is_land`/`find_path` work).
2. The simulation creates the state with `sim.new_campaign(opts)` or loads it with `sim.load_state(path)`, unless one already exists in `Game.campaign`.
3. `await map.build(state)`.
4. `sim.start(state)`.
5. `ui.build(state)`.
6. If `state.user["pending_result"]` exists, `sim.apply_result()` applies it.

`Game.campaign` (`CampaignState`) survives scene changes. Modules must keep **no** gameplay state outside it; caches are fine. The campaign scene is rebuilt after every battle, so `map.build` must be fast the second time: cache heavy data, for example under `user://campaign_cache/`.

Extend a module's API base class, keep every public signature, and add to them freely. The UI talks to the simulation only through `CampaignSimApi` methods and signals and reads `CampaignState`. The map never changes gameplay state; it renders the state each frame and answers queries.

## Data model (`core/campaign/*.gd`; integrator-owned, ask before changing a field)

- `CampaignState`: `day` (float, campaign days since 1 May 1187), `factions`, `settlements`, `lords`, `parties`, `player_lord`, `player_faction`, `encounter`, `last_result`, `log`, `options`, `user`, plus id lookups.
- `CampFaction`: realm, culture (`&"crusader"` or `&"sultanate"`, which select units, buildings and UI theme), `at_war`, `truce_until`, `ruler`, `treasury`.
- `Settlement`: city, castle or village. Has `pos` (map km), `lat/lon`, owner, `buildings {type: level}`, `build_queue`, `stock`, `production`, `garrison`, `militia`, `walls 0..3`, `recruits`, `siege`, `raided_until`.
- `Lord`: noble or the player. Has `renown`, `gold`, `party`, `fiefs`, `traits`, `relation`, `captive_of`.
- `Party`: warband, caravan, bandits or villagers. Has `pos`, `dest`, `path`, `target`, `state`, `troops [{unit, count, wounded, xp}]` (`unit` = a `Defs.UNITS` key of the party's culture), `food`, `morale`, `army`.

Coordinates are map kilometres: `x` east, `y` south. In 3D, `Vector3(x, map.height(p), y)`. Historical sites are placed with `map.geo_to_map(lat, lon)`.

## Encounters and battles (integrator: `core/campaign/bridge.gd`, `CampaignBridge`)

**Encounter** (`state.encounter`) is a Dictionary:
- `id`
- `kind`: `&"field"`, `&"siege"` (assault on a walled fief), or `&"raid"`
- `pos`
- `attackers: [party ids]`, `defenders: [party ids]`
- `settlement`: id or -1
- `player_side`: 0 for attackers, 1 for defenders

The simulation creates an encounter when the player's party meets hostiles, is attacked, or assaults a besieged fief, then emits `encounter_started(enc)` and pauses time while one is pending. AI-only encounters are auto-resolved by the simulation itself.

**The UI** offers the choices and calls `CampaignBridge.choose(enc, mode)`:
- `&"conquest"`: RTS battle. Each side starts from **one castle** with its warband, workers and a war chest, then builds and recruits.
- `&"field"`: pitched battle with the warbands only.
- `&"siege"`: walled town battle, automatic for `kind == &"siege"`.
- `&"auto"`: `sim.auto_resolve(enc)`, then `sim.apply_result()`.
- `&"retreat"`: `sim.retreat(enc)`.

**The bridge** builds the `BattleSetup`:
- Battle faction 0 is always the player's side.
- Troops become regiments using `Defs.regiment_size`.
- Each lord brings his retinue (`DukesLances`/`EmirsAskar`, `KingsRetinue`/`SultansHalqa` for rulers).
- The biome comes from `map.biome_at(pos)`.
- `campaign_ref` = `{encounter, parties, men, mode, town}`.

It autosaves to `user://saves/autosave.json` and starts the battle. When the battle ends or the player leaves (`Game.to_menu`/`Flow.to_menu` while `CampaignBridge.active()`), `CampaignBridge.finish(winner)` collects the **result** and returns to `Campaign.tscn`. The result is a Dictionary:
- `encounter`: encounter id
- `mode`
- `auto`: bool
- `winner`: encounter side, 0 attackers / 1 defenders
- `sides`: `[{troops_left: [{party, unit, count, wounded}], retinue_lost: bool}, ...]`, indexed by encounter side
- `town`: settlement id or -1
- `captured_town`: bool

`troops_left` replaces each party's troops. Survivors are scaled from the battle, about a third of the fallen come back wounded, and men recruited during an RTS battle join the first party of their side.

**`sim.apply_result(res)` must:**
- replace troops;
- destroy empty parties;
- capture or wound lords whose `retinue_lost`, or whose side lost and fled;
- transfer `captured_town`, or lift and continue the siege;
- grant renown and loot;
- clear `state.encounter`;
- emit `encounter_resolved`.

## Dev / test flags

| flag | effect |
|---|---|
| `--campaign` | open the campaign map |
| `--campaign-faction <key>` | choose the player's realm |
| `--campaign-load <path>` | load a saved campaign |
| `--campaign-days N` | headless: simulate N days, print `CAMPAIGN_DAYS`, quit |
| `--campaign-battle conquest\|field\|auto\|retreat` | answer encounters automatically |
| `--campaign-return-after S` | leave a campaign battle after S game seconds |
| `--cshot <abs.png> --cshot-at S` | screenshot after S seconds |

Log lines: `MODULE`, `CAMPAIGN_READY`, `CAMPAIGN_ENCOUNTER`, `CAMPAIGN_RESULT`, `CAMPAIGN_DAYS`.

Examples:

```
tools/godot.sh --headless -- --campaign --campaign-days 120 --campaign-battle auto
tools/godot.sh --headless -- --campaign --campaign-battle conquest --campaign-return-after 40 --campaign-days 6
tools/godot.sh --resolution 1600x900 -- --campaign --cshot D:/.../campaign.png --cshot-at 6
```
