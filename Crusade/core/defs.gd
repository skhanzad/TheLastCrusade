extends Node
## Static game data: cultures, models, units, buildings, props. Autoload "Defs".
## Every module reads stats from here; balance lives here only.
## Owned by the integrator. Agents may ADD keys inside entries they need (document
## them in your report) but must not rename or remove existing ones.

const UNIT_DIR := "res://assets/units/"
const ANIMAL_DIR := "res://assets/animals/"
const BUILDING_DIR := "res://assets/buildings/"
const PROP_DIR := "res://assets/props/"

## Clip names every human GLB in assets/units provides (after the animation pass).
## One-shot clips (*) hold their last frame.
const HUMAN_CLIPS := [&"Idle", &"Walk", &"Run", &"Attack1", &"Attack2", &"Block", &"Hit",
	&"Death1", &"Death2", &"Shoot", &"Ride", &"RideAttack", &"RideShoot", &"Work",
	&"Cheer", &"Brace", &"Push", &"Guard", &"Attack3", &"Thrust"]
const ONE_SHOT_CLIPS := [&"Attack1", &"Attack2", &"Block", &"Hit", &"Death1", &"Death2",
	&"Shoot", &"RideAttack", &"RideShoot", &"Attack3", &"Thrust"]
## Melee strike clips on foot (Attack1 forehand cut, Attack2 backhand, Attack3 overhead, Thrust).
const STRIKE_CLIPS := [&"Attack1", &"Attack2", &"Attack3", &"Thrust"]
const DEATH_CLIPS := [&"Death1", &"Death2"]
## Mount rigs (Destrier, Courser, Camel). Herd animals provide Idle, Walk, Graze.
const MOUNT_CLIPS := [&"Idle", &"Walk", &"Trot", &"Gallop", &"Death", &"Rear"]

const RESOURCES := [&"food", &"wood", &"stone", &"gold"]
const RESOURCE_NAMES := {&"food": "Food", &"wood": "Wood", &"stone": "Stone", &"gold": "Gold"}

const CULTURES := {
	&"crusader": {
		"name": "Kingdom of Jerusalem", "short": "Crusaders", "adjective": "Frankish",
		"color": Color(0.70, 0.09, 0.11), "trim": Color(0.93, 0.89, 0.80),
		"keep": &"RoyalKeep", "worker": &"Peasant", "general": &"KingsRetinue",
		"wall": &"KingdomWall", "tower": &"KingdomTower", "gate": &"KingdomGate",
		"ruin": &"KingdomRuin", "stairs": &"KingdomStairs", "crew_model": &"Spearman",
		"banner_model": &"StandardBearer", "war_cry": "Deus vult!",
	},
	&"sultanate": {
		"name": "Ayyubid Sultanate", "short": "Sultanate", "adjective": "Ayyubid",
		"color": Color(0.08, 0.42, 0.26), "trim": Color(0.86, 0.70, 0.30),
		"keep": &"EmirsFort", "worker": &"Fellah", "general": &"SultansHalqa",
		"wall": &"SultanateWall", "tower": &"SultanateTower", "gate": &"SultanateGate",
		"ruin": &"SultanateRuin", "stairs": &"SultanateStairs", "crew_model": &"Spearguard",
		"banner_model": &"AlamBearer", "war_cry": "Allahu akbar!",
	},
}

## Human body models (assets/units/<key>.glb). All share the 23-joint rig.
const MODELS := {
	&"Knight": {"culture": &"crusader", "height": 1.84}, &"Spearman": {"culture": &"crusader", "height": 1.80},
	&"Axeman": {"culture": &"crusader", "height": 1.85}, &"Archer": {"culture": &"crusader", "height": 1.80},
	&"StandardBearer": {"culture": &"crusader", "height": 1.82}, &"King": {"culture": &"crusader", "height": 1.85},
	&"Duke": {"culture": &"crusader", "height": 1.83}, &"Baron": {"culture": &"crusader", "height": 1.80},
	&"Bishop": {"culture": &"crusader", "height": 1.80}, &"Monk": {"culture": &"crusader", "height": 1.76},
	&"Farmer": {"culture": &"crusader", "height": 1.76}, &"Villager": {"culture": &"crusader", "height": 1.65, "female": true},
	&"Faris": {"culture": &"sultanate", "height": 1.82}, &"Spearguard": {"culture": &"sultanate", "height": 1.80},
	&"AxeGuard": {"culture": &"sultanate", "height": 1.84}, &"Bowman": {"culture": &"sultanate", "height": 1.78},
	&"AlamBearer": {"culture": &"sultanate", "height": 1.82}, &"Sultan": {"culture": &"sultanate", "height": 1.82},
	&"Emir": {"culture": &"sultanate", "height": 1.82}, &"Wali": {"culture": &"sultanate", "height": 1.78},
	&"Qadi": {"culture": &"sultanate", "height": 1.78}, &"Scribe": {"culture": &"sultanate", "height": 1.74},
	&"Grower": {"culture": &"sultanate", "height": 1.75}, &"Weaver": {"culture": &"sultanate", "height": 1.64, "female": true},
}

## Rideable animals. seat = saddle height (rider pelvis) above ground, metres.
const MOUNTS := {
	&"Destrier": {"seat": 1.69, "walk": 1.7, "trot": 4.0, "gallop": 10.0, "mass": 650.0, "hp": 120.0, "radius": 0.9},
	&"Courser": {"seat": 1.65, "walk": 1.8, "trot": 4.5, "gallop": 12.0, "mass": 480.0, "hp": 95.0, "radius": 0.85},
	&"Camel": {"seat": 2.05, "walk": 1.6, "trot": 4.2, "gallop": 10.5, "mass": 550.0, "hp": 130.0, "radius": 0.95, "horse_fear": true},
}
const HERD_ANIMALS := [&"Sheep", &"Goat", &"Ox"]

## ---------------------------------------------------------------------------
## UNITS. Regiments are trained whole: cost/time are per regiment, size = men.
## role: worker infantry ranged cavalry siege support hero
## missile: {range m, damage, reload s, ammo, arc (true = lobbed)}
## ---------------------------------------------------------------------------
const UNITS := {
	# ---------------------------- Crusaders --------------------------------
	&"Peasant": {"culture": &"crusader", "name": "Peasant", "role": &"worker", "model": &"Farmer",
		"alt_models": [&"Villager"], "size": 1, "hp": 40.0, "armor": 0.0, "attack": 3.0, "defense": 2.0,
		"speed": 1.5, "run": 3.3, "cost": {&"food": 50.0}, "time": 10.0, "from": [&"RoyalKeep"],
		"desc": "Gathers food, wood, stone and gold, and raises buildings."},
	&"Spearmen": {"culture": &"crusader", "name": "Sergeant Spearmen", "role": &"infantry", "model": &"Spearman",
		"leader_model": &"StandardBearer", "size": 40, "files": 10, "hp": 60.0, "armor": 4.0, "attack": 6.0,
		"defense": 9.0, "charge": 3.0, "bonus_cav": 14.0, "speed": 1.35, "run": 3.3, "morale": 0.9,
		"cost": {&"food": 200.0, &"wood": 120.0}, "time": 35.0, "from": [&"PikeBarracks"],
		"desc": "Cheap, steady spear wall. Brace against cavalry."},
	&"MenAtArms": {"culture": &"crusader", "name": "Men-at-Arms", "role": &"infantry", "model": &"Knight",
		"leader_model": &"StandardBearer", "size": 32, "files": 8, "hp": 85.0, "armor": 7.0, "attack": 10.0,
		"defense": 11.0, "charge": 6.0, "shield": 0.55, "speed": 1.3, "run": 3.2, "morale": 1.1,
		"cost": {&"food": 250.0, &"gold": 120.0}, "time": 45.0, "from": [&"PikeBarracks"],
		"desc": "Mailed swordsmen with heater shields. Hold the line, shrug off arrows."},
	&"Axemen": {"culture": &"crusader", "name": "Dane-Axe Men", "role": &"infantry", "model": &"Axeman",
		"leader_model": &"StandardBearer", "size": 30, "files": 10, "hp": 75.0, "armor": 4.0, "attack": 14.0,
		"defense": 5.0, "charge": 9.0, "pierce": true, "speed": 1.35, "run": 3.4, "morale": 1.0,
		"cost": {&"food": 220.0, &"wood": 80.0, &"gold": 60.0}, "time": 40.0, "from": [&"AxeSmithy"],
		"desc": "Two-handed axes split mail and shields. Shock infantry."},
	&"Archers": {"culture": &"crusader", "name": "Frankish Archers", "role": &"ranged", "model": &"Archer",
		"size": 30, "files": 15, "hp": 45.0, "armor": 1.0, "attack": 4.0, "defense": 3.0,
		"speed": 1.4, "run": 3.5, "morale": 0.8,
		"missile": {"range": 140.0, "damage": 9.0, "reload": 4.2, "ammo": 30, "arc": true},
		"cost": {&"food": 150.0, &"wood": 180.0}, "time": 35.0, "from": [&"FletchersRange"],
		"desc": "Volleys of arrows. Use fire arrows against buildings and engines."},
	&"Knights": {"culture": &"crusader", "name": "Templar Knights", "role": &"cavalry", "model": &"Knight",
		"mount": &"Destrier", "size": 16, "files": 8, "spacing": 2.6, "hp": 130.0, "armor": 8.0,
		"attack": 12.0, "defense": 9.0, "charge": 32.0, "shield": 0.5, "speed": 2.0, "run": 9.5,
		"mass": 700.0, "morale": 1.3, "cost": {&"food": 300.0, &"gold": 300.0}, "time": 60.0,
		"from": [&"ChapterHouse"], "desc": "The hammer of the crusade. Devastating charge."},
	&"Sergeants": {"culture": &"crusader", "name": "Mounted Sergeants", "role": &"cavalry", "model": &"Spearman",
		"mount": &"Courser", "size": 20, "files": 10, "spacing": 2.4, "hp": 90.0, "armor": 4.0, "attack": 8.0,
		"defense": 7.0, "charge": 22.0, "bonus_cav": 6.0, "speed": 2.2, "run": 11.0, "mass": 560.0,
		"morale": 1.0, "cost": {&"food": 250.0, &"gold": 150.0}, "time": 45.0, "from": [&"ChapterHouse"],
		"desc": "Fast lance cavalry. Chase down archers and horse archers."},
	&"DukesLances": {"culture": &"crusader", "name": "Duke's Lances", "role": &"cavalry", "model": &"Knight",
		"leader_model": &"Duke", "mount": &"Destrier", "size": 12, "files": 6, "spacing": 2.6, "hp": 150.0,
		"armor": 9.0, "attack": 13.0, "defense": 10.0, "charge": 34.0, "shield": 0.5, "speed": 2.0, "run": 9.5,
		"mass": 720.0, "morale": 1.5, "aura": {"morale": 0.15, "radius": 40.0}, "hero": true,
		"cost": {&"food": 400.0, &"gold": 450.0}, "time": 70.0, "from": [&"ChapterHouse"], "limit": 1,
		"desc": "A duke and his household knights. Inspires nearby troops."},
	&"BaronsHousehold": {"culture": &"crusader", "name": "Baron's Household", "role": &"infantry", "model": &"Knight",
		"leader_model": &"Baron", "size": 24, "files": 8, "hp": 100.0, "armor": 8.0, "attack": 12.0,
		"defense": 12.0, "charge": 8.0, "shield": 0.55, "speed": 1.3, "run": 3.2, "morale": 1.4,
		"aura": {"morale": 0.1, "radius": 30.0}, "hero": true,
		"cost": {&"food": 300.0, &"gold": 250.0}, "time": 55.0, "from": [&"PikeBarracks"], "limit": 2,
		"desc": "Elite retainers around a poleaxe-wielding baron."},
	&"KingsRetinue": {"culture": &"crusader", "name": "King's Retinue", "role": &"cavalry", "model": &"Knight",
		"leader_model": &"King", "mount": &"Destrier", "size": 12, "files": 6, "spacing": 2.6, "hp": 170.0,
		"armor": 9.0, "attack": 14.0, "defense": 11.0, "charge": 34.0, "shield": 0.5, "speed": 2.0, "run": 9.5,
		"mass": 720.0, "morale": 1.6, "aura": {"morale": 0.25, "radius": 60.0}, "hero": true, "general": true,
		"cost": {&"food": 500.0, &"gold": 500.0}, "time": 90.0, "from": [&"RoyalKeep"], "limit": 1,
		"desc": "The King and his bodyguard. If he falls, the army wavers."},
	&"Monks": {"culture": &"crusader", "name": "Hospitaller Monks", "role": &"support", "model": &"Monk",
		"size": 10, "files": 5, "hp": 40.0, "armor": 0.0, "attack": 2.0, "defense": 2.0, "speed": 1.3, "run": 3.0,
		"heal": {"rate": 2.0, "radius": 20.0}, "morale": 0.7,
		"cost": {&"food": 120.0, &"gold": 150.0}, "time": 30.0, "from": [&"Monastery"],
		"desc": "Tend the wounded. Heals nearby soldiers."},
	&"Bishop": {"culture": &"crusader", "name": "Bishop of Acre", "role": &"hero", "model": &"Monk",
		"leader_model": &"Bishop", "size": 6, "files": 3, "hp": 60.0, "armor": 1.0, "attack": 2.0, "defense": 3.0,
		"speed": 1.2, "run": 2.8, "aura": {"morale": 0.3, "radius": 50.0}, "heal": {"rate": 1.0, "radius": 25.0},
		"cost": {&"gold": 450.0, &"food": 150.0}, "time": 60.0, "from": [&"Cathedral"], "limit": 1,
		"desc": "Carries the True Cross. Huge morale aura."},

	# ---------------------------- Sultanate --------------------------------
	&"Fellah": {"culture": &"sultanate", "name": "Fellah", "role": &"worker", "model": &"Grower",
		"alt_models": [&"Weaver"], "size": 1, "hp": 40.0, "armor": 0.0, "attack": 3.0, "defense": 2.0,
		"speed": 1.5, "run": 3.3, "cost": {&"food": 50.0}, "time": 10.0, "from": [&"EmirsFort"],
		"desc": "Gathers food, wood, stone and gold, and raises buildings."},
	&"Ahdath": {"culture": &"sultanate", "name": "Ahdath Spearmen", "role": &"infantry", "model": &"Spearguard",
		"leader_model": &"AlamBearer", "size": 40, "files": 10, "hp": 58.0, "armor": 4.0, "attack": 6.0,
		"defense": 9.0, "charge": 3.0, "bonus_cav": 14.0, "speed": 1.4, "run": 3.4, "morale": 0.9,
		"cost": {&"food": 200.0, &"wood": 120.0}, "time": 35.0, "from": [&"CitadelBarracks"],
		"desc": "Urban militia spearmen in lamellar. Brace against cavalry."},
	&"Jandariya": {"culture": &"sultanate", "name": "Jandariya Guard", "role": &"infantry", "model": &"AxeGuard",
		"leader_model": &"AlamBearer", "size": 30, "files": 10, "hp": 85.0, "armor": 7.0, "attack": 14.0,
		"defense": 8.0, "charge": 9.0, "pierce": true, "speed": 1.3, "run": 3.3, "morale": 1.2,
		"cost": {&"food": 240.0, &"wood": 60.0, &"gold": 100.0}, "time": 45.0, "from": [&"CitadelBarracks"],
		"desc": "The Sultan's armoured guard with heavy poleaxes."},
	&"Ghilman": {"culture": &"sultanate", "name": "Ghilman Swordsmen", "role": &"infantry", "model": &"Faris",
		"leader_model": &"AlamBearer", "size": 32, "files": 8, "hp": 80.0, "armor": 6.0, "attack": 10.0,
		"defense": 11.0, "charge": 6.0, "shield": 0.55, "speed": 1.4, "run": 3.4, "morale": 1.1,
		"cost": {&"food": 240.0, &"gold": 120.0}, "time": 45.0, "from": [&"CitadelBarracks"],
		"desc": "Mailed slave-soldiers with sword and round shield."},
	&"Bowmen": {"culture": &"sultanate", "name": "Turkic Bowmen", "role": &"ranged", "model": &"Bowman",
		"size": 30, "files": 15, "hp": 45.0, "armor": 2.0, "attack": 4.0, "defense": 3.0, "speed": 1.45, "run": 3.6,
		"morale": 0.85, "missile": {"range": 150.0, "damage": 8.5, "reload": 3.6, "ammo": 32, "arc": true},
		"cost": {&"food": 150.0, &"wood": 170.0}, "time": 35.0, "from": [&"BowyersYard"],
		"desc": "Composite bows with long reach. Rain arrows on the Franks."},
	&"Mamluks": {"culture": &"sultanate", "name": "Mamluk Cavalry", "role": &"cavalry", "model": &"Faris",
		"mount": &"Courser", "size": 16, "files": 8, "spacing": 2.5, "hp": 115.0, "armor": 7.0, "attack": 11.0,
		"defense": 9.0, "charge": 26.0, "shield": 0.45, "speed": 2.2, "run": 11.5, "mass": 560.0, "morale": 1.3,
		"missile": {"range": 90.0, "damage": 8.0, "reload": 3.0, "ammo": 12, "arc": false},
		"cost": {&"food": 300.0, &"gold": 280.0}, "time": 60.0, "from": [&"FarisStables"],
		"desc": "Elite armoured horse archers who can also charge home."},
	&"HorseArchers": {"culture": &"sultanate", "name": "Turkoman Horse Archers", "role": &"cavalry", "model": &"Bowman",
		"mount": &"Courser", "size": 20, "files": 10, "spacing": 2.5, "hp": 75.0, "armor": 2.0, "attack": 6.0,
		"defense": 5.0, "charge": 10.0, "speed": 2.3, "run": 12.5, "mass": 500.0, "morale": 0.9,
		"skirmish": true, "missile": {"range": 120.0, "damage": 7.5, "reload": 2.6, "ammo": 24, "arc": false},
		"cost": {&"food": 220.0, &"wood": 80.0, &"gold": 120.0}, "time": 45.0, "from": [&"FarisStables"],
		"desc": "Shoot on the move, never stand to fight. Skirmish by default."},
	&"CamelArchers": {"culture": &"sultanate", "name": "Camel Archers", "role": &"cavalry", "model": &"Bowman",
		"mount": &"Camel", "size": 16, "files": 8, "spacing": 2.7, "hp": 95.0, "armor": 2.0, "attack": 6.0,
		"defense": 5.0, "charge": 12.0, "speed": 2.0, "run": 10.0, "mass": 560.0, "morale": 1.0,
		"horse_fear": true, "missile": {"range": 130.0, "damage": 8.0, "reload": 3.2, "ammo": 24, "arc": true},
		"cost": {&"food": 260.0, &"gold": 140.0}, "time": 50.0, "from": [&"FarisStables"],
		"desc": "Camels terrify horses. Enemy cavalry nearby loses morale."},
	&"CamelRiders": {"culture": &"sultanate", "name": "Bedouin Camel Lancers", "role": &"cavalry", "model": &"Spearguard",
		"mount": &"Camel", "size": 16, "files": 8, "spacing": 2.7, "hp": 105.0, "armor": 3.0, "attack": 9.0,
		"defense": 6.0, "charge": 20.0, "bonus_cav": 8.0, "speed": 2.0, "run": 10.0, "mass": 580.0, "morale": 1.0,
		"horse_fear": true, "cost": {&"food": 260.0, &"gold": 120.0}, "time": 50.0, "from": [&"FarisStables"],
		"desc": "Desert riders. Their camels panic Frankish horses."},
	&"EmirsAskar": {"culture": &"sultanate", "name": "Emir's Askar", "role": &"cavalry", "model": &"Faris",
		"leader_model": &"Emir", "mount": &"Courser", "size": 12, "files": 6, "spacing": 2.5, "hp": 140.0,
		"armor": 8.0, "attack": 12.0, "defense": 10.0, "charge": 28.0, "shield": 0.45, "speed": 2.2, "run": 11.5,
		"mass": 580.0, "morale": 1.5, "aura": {"morale": 0.15, "radius": 40.0}, "hero": true,
		"missile": {"range": 90.0, "damage": 8.0, "reload": 3.0, "ammo": 12, "arc": false},
		"cost": {&"food": 400.0, &"gold": 450.0}, "time": 70.0, "from": [&"FarisStables"], "limit": 1,
		"desc": "An emir and his askar. Inspires nearby troops."},
	&"SultansHalqa": {"culture": &"sultanate", "name": "Sultan's Halqa", "role": &"cavalry", "model": &"Faris",
		"leader_model": &"Sultan", "mount": &"Courser", "size": 12, "files": 6, "spacing": 2.5, "hp": 165.0,
		"armor": 9.0, "attack": 13.0, "defense": 11.0, "charge": 30.0, "shield": 0.45, "speed": 2.2, "run": 11.5,
		"mass": 580.0, "morale": 1.6, "aura": {"morale": 0.25, "radius": 60.0}, "hero": true, "general": true,
		"missile": {"range": 90.0, "damage": 8.0, "reload": 3.0, "ammo": 12, "arc": false},
		"cost": {&"food": 500.0, &"gold": 500.0}, "time": 90.0, "from": [&"EmirsFort"], "limit": 1,
		"desc": "The Sultan's own guard. If he falls, the army wavers."},
	&"Physicians": {"culture": &"sultanate", "name": "Bimaristan Physicians", "role": &"support", "model": &"Scribe",
		"size": 10, "files": 5, "hp": 40.0, "armor": 0.0, "attack": 2.0, "defense": 2.0, "speed": 1.3, "run": 3.0,
		"heal": {"rate": 2.0, "radius": 20.0}, "morale": 0.7,
		"cost": {&"food": 120.0, &"gold": 150.0}, "time": 30.0, "from": [&"ManuscriptLibrary"],
		"desc": "Skilled physicians. Heal nearby soldiers."},
	&"Qadi": {"culture": &"sultanate", "name": "Qadi of Damascus", "role": &"hero", "model": &"Scribe",
		"leader_model": &"Qadi", "size": 6, "files": 3, "hp": 60.0, "armor": 1.0, "attack": 2.0, "defense": 3.0,
		"speed": 1.2, "run": 2.8, "aura": {"morale": 0.3, "radius": 50.0},
		"cost": {&"gold": 450.0, &"food": 150.0}, "time": 60.0, "from": [&"MosqueCourt"], "limit": 1,
		"desc": "Preaches the jihad. Huge morale aura."},
	&"Wali": {"culture": &"sultanate", "name": "Wali (Governor)", "role": &"support", "model": &"Wali",
		"size": 1, "hp": 50.0, "armor": 0.0, "attack": 2.0, "defense": 2.0, "speed": 1.3, "run": 3.0,
		"gather_aura": {"bonus": 0.25, "radius": 60.0},
		"cost": {&"gold": 250.0, &"food": 100.0}, "time": 40.0, "from": [&"GovernorsDiwan"], "limit": 1,
		"desc": "Workers near the governor gather 25% faster."},

	# ------------------------- Siege (both sides) ---------------------------
	&"Ballista": {"culture": &"any", "name": "Ballista", "role": &"siege", "prop": &"Ballista", "size": 4,
		"hp": 300.0, "armor": 6.0, "speed": 1.0, "run": 1.4,
		"missile": {"range": 220.0, "damage": 90.0, "reload": 6.0, "ammo": 40, "arc": false, "kind": &"bolt", "pierce_line": true},
		"vs_building": 0.6, "cost": {&"wood": 250.0, &"gold": 80.0}, "time": 40.0,
		"from": [&"AxeSmithy", &"PalaceArsenal"], "desc": "Bolts skewer whole files of men."},
	&"Mangonel": {"culture": &"any", "name": "Mangonel", "role": &"siege", "prop": &"Mangonel", "size": 6,
		"hp": 350.0, "armor": 6.0, "speed": 1.1, "run": 1.5,
		"missile": {"range": 260.0, "damage": 120.0, "reload": 9.0, "ammo": 30, "arc": true, "kind": &"stone", "splash": 4.0, "fire_kind": &"fire"},
		"vs_building": 1.5, "cost": {&"wood": 300.0, &"stone": 50.0, &"gold": 100.0}, "time": 50.0,
		"from": [&"AxeSmithy", &"PalaceArsenal"], "desc": "Hurls stones or naphtha pots that set fires."},
	&"Trebuchet": {"culture": &"any", "name": "Counterweight Trebuchet", "role": &"siege", "prop": &"Trebuchet",
		"size": 8, "hp": 600.0, "armor": 8.0, "speed": 1.0, "run": 1.3, "deploy": 10.0,
		"missile": {"range": 420.0, "damage": 450.0, "reload": 16.0, "ammo": 25, "arc": true, "kind": &"boulder", "splash": 5.5},
		"vs_building": 3.0, "cost": {&"wood": 600.0, &"stone": 100.0, &"gold": 250.0}, "time": 80.0,
		"from": [&"AxeSmithy", &"PalaceArsenal"], "desc": "Smashes walls from extreme range. Must deploy."},
	&"BatteringRam": {"culture": &"any", "name": "Covered Ram", "role": &"siege", "prop": &"BatteringRam", "size": 8,
		"hp": 1200.0, "armor": 25.0, "speed": 1.4, "run": 2.0, "resist": {&"blade": 0.5},
		"melee_building": {"damage": 320.0, "reload": 3.5}, "crew_hidden": true,
		"cost": {&"wood": 350.0}, "time": 45.0, "from": [&"AxeSmithy", &"PalaceArsenal"],
		"desc": "Arrow-proof roof. Batters down gates."},
	&"SiegeTower": {"culture": &"any", "name": "Siege Tower", "role": &"siege", "prop": &"SiegeTower", "size": 10,
		"hp": 1500.0, "armor": 15.0, "speed": 1.0, "run": 1.4, "carries": 40, "resist": {&"blade": 0.6},
		"cost": {&"wood": 500.0, &"gold": 50.0}, "time": 60.0, "from": [&"AxeSmithy", &"PalaceArsenal"],
		"desc": "Roll against a wall and drop the bridge to storm the battlements."},
}

## ---------------------------------------------------------------------------
## BUILDINGS. size = footprint (x, z) metres; model is assets/buildings/<model>.glb
## or assets/props/<prop>.glb; composite buildings list props in "parts".
## role: keep house farm barracks range stable workshop temple wonder tower wall gate camp
## ---------------------------------------------------------------------------
const BUILDINGS := {
	# ---------------------------- Crusaders --------------------------------
	&"RoyalKeep": {"culture": &"crusader", "name": "Royal Keep", "role": &"keep", "model": &"RoyalKeep",
		"size": Vector2(15.5, 13.9), "height": 20.5, "hp": 8000.0, "armor": 20.0, "pop": 60,
		"cost": {&"wood": 800.0, &"stone": 1200.0, &"gold": 400.0}, "time": 240.0,
		"trains": [&"Peasant", &"KingsRetinue"], "dropoff": [&"food", &"wood", &"stone", &"gold"],
		"tower": {"range": 120.0, "damage": 10.0, "reload": 2.0, "arrows": 4}, "limit": 3, "income": {&"gold": 0.35},
		"desc": "Seat of your power and its taxes (+0.35 gold/s). Lose it and the battle is lost."},
	&"VillageBakehouse": {"culture": &"crusader", "name": "Bakehouse Cottage", "role": &"house", "model": &"VillageBakehouse",
		"size": Vector2(12.5, 9.6), "height": 8.6, "hp": 1200.0, "armor": 5.0, "pop": 40,
		"cost": {&"wood": 150.0}, "time": 30.0, "dropoff": [&"food"], "desc": "+20 population. Food drop-off."},
	&"DucalManor": {"culture": &"crusader", "name": "Ducal Manor", "role": &"house", "model": &"DucalManor",
		"size": Vector2(12.7, 10.1), "height": 11.0, "hp": 2200.0, "armor": 10.0, "pop": 80,
		"cost": {&"wood": 250.0, &"stone": 150.0}, "time": 50.0, "desc": "+40 population."},
	&"HarvestFarm": {"culture": &"crusader", "name": "Harvest Farm", "role": &"farm", "model": &"HarvestFarm",
		"size": Vector2(12.8, 9.0), "height": 6.0, "hp": 800.0, "armor": 3.0,
		"farm": {"workers": 4, "rate": 0.55, "field": Vector2(26.0, 18.0)}, "dropoff": [&"food"],
		"cost": {&"wood": 120.0}, "time": 25.0, "desc": "Endless food. Up to 4 peasants work its fields."},
	&"PikeBarracks": {"culture": &"crusader", "name": "Barracks", "role": &"barracks", "model": &"PikeBarracks",
		"size": Vector2(12.4, 10.9), "height": 7.1, "hp": 2500.0, "armor": 10.0,
		"cost": {&"wood": 300.0}, "time": 45.0, "trains": [&"Spearmen", &"MenAtArms", &"BaronsHousehold"],
		"desc": "Trains infantry regiments."},
	&"AxeSmithy": {"culture": &"crusader", "name": "Smithy & Siege Works", "role": &"workshop", "model": &"AxeSmithy",
		"size": Vector2(11.8, 10.2), "height": 8.1, "hp": 2500.0, "armor": 10.0,
		"cost": {&"wood": 300.0, &"stone": 100.0}, "time": 50.0,
		"trains": [&"Axemen", &"Ballista", &"Mangonel", &"Trebuchet", &"BatteringRam", &"SiegeTower"],
		"upgrades": [&"forge_weapons", &"forge_armor"], "desc": "Axemen and siege engines. Forges upgrades."},
	&"FletchersRange": {"culture": &"crusader", "name": "Fletcher's Range", "role": &"range", "model": &"FletchersRange",
		"size": Vector2(11.6, 10.4), "height": 10.1, "hp": 2000.0, "armor": 8.0,
		"cost": {&"wood": 250.0}, "time": 40.0, "trains": [&"Archers"], "desc": "Trains archers."},
	&"ChapterHouse": {"culture": &"crusader", "name": "Templar Chapter House", "role": &"stable", "model": &"ChapterHouse",
		"size": Vector2(11.4, 10.9), "height": 11.6, "hp": 3000.0, "armor": 12.0,
		"cost": {&"wood": 350.0, &"stone": 200.0, &"gold": 100.0}, "time": 60.0,
		"trains": [&"Knights", &"Sergeants", &"DukesLances"], "desc": "Trains knights and mounted sergeants."},
	&"Monastery": {"culture": &"crusader", "name": "Monastery", "role": &"temple", "model": &"Monastery",
		"size": Vector2(12.6, 11.7), "height": 10.7, "hp": 2500.0, "armor": 10.0,
		"cost": {&"wood": 200.0, &"stone": 150.0}, "time": 50.0, "trains": [&"Monks"],
		"heal": {"rate": 1.5, "radius": 30.0}, "desc": "Trains monks. Heals soldiers nearby."},
	&"Cathedral": {"culture": &"crusader", "name": "Cathedral", "role": &"wonder", "model": &"Cathedral",
		"size": Vector2(13.9, 15.4), "height": 16.2, "hp": 6000.0, "armor": 18.0,
		"cost": {&"stone": 800.0, &"gold": 400.0}, "time": 150.0, "trains": [&"Bishop"],
		"aura": {"morale": 0.1, "radius": 120.0}, "income": {&"gold": 1.0}, "limit": 1,
		"desc": "Gold from tithes, morale for all nearby. Trains the Bishop."},
	&"BaronsTower": {"culture": &"crusader", "name": "Baron's Tower", "role": &"tower", "model": &"BaronsTower",
		"size": Vector2(11.8, 10.6), "height": 13.1, "hp": 3500.0, "armor": 18.0,
		"cost": {&"stone": 300.0, &"wood": 50.0}, "time": 60.0,
		"tower": {"range": 140.0, "damage": 12.0, "reload": 1.6, "arrows": 3}, "desc": "Archers shoot at anything in range."},
	&"BannerGate": {"culture": &"crusader", "name": "Banner Gatehouse", "role": &"gate", "model": &"BannerGate",
		"size": Vector2(13.3, 10.9), "height": 12.5, "hp": 5000.0, "armor": 20.0,
		"cost": {&"stone": 300.0, &"wood": 80.0}, "time": 70.0, "aura": {"morale": 0.1, "radius": 40.0},
		"tower": {"range": 110.0, "damage": 10.0, "reload": 2.0, "arrows": 2}, "desc": "A great fortified gate."},
	&"KingdomWall": {"culture": &"crusader", "name": "Stone Wall", "role": &"wall", "prop": &"KingdomWall",
		"size": Vector2(6.2, 2.7), "height": 6.0, "hp": 3000.0, "armor": 25.0, "segment": 6.0,
		"cost": {&"stone": 30.0}, "time": 8.0, "desc": "Drag to build. Only siege engines break it quickly."},
	&"KingdomTower": {"culture": &"crusader", "name": "Wall Tower", "role": &"tower", "prop": &"KingdomTower",
		"size": Vector2(6.1, 6.1), "height": 11.0, "hp": 4500.0, "armor": 25.0,
		"cost": {&"stone": 120.0}, "time": 25.0, "tower": {"range": 120.0, "damage": 10.0, "reload": 2.0, "arrows": 2},
		"desc": "Anchors walls. Archers on top."},
	&"KingdomGate": {"culture": &"crusader", "name": "Wall Gate", "role": &"gate", "prop": &"KingdomGate",
		"size": Vector2(6.4, 3.6), "height": 8.3, "hp": 3500.0, "armor": 22.0,
		"cost": {&"stone": 80.0, &"wood": 40.0}, "time": 20.0, "desc": "Opens for your troops only."},

	# ---------------------------- Sultanate --------------------------------
	&"EmirsFort": {"culture": &"sultanate", "name": "Emir's Citadel", "role": &"keep", "model": &"EmirsFort",
		"size": Vector2(14.7, 12.3), "height": 14.2, "hp": 8000.0, "armor": 20.0, "pop": 60,
		"cost": {&"wood": 800.0, &"stone": 1200.0, &"gold": 400.0}, "time": 240.0,
		"trains": [&"Fellah", &"SultansHalqa"], "dropoff": [&"food", &"wood", &"stone", &"gold"],
		"tower": {"range": 120.0, "damage": 10.0, "reload": 2.0, "arrows": 4}, "limit": 3, "income": {&"gold": 0.35},
		"desc": "Seat of your power and its taxes (+0.35 gold/s). Lose it and the battle is lost."},
	&"FountainHouse": {"culture": &"sultanate", "name": "Fountain House", "role": &"house", "model": &"FountainHouse",
		"size": Vector2(10.4, 10.6), "height": 7.8, "hp": 1200.0, "armor": 5.0, "pop": 40,
		"cost": {&"wood": 150.0}, "time": 30.0, "dropoff": [&"food"], "desc": "+20 population. Food drop-off."},
	&"GovernorsDiwan": {"culture": &"sultanate", "name": "Governor's Diwan", "role": &"house", "model": &"GovernorsDiwan",
		"size": Vector2(10.9, 11.2), "height": 12.5, "hp": 2200.0, "armor": 10.0, "pop": 80,
		"cost": {&"wood": 250.0, &"stone": 150.0}, "time": 50.0, "trains": [&"Wali"], "desc": "+40 population. Appoints a governor."},
	&"WaterwheelFarm": {"culture": &"sultanate", "name": "Waterwheel Farm", "role": &"farm", "model": &"WaterwheelFarm",
		"size": Vector2(13.4, 10.8), "height": 6.0, "hp": 800.0, "armor": 3.0,
		"farm": {"workers": 4, "rate": 0.55, "field": Vector2(26.0, 18.0)}, "dropoff": [&"food"],
		"cost": {&"wood": 120.0}, "time": 25.0, "desc": "Endless food. Up to 4 fellahin work its fields."},
	&"CitadelBarracks": {"culture": &"sultanate", "name": "Citadel Barracks", "role": &"barracks", "model": &"CitadelBarracks",
		"size": Vector2(12.6, 11.1), "height": 8.5, "hp": 2500.0, "armor": 10.0,
		"cost": {&"wood": 300.0}, "time": 45.0, "trains": [&"Ahdath", &"Jandariya", &"Ghilman"],
		"desc": "Trains infantry regiments."},
	&"BowyersYard": {"culture": &"sultanate", "name": "Bowyer's Yard", "role": &"range", "model": &"BowyersYard",
		"size": Vector2(11.6, 10.4), "height": 7.6, "hp": 2000.0, "armor": 8.0,
		"cost": {&"wood": 250.0}, "time": 40.0, "trains": [&"Bowmen"], "desc": "Trains bowmen."},
	&"FarisStables": {"culture": &"sultanate", "name": "Faris Stables", "role": &"stable", "model": &"FarisStables",
		"size": Vector2(13.1, 10.9), "height": 8.2, "hp": 3000.0, "armor": 12.0,
		"cost": {&"wood": 350.0, &"stone": 150.0, &"gold": 100.0}, "time": 60.0,
		"trains": [&"Mamluks", &"HorseArchers", &"CamelArchers", &"CamelRiders", &"EmirsAskar"],
		"desc": "Horses and camels: mamluks, horse archers, camel corps."},
	&"PalaceArsenal": {"culture": &"sultanate", "name": "Palace Arsenal", "role": &"workshop", "model": &"PalaceArsenal",
		"size": Vector2(12.2, 11.4), "height": 9.1, "hp": 2500.0, "armor": 10.0,
		"cost": {&"wood": 300.0, &"stone": 100.0}, "time": 50.0,
		"trains": [&"Ballista", &"Mangonel", &"Trebuchet", &"BatteringRam", &"SiegeTower"],
		"upgrades": [&"forge_weapons", &"forge_armor"], "desc": "Builds siege engines. Forges upgrades."},
	&"MosqueCourt": {"culture": &"sultanate", "name": "Mosque Court", "role": &"temple", "model": &"MosqueCourt",
		"size": Vector2(15.5, 15.0), "height": 16.4, "hp": 4000.0, "armor": 14.0,
		"cost": {&"stone": 400.0, &"gold": 200.0}, "time": 90.0, "trains": [&"Qadi"],
		"aura": {"morale": 0.1, "radius": 100.0}, "desc": "Morale for nearby troops. Trains the Qadi."},
	&"ManuscriptLibrary": {"culture": &"sultanate", "name": "House of Wisdom", "role": &"temple", "model": &"ManuscriptLibrary",
		"size": Vector2(12.2, 10.5), "height": 10.3, "hp": 2200.0, "armor": 8.0,
		"cost": {&"wood": 200.0, &"stone": 150.0}, "time": 50.0, "trains": [&"Physicians"],
		"heal": {"rate": 1.5, "radius": 30.0}, "desc": "Trains physicians. Heals soldiers nearby."},
	&"SignalTower": {"culture": &"sultanate", "name": "Signal Tower", "role": &"tower", "model": &"SignalTower",
		"size": Vector2(11.5, 10.3), "height": 18.5, "hp": 3500.0, "armor": 18.0,
		"cost": {&"stone": 300.0, &"wood": 50.0}, "time": 60.0,
		"tower": {"range": 150.0, "damage": 12.0, "reload": 1.6, "arrows": 3}, "desc": "Archers shoot at anything in range."},
	&"EmeraldPalace": {"culture": &"sultanate", "name": "Emerald Palace", "role": &"wonder", "model": &"EmeraldPalace",
		"size": Vector2(15.9, 14.7), "height": 13.7, "hp": 6000.0, "armor": 18.0, "pop": 60,
		"cost": {&"stone": 800.0, &"gold": 400.0}, "time": 150.0, "income": {&"gold": 1.0},
		"aura": {"morale": 0.1, "radius": 120.0}, "limit": 1, "desc": "Gold from trade, morale for all nearby."},
	&"SultanateWall": {"culture": &"sultanate", "name": "Stone Wall", "role": &"wall", "prop": &"SultanateWall",
		"size": Vector2(6.2, 2.7), "height": 6.1, "hp": 3000.0, "armor": 25.0, "segment": 6.0,
		"cost": {&"stone": 30.0}, "time": 8.0, "desc": "Drag to build. Only siege engines break it quickly."},
	&"SultanateTower": {"culture": &"sultanate", "name": "Wall Tower", "role": &"tower", "prop": &"SultanateTower",
		"size": Vector2(6.0, 6.0), "height": 11.0, "hp": 4500.0, "armor": 25.0,
		"cost": {&"stone": 120.0}, "time": 25.0, "tower": {"range": 120.0, "damage": 10.0, "reload": 2.0, "arrows": 2},
		"desc": "Anchors walls. Archers on top."},
	&"SultanateGate": {"culture": &"sultanate", "name": "Wall Gate", "role": &"gate", "prop": &"SultanateGate",
		"size": Vector2(6.4, 3.6), "height": 8.4, "hp": 3500.0, "armor": 22.0,
		"cost": {&"stone": 80.0, &"wood": 40.0}, "time": 20.0, "desc": "Opens for your troops only."},

	# ------------------------------ Shared ---------------------------------
	&"Palisade": {"culture": &"any", "name": "Palisade", "role": &"wall", "prop": &"Palisade",
		"size": Vector2(6.0, 0.6), "height": 3.1, "hp": 900.0, "armor": 8.0, "segment": 6.0,
		"cost": {&"wood": 25.0}, "time": 5.0, "desc": "Cheap timber wall. Burns."},
	&"LumberCamp": {"culture": &"any", "name": "Lumber Camp", "role": &"camp", "size": Vector2(8.0, 8.0), "height": 2.0,
		"parts": [[&"Timber", Vector3(-2.0, 0, 1.0), 0.3], [&"Timber", Vector3(-1.8, 0, -1.9), 1.4],
			[&"Tools", Vector3(2.0, 0, -1.6), 0.0], [&"Wagon", Vector3(2.2, 0, 1.0), 2.0]],
		"hp": 700.0, "armor": 2.0, "cost": {&"wood": 100.0}, "time": 20.0, "dropoff": [&"wood"],
		"desc": "Wood drop-off. Build beside forests."},
	&"MiningCamp": {"culture": &"any", "name": "Mining Camp", "role": &"camp", "size": Vector2(8.0, 8.0), "height": 2.0,
		"parts": [[&"Ore", Vector3(-1.8, 0, 0.8), 0.5], [&"Ore", Vector3(-1.2, 0, -1.9), 2.1],
			[&"Tools", Vector3(2.0, 0, -1.6), 0.0], [&"Crates", Vector3(2.0, 0, 1.4), 1.2], [&"Barrels", Vector3(0.3, 0, 2.4), 0.0]],
		"hp": 700.0, "armor": 2.0, "cost": {&"wood": 100.0}, "time": 20.0, "dropoff": [&"stone", &"gold"],
		"desc": "Stone and gold drop-off. Build beside quarries and veins."},
}

const UPGRADES := {
	&"forge_weapons": {"name": "Forged Blades", "cost": {&"gold": 300.0, &"wood": 100.0}, "time": 60.0, "attack": 2.0},
	&"forge_armor": {"name": "Riveted Mail", "cost": {&"gold": 350.0, &"stone": 100.0}, "time": 70.0, "armor": 2.0},
}

## Props: assets/props/<key>.glb. Moving parts are listed in assets/props/Parts.json.
const PROPS := [&"Ammunition", &"Ballista", &"Barrels", &"BatteringRam", &"Bridge", &"Camp", &"CaravanTent",
	&"Crates", &"Cypress", &"Fountain", &"Hay", &"Jars", &"KingdomGate", &"KingdomRuin", &"KingdomStairs",
	&"KingdomTower", &"KingdomWall", &"Ladder", &"Mangonel", &"Ore", &"Palisade", &"Palm", &"Rock",
	&"SiegeTower", &"Spears", &"Stakes", &"SultanateGate", &"SultanateRuin", &"SultanateStairs",
	&"SultanateTower", &"SultanateWall", &"Timber", &"Tools", &"TrainingTarget", &"Trebuchet", &"Trough",
	&"Wagon", &"Well"]


func unit(t: StringName) -> Dictionary:
	return UNITS.get(t, {})


func building(t: StringName) -> Dictionary:
	return BUILDINGS.get(t, {})


func units_of(culture: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for k in UNITS:
		var c: StringName = UNITS[k].culture
		if c == culture or c == &"any":
			out.append(k)
	return out


func buildings_of(culture: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for k in BUILDINGS:
		var c: StringName = BUILDINGS[k].culture
		if c == culture or c == &"any":
			out.append(k)
	return out


func model_path(model: StringName) -> String:
	return UNIT_DIR + String(model) + ".glb"


func far_model_path(model: StringName) -> String:
	## Low-poly crowd LOD produced by the animation pass; falls back to the main model.
	var p := UNIT_DIR + String(model) + "_far.glb"
	return p if ResourceLoader.exists(p) else model_path(model)


func animal_path(animal: StringName) -> String:
	return ANIMAL_DIR + String(animal) + ".glb"


func prop_path(prop: StringName) -> String:
	return PROP_DIR + String(prop) + ".glb"


func building_path(t: StringName) -> String:
	var d := building(t)
	if d.has("model"):
		return BUILDING_DIR + String(d.model) + ".glb"
	if d.has("prop"):
		return prop_path(d.prop)
	return ""


func regiment_size(t: StringName, scale := 1.0) -> int:
	var d := unit(t)
	var n: int = d.get("size", 1)
	if d.get("role", &"") in [&"worker", &"siege"] or n <= 1:
		return n
	return maxi(1, int(round(n * scale)))


func culture_color(c: StringName) -> Color:
	return CULTURES.get(c, {}).get("color", Color.WHITE)
