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
- The biome comes from `map.biome_at(pos)`: `levant`, `desert`, `river`, `coast` or `marsh`. Marshes are the Hula swamp, the Kabbara and Na'aman marshes on the coast, the Ghab (Orontes) and the Amuq lake near Antioch. The campaign map's marsh terrain class maps to the `marsh` battle biome. Battles there use real mud: `TerrainApi.ground_speed` / `bake_ground_speed` slow men, horses (harder) and siege engines.
- `campaign_ref` = `{encounter, parties, men, mode, town}`.

It autosaves to `user://saves/autosave.json` and starts the battle. When the battle ends or the player leaves (`Game.to_menu`/`Flow.to_menu` while `CampaignBridge.active()`), `CampaignBridge.finish(winner)` collects the **result** and returns to `Campaign.tscn`. The result is a Dictionary:
- `encounter`: encounter id
- `mode`
- `auto`: bool
- `winner`: encounter side, 0 attackers / 1 defenders
- `sides`: `[{troops_left: [{party, unit, count, wounded}], retinue_lost: bool}, ...]`, indexed by encounter side
- `town`: settlement id or -1
- `captured_town`: bool
- `garrison_left`: `[{unit, count, wounded}]` and `militia_left`: int. These are set when the defending fief's garrison and militia fought; RTS battles report them too. Militia fight as `Spearmen` (crusader) or `Ahdath` (sultanate).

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

## Map additions (`campaign/map/**`, `assets/campaign/**`; owner: campaign map)

**Files.** All helpers are preloaded consts. There are no new `class_name`s, and no `CampaignMapApi` signature changed.

| file | contents |
|---|---|
| `campaign_map.gd` | the module: queries, camera, picking, UI helpers, dev flags |
| `map_data.gd` | loads the baked grids; terrain, biome, speed, travel A*, path cache |
| `terrain_view.gd` | 32 km chunks, 4 shared LOD grids (0.5, 1, 2 and 4 km), GPU-displaced |
| `water_view.gd` | sea plane, a plane per lake at its 1187 level, rivers, roads, tracks |
| `flora_view.gd` | trees, palms, reeds and rocks from `flora.res` (instance data read in the vertex shader) |
| `town_view.gd` | settlements built from the building GLBs, banners, siege camps, raid fires, hearth smoke, marsh mist, strategic icons |
| `party_view.gd` | GPU-skinned mounted parties built from their real troops, banners, rings, optional route ribbon |
| `fig_rig.gd` | bakes a `_far.glb` and its clips into a mesh plus a bone-matrix texture (cached) |
| `sky_view.gd` | sun and moon, sky, clouds, day and night |
| `map_fx.gd` | smoke, fire and mist particles |
| `tools/` | offline builders (below) |

**Geography.** The heights come from NOAA NCEI ETOPO 2022, 15 arc-second (public domain; credited in `Workflows/Generated/LICENSES.md`). They are resampled to a 0.5 km grid of 1457 by 1727 cells.

The historical data is hand-authored in `tools/build_campaign_data.py`:
- 1187 water levels: the Dead Sea at -400 m, Lake Hula, the Lake of Antioch, Lake Homs, and the Manzala and Bardawil lagoons. The Suez isthmus is dry.
- Rivers routed along the real valley floors.
- Fords and bridges, including Jacob's Ford, Sinnabra, Damiya and Jisr al-Shughur.
- Named woods, marshes and the road network.

Shorelines are reshaped offline along a sub-cell signed distance, so lake and sea edges are smooth curves rather than grid steps.

**Beyond the window.** The map does not end in a void.
- **Backdrop.** `terrain_view.build_beyond` draws a backdrop of the real lands around the window: Anatolia, the Jazira, Iraq, Arabia, Sinai and Egypt. It comes from `beyond.res` (2 km ETOPO, 25–42.5 N, 30–45 E) and `beyond_cov.res` (a rainfall proxy, and the Nile, Euphrates and Tigris with their irrigated strips).
- **Seamless edge.** The backdrop uses the terrain shader (`beyond_mesh`) and blends into the window's edge heights and colours. The sea plane continues wherever the backdrop lies below sea level.
- **Window chunks.** The window's own chunks stop exactly at the edge.
- **Camera limit.** The camera keeps its whole view over real backdrop land, within the data rect less 30 km.
- **Strategic zoom.** Zooming out to the parchment map (camera distance 480–700 km and beyond) the limit narrows to the window plus `VIEW_MARGIN` (110 km). Once nearly the whole map is in view, the view eases to the middle.
- **Parchment frame.** At strategic zoom the area outside the window becomes a parchment margin with a graduated neatline:
  - an inner line
  - a band chequered every half degree of latitude or longitude, with saltire corner squares
  - an outer line
  - the paper sheet beyond
- **Zoom range.** `DIST_MAX` is 1500, so the whole framed map fits at full zoom-out.

Rebuild (about 20 s):
```
python -I campaign/map/tools/build_campaign_data.py <etopo tile dir> <raw dir>
python -I campaign/map/tools/build_campaign_data.py --beyond <etopo tile dir> <raw dir>   # backdrop only (1 s)
tools/godot.sh --headless --script res://campaign/map/tools/bake_res.gd -- <raw dir>
tools/godot.sh --headless --script res://campaign/map/tools/bake_meshes.gd   # building meshes
```

**Terrain vocabulary.** `terrain_at` returns `&"sea"` for lakes too, and `&"river"` for fords.

| class | speed_factor |
|---|---|
| road | 1.3 |
| plain | 1.0 |
| coast | 1.0 |
| river ford | 0.85 |
| hills | 0.78 |
| desert | 0.72 |
| forest | 0.7 |
| mountain | 0.45 |
| marsh | 0.4 |
| river | 0.35 |
| sea and lake | 0 |

`biome_at` checks these rules in order:
1. `&"marsh"`: the cell is marsh, or the marsh cover is above 0.45.
2. `&"coast"`: within 3 km of the sea.
3. `&"river"`: within 2 km of a river, ford or lake.
4. `&"desert"`: desert class, or dry with little vegetation.
5. `&"levant"`: everything else.

**Marshes (1187).**
- The Hula swamp, around a 66 m lake.
- The Ghab, along the Orontes.
- The Amuq, by the Lake of Antioch.
- Kabbara and the Na'aman on the coast.
- Bahrat al-Utaybah and the Matkh.
- The reed beds of Lake Manzala and the Pelusium marsh.
- Thickets and oxbows of the Jordan zor between Beisan and Jericho.

The marshes are marsh class: speed 0.4, battle biome `&"marsh"`. Rendering:
- dark reed and papyrus beds
- meandering channels and still, dark pools (no mirror glare)
- mud margins, drowned trees and reeds
- reed edges with km-scale bays, and a wet-meadow fringe a few km wide; fields fade in beyond it, field by field
- calm, dark marsh lakes (Hula, Antioch, Utaybah), with:
  - catspaw ripples
  - a sky sheen that grows at grazing angles, and mirrored clouds
  - reed and papyrus fringes and islets, with dark water rims
  - floating weed
  - flooded margins that end on an organic contour, without surf
- flat mist sheets at dawn and dusk only (none by day)

**Travel graph and `find_path`.**
- **Grid.** Travel uses a 2 km coarse grid (364 by 432) with `AStarGrid2D`. It moves diagonally only past open corners. Each cell costs the median speed of its 16 fine cells, roads cost 1.0, and rivers cost 4.0 except at fords and bridges.
- **Blocked cells.** Cells that are more than half water or more than 45% marsh are blocked unless a road crosses them. The road skirts the Hula on the west, and Jacob's Ford lies south of it.
- **Mainland.** `reach.res` marks the mainland, which is the largest connected set of open cells. Cyprus and enclaves are excluded from it.
- **Snapping.** Both ends snap to the nearest open mainland cell.
- **Result.** The path is a progressing polyline that starts at `a` and ends at `b`, with points closer than 50 m merged. It is empty only when `a` and `b` are within 50 m of each other.
- **Caching.** Results are cached by coarse cell pair. Each settlement also has a short runtime track, an approach road; these are cached in `user://campaign_cache/tracks_<sig>_<data sig>.json`.
- **Reachability.** All 169 other settlements can be reached from Jerusalem. The farthest snaps are al-Amq (6.4 km) and Bourzey (3.8 km).
- **Timing.**
  - Over 300 uncached random settlement pairs: 0.86 ms on average, 6.2 ms at most.
  - Over a 365-day autoplay (28,047 calls): 0.063 ms on average, 5.5 ms at most, with 0 partial and 0 failed paths.

**Extra public methods on `campaign_map.gd`.** Call them through `Game.cmap`, after checking with `has_method` against the fallback.

| method | purpose |
|---|---|
| `hour() -> float` | displayed hour; campaign day 0.0 is 06:00 |
| `is_night() -> bool` | true before 05:12 and after 19:12 |
| `ground_y(p) -> float` | world Y of the rendered ground at map position `p` |
| `set_hover(kind, id)` | highlight ring under the mouse; `&""` or -1 clears it |
| `set_selected(kind, id)` | selection ring |
| `set_route_preview(on)` | 3D route ribbon for the player's party; off by default because the UI overlay draws the route |
| `label_anchor(kind, id) -> Vector3` | world point for a nameplate; `Vector3.INF` if unknown |
| `party_shown(id) -> bool` | whether the party is drawn this frame (fog of war, inside a settlement) |
| `camera_distance() -> float` | camera distance to its target, in km |
| `line_clear(a, b) -> bool` | true when the straight segment crosses no sea, lake or marsh (checked every 250 m); use it to decide whether direct steering near a goal is safe |

**Visuals vs UI.** The map draws only geometry:
- settlements, banners, siege camps (tents by culture, plus engines), raid fires and smoke
- parties with banners
- hover, selection and destination rings

It draws no 3D text labels or plates. Nameplates, tooltips and the route line belong to the UI. Fog of war hides a party whose `Party.visible` is false.

**Performance.** Measured at 1920x1080 on an RTX 4080 SUPER. The first two frame-rate rows were measured with the GPU shared with another busy process; the last three with the GPU free (after the backdrop was added).

| measurement | result |
|---|---|
| `prepare` | 70–90 ms |
| `build`, first run (rigs baked into `user://campaign_cache/fig_*_v2.res`) | 1.5 s |
| `build`, cached | 0.27–0.4 s |
| frame rate, 63 parties, camera 35 km up | 87–105 fps |
| frame rate, 213 parties all in view (`--cmap-stress 150`) | 71–75 fps, 13.5 M primitives, map CPU 5 ms |
| frame rate, GPU free, 213 parties in view, backdrop on | 152–167 fps |
| frame rate, GPU free, strategic zoom (1500 km) | 368–405 fps, 33 draw calls |

Figure shadows switch off beyond 30 km of camera distance.

**Dev flags.**

| flag | effect |
|---|---|
| `--cmap-cam lat,lon,height_km[,yaw_deg]` | place the camera |
| `--cmap-hour H` | freeze the time of day |
| `--cmap-follow` | follow the player's party |
| `--cmap-party N` | follow the Nth lord party in the field |
| `--cmap-noparch` | no parchment fade at strategic zoom |
| `--cmap-fxtest` | visual only: a siege camp at the nearest city and a fire at the nearest village |
| `--cmap-bench` | print `CMAP_BENCH` (fps, map CPU, draw calls, path timings) every 2 s; vsync off |
| `--cmap-stress N` | with the bench: N extra visual-only parties in view (never in `CampaignState`) |
| `--cmap-pathbench` | time 300 uncached `find_path` calls, print `CMAP_PATHBENCH` and `CMAP_REACH`, continue |

Log lines:
- `CMAP data`
- `CMAP build` (with per-part ms)
- `CMAP parties: N rigs`
- `CMAP_BENCH`
- `CMAP_PATHBENCH`
- `CMAP_REACH`
- `CMAP_STRESS`
- `CMAP_PATHSTATS`: printed on exit with `--campaign-days` or `--cmap-bench`; it gives the number of paths, average and maximum ms, and partial and failed counts.

## Sim additions (`campaign/sim/**`, `campaign/data/**`; owner: campaign simulation)

**Files.** All helpers are preloaded consts. There are no new `class_name`s.

| file | contents |
|---|---|
| `campaign_sim.gd` | the module: time, movement, contacts, public API |
| `sim_world.gd` | builds a new campaign from `data/world_1187.gd` |
| `sim_economy.gd` | production, taxes, upkeep, buildings, recruitment, markets, stewards |
| `sim_ai.gd` | lords, armies, caravans, bandits, diplomacy, events, reinforcements, reports |
| `sim_battle.gd` | encounters, auto-resolve, `apply_result`, sieges, raids |
| `sim_save.gd` | JSON save and load |
| `data/world_1187.gd` | realms, lords, fiefs, villages, events, contingents |
| `data/fief_rules.gd` | buildings, troops, prices, rates |

**Content on 1 May 1187.**
- **Realms:** the Kingdom of Jerusalem, the County of Tripoli and the Principality of Antioch (allied), the Ayyubid Sultanate, and the Nizari Isma'ilis (minor, usually neutral).
- **Lords:** 54 named lords with traits `valor`, `honor`, `mercy` and `calculating`.
- **Land:** 61 fiefs (22 cities, 39 castles) with 109 villages, and 10 bandit zones (Bedouin raiders, brigands).
- **Events:** Gökböri's raid on 1 May, the Sultan's muster at Ashtara, King Guy's muster at Saffuriya, and Conrad of Montferrat landing at Tyre in July. Realms that lose ground receive contingents from abroad (`REINFORCEMENTS`).
- **The player** starts as a lesser lord with one castle, its villages and about 50 men. With `opts.start = &"ruler"` the player plays the realm's ruler instead. Starting castles: Saffuriya (Jerusalem), Arqa (Tripoli), Bourzey (Antioch), Ajloun (Ayyubids).

**Extra signals:**
- `battle_started(b)`: an AI battle began. It is also listed in `state.user["battles"]`.
- `siege_started(s)`
- `fief_captured(s, by_faction)`

**Extra methods** on `Game.csim`:

| method | what |
|---|---|
| `besiege(p, s)` | ride to a fief and besiege it. Calling it again on the fief you already besiege orders the assault. |
| `assault(p, s) -> bool` | storm a fief you are besieging. The player gets an encounter of kind `&"siege"`. |
| `join_army(p, leader) -> bool`, `leave_army(p)` | follow a marshal's army. A marshal's summons to the player are stored in `state.user["summons"]`. |
| `follow(p, target)` | shadow a party outside an army: 1.5 km behind a friend, 3 km behind a foe, with no battle unless it turns on you. Ends when the target enters a settlement. |
| `buy_food(p, s, days) -> float` | buy food at a town or village the party is in or beside (within 3 km). Returns the days of food bought. The party pays the market price to the place's lord; food from your own fief is free. Refused when hostile, besieged, raided, out of stock or out of gold. |
| `ransom_prisoners(p, s) -> float` | sell the party's prisoners at a friendly city or castle. Returns the gold received. AI lords (and autoplay) sell automatically on entering their own fiefs; the player chooses. |
| `dismiss(p, unit, n) -> int` | send men home. Returns how many left. |
| `cancel_build(s, index) -> bool` | remove a queued project, refunding 75% |
| `to_garrison(s, p, unit, n)`, `from_garrison(s, p, unit, n)` | move men between a warband and a fief it is in or beside |
| `upgrade_options(p)` | `[{from, to, name, ready, cost: {gold}, xp_need}]` |
| `upgrade(p, from, to, n) -> bool` | promote veterans; costs xp and gold |
| `fief_income(s)` | per day: `{gold, taxes, garrison_upkeep, food, wood, stone, coffers, lines}` |
| `market_prices(s)` | `{res: {buy, sell}}` for `&"food"`, `&"wood"`, `&"stone"` |
| `trade(s, res, amount) -> float` | buy (`amount > 0`) or sell (`amount < 0`) for your fief's store. Returns the gold paid (negative = earned), or 0 if refused. |
| `set_fief_auto(s, on)` | let the AI steward run a player fief (garrison and construction) |
| `declare_war(a, b)`, `make_peace(a, b)` | diplomacy by faction id; these emit the API signals |
| `party_limit(l)`, `clan_tier(l)`, `party_speed(p)`, `unit_tier(u)` | Bannerlord-style limits. The clan tier comes from renown (thresholds 0/50/150/350/700/1200/2000). The party limit is 60 + 40·tier, plus 60 per city, 20 per castle and 200 for a ruler. |

**Return formats of the API methods:**
- `buildings_for(s)` returns `[{type, name, current_name, level, max_level, cost {gold, wood, stone}, days, desc, effect, ok, reason, queued, progress}]`.
  - Buildings: keep (the fief's "age", 3 tiers), walls 0..3, towers, barracks, archery range, stables (camel corps for the Sultanate), siege workshop, market, granary, farms, lumber camp, quarry, mine, temple (church to cathedral, or mosque to madrasa), hospital, militia ground.
  - Names follow the fief's culture.
- `recruit_options(s)` returns `[{unit, name, tier, count, cost {gold, food} per man, upkeep, ok, reason}]`. Pools refill daily from the fief's buildings, villages and prosperity.
- `income_of(l)` returns `{&"gold", &"taxes", &"upkeep", &"garrison", &"stipend", &"food", &"wood", &"stone", &"party_food", "lines"}`. `&"gold"` is the net per day and `&"party_food"` is days left.
- `auto_resolve(enc)` also returns `garrison_left`, `militia_left` and `terrain`. In a marsh, cavalry fights at ×0.5, archers at ×1.15 and defenders at ×1.1.

**State kept in `user` dictionaries.** All of it is JSON-safe and saved with the state.
- `state.user`: `battles` (running AI battles), `stats`, `summons`, `events_done`, `reinf_used`, `rng_state`, `rng_seed`.
- `Party.user`: `think`, `goal`, `do`, `resume`, `calm`, `rest_until`, `raid_end`.
- `Settlement.user`:
  - `spec`: village goods (food, wood, stone, gold or fish)
  - `marsh`
  - `people`: the culture of the inhabitants. A conquered people of another faith pays less, sends half the recruits, and can rise against a thin garrison.
  - `captured_day`, `hungry`, `auto`
- `CampFaction.user`: `allies`, `war_since`, `weary`, `army`, `revenue` (daily income from beyond the map), `levy` (party-size and recruit multiplier), `minor`.
- Extra party states: `&"captive"` (the player held for ransom) and `&"retreat"`.
- Extra party target key: `follow`.
- Extra encounter keys: `join` (the player may join an AI battle), `end`, `day`.

**Rules in brief.**
- **Time:** `DAY_SECONDS` 8, speeds 0/1/3/6. Time pauses while an encounter or battle is pending.
- **Movement:**
  - Infantry warbands travel 27 km/day and all-mounted warbands 38 km/day. Armies move at the speed of their slowest member.
  - Routes come from `map.find_path`, scaled by `map.speed_factor`.
  - In a marsh, mounted warbands lose their speed advantage.
  - **Marsh fever:** lords camped or besieging beside a marsh for two days or more lose a few men a day, and the player is told.
- **Economy:**
  - Villages yield food plus a speciality. The Hula and the coastal marshes yield fish, reeds and mats. Villager parties carry the surplus to their fief.
  - Fiefs pay taxes to their lord, and the realm keeps 10%.
  - Wages depend on troop tier, and garrisons cost half. Unpaid men desert.
  - Landless lords draw a money-fief (Franks) or an iqta' (Ayyubids) from the treasury. Rich vassals pay aid to it.
  - A full treasury hires mercenaries for lords at war.
- **AI:**
  - Lords think about twice a day. They recruit, patrol, raid, hunt, relieve, besiege, flee, rest and resupply.
  - Marshals gather armies, caravans trade between cities, and bandits respawn in their zones. Captured lords are ransomed.
  - Truces and wars follow war-weariness. The Jerusalem–Ayyubid war is the backbone and cannot end in the first 120 days.
- **Sieges:**
  - Engines are built over days, faster with a siege workshop, and they batter the walls.
  - A garrison starves when its store runs out.
  - The AI weighs a siege by the defence it expects once the walls are battered, and assaults when its engines match the walls.
  - A captured fief keeps a garrison taken from the captors.

**Extra dev flags:**

| flag | effect |
|---|---|
| `--campaign-test siege\|field\|raid\|join\|api` | stage a player encounter (or exercise the player calls) on the first tick |
| `--campaign-autoplay` | the AI also drives the player's warband; always on with `--campaign-days` |
| `--csim-verbose` | print every sim message |
| `--csim-stress N` | spawn N extra bandit parties to measure performance |
| `--csim-save <name>` | save to `user://saves/<name>.json` when the campaign closes |
| `--csim-units` | print each troop type's auto-resolve power, cost and upkeep |
| `--seed N` | campaign seed |

**Headless log lines:**
- `CSIM start`
- `CSIM [date] <message>`: important events
- `CSIM encounter ...`: player encounters
- `CSIM month ...` with `fiefs`, `men`, `field` and `treasury` lines
- At the end, `CSIM year ...` with totals, the top lords, the capture log and the player line, then `CSIM perf` (tick cost).
