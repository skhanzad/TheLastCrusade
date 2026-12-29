extends RefCounted
## Campaign economy rules: fief buildings (Age-of-Empires style tiers), troops (tiers, wages,
## recruitment gates, upgrade trees) and the numbers the economy runs on.
## All amounts per campaign day unless stated. 1 food = rations for 10 men for one day.

## ------------------------------------------------------------------ fief buildings
## names[culture][level-1]. max = {city, castle}. cost = level-1 cost; level L costs
## cost * COST_MULT[L-1] and takes days * DAYS_MULT[L-1]. Level L needs keep >= L - 1
## (keep itself: no requirement). "fx" documents the effect per level (code: campaign_sim/_eco).
const COST_MULT := [1.0, 2.2, 4.0]
const DAYS_MULT := [1.0, 1.8, 3.0]

const BUILDINGS := {
	&"keep": {"names": {&"crusader": ["Tower Keep", "Stone Keep", "Great Donjon"], &"sultanate": ["Burj", "Qal'a", "Great Citadel"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 160.0, &"stone": 260.0, &"gold": 200.0}, "days": 10.0,
		"fx": "Seat of the fief: +60 garrison room and +5% taxes per tier; tier 2 unlocks elite troops, tier 3 the finest. Higher buildings need a higher keep."},
	&"walls": {"names": {&"crusader": ["Palisade and Ditch", "Curtain Walls", "Concentric Walls"], &"sultanate": ["Mud-brick Sur", "Stone Sur", "Double Walls"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 120.0, &"stone": 300.0, &"gold": 120.0}, "days": 12.0,
		"fx": "Defenders fight at +60% strength per level; besiegers need more engines and time."},
	&"towers": {"names": {&"crusader": ["Wall Towers", "Great Towers"], &"sultanate": ["Burj Towers", "Great Towers"]},
		"max": {&"city": 2, &"castle": 2}, "cost": {&"wood": 60.0, &"stone": 220.0, &"gold": 80.0}, "days": 8.0, "needs": &"walls",
		"fx": "Defending archers +25% per level; breaches repaired 5% faster per day per level."},
	&"barracks": {"names": {&"crusader": ["Sergeants' Hall", "Barracks", "Armoury"], &"sultanate": ["Ahdath Hall", "Ghilman Barracks", "Jandariya Quarters"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 180.0, &"stone": 60.0, &"gold": 60.0}, "days": 6.0,
		"fx": "Infantry recruits +60% per level. Level 1: Daylami. Level 2: Men-at-Arms, Hospitaller Sergeants / Ghilman. Level 3: Dane-Axe Men, Dismounted Knights / Jandariya."},
	&"range": {"names": {&"crusader": ["Archery Butts", "Fletcher's Range"], &"sultanate": ["Archery Field", "Bowyers' Yard"]},
		"max": {&"city": 2, &"castle": 2}, "cost": {&"wood": 160.0, &"gold": 40.0}, "days": 5.0,
		"fx": "Archer recruits +70% per level. Level 1: Maronite Archers. Level 2: Genoese Crossbowmen / Ghulam Archers, Syrian Crossbowmen."},
	&"stables": {"names": {&"crusader": ["Stables", "Knights' Stables", "Chapter House"], &"sultanate": ["Faris Stables", "Camel Corral", "Mamluk Tabaqa"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 220.0, &"stone": 80.0, &"gold": 120.0}, "days": 8.0,
		"fx": "Cavalry recruits. Crusaders: 1 Mounted Sergeants, Turcopoles, 2 Templar and Frankish Knights, 3 Hospitaller Knights. Sultanate: 1 Turkoman Horse Archers, Bedouin Lancers, 2 the camel corps, Kurdish cavalry, 3 Mamluks, Barded Tawashi."},
	&"workshop": {"names": {&"crusader": ["Carpenters' Yard", "Siege Works"], &"sultanate": ["Carpenters' Yard", "Zardkhana Arsenal"]},
		"max": {&"city": 2, &"castle": 2}, "cost": {&"wood": 250.0, &"stone": 60.0, &"gold": 100.0}, "days": 8.0,
		"fx": "Its lord's siege camps build engines 30% faster per level; defending engines add +10% wall strength per level."},
	&"market": {"names": {&"crusader": ["Market", "Fondaco", "Great Market"], &"sultanate": ["Suq", "Khan", "Qaysariyya"]},
		"max": {&"city": 3, &"castle": 1}, "cost": {&"wood": 150.0, &"stone": 80.0, &"gold": 150.0}, "days": 7.0,
		"fx": "+15% gold taxes per level, prosperity grows faster, more caravans."},
	&"granary": {"names": {&"crusader": ["Granary", "Tithe Barns"], &"sultanate": ["Granary (Ahra')", "Great Granary"]},
		"max": {&"city": 2, &"castle": 2}, "cost": {&"wood": 140.0, &"stone": 60.0}, "days": 5.0,
		"fx": "Food store doubles per level; the garrison eats 25% less under siege per level."},
	&"farms": {"names": {&"crusader": ["Open Fields", "Mills and Sugar Cane", "Orchards and Vineyards"], &"sultanate": ["Open Fields", "Waterwheels", "Bustan Gardens"]},
		"max": {&"city": 3, &"castle": 2}, "cost": {&"wood": 120.0, &"gold": 40.0}, "days": 5.0,
		"fx": "+20% food from the fief and its villages per level."},
	&"lumber": {"names": {&"crusader": ["Lumber Camp", "Sawmill", "Forest Rights"], &"sultanate": ["Lumber Camp", "Sawmill", "Forest Rights"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 80.0, &"gold": 40.0}, "days": 4.0,
		"fx": "+4 wood per day per level (+2 more per forest village)."},
	&"quarry": {"names": {&"crusader": ["Quarry", "Stone Works", "Great Quarry"], &"sultanate": ["Quarry", "Stone Works", "Great Quarry"]},
		"max": {&"city": 3, &"castle": 3}, "cost": {&"wood": 140.0, &"gold": 50.0}, "days": 5.0,
		"fx": "+3 stone per day per level (+2 more per quarry village)."},
	&"mine": {"names": {&"crusader": ["Iron Mine", "Mint"], &"sultanate": ["Mine (Ma'din)", "Mint (Dar al-Darb)"]},
		"max": {&"city": 2, &"castle": 2}, "cost": {&"wood": 200.0, &"stone": 120.0}, "days": 7.0,
		"fx": "+5 gold per day per level into the fief's coffers (for construction)."},
	&"temple": {"names": {&"crusader": ["Chapel", "Church", "Cathedral"], &"sultanate": ["Masjid", "Jami' (Friday Mosque)", "Madrasa"]},
		"max": {&"city": 3, &"castle": 2}, "cost": {&"wood": 80.0, &"stone": 220.0, &"gold": 120.0}, "days": 9.0,
		"fx": "Loyalty +0.4% per day per level, garrison morale +5% per level; level 3 adds +10% taxes (tithes / waqf)."},
	&"hospital": {"names": {&"crusader": ["Hospice", "Hospital of Saint John"], &"sultanate": ["Bimaristan", "Great Bimaristan"]},
		"max": {&"city": 2, &"castle": 1}, "cost": {&"wood": 120.0, &"stone": 120.0, &"gold": 100.0}, "days": 6.0,
		"fx": "Wounded inside heal +60% faster per level. Recruits Hospitaller Monks / Bimaristan Physicians."},
	&"militia": {"names": {&"crusader": ["Militia Grounds", "Burgess Levy", "Arrière-ban"], &"sultanate": ["Ahdath Muster", "Turkoman Camp", "Iqta' Levy"]},
		"max": {&"city": 3, &"castle": 2}, "cost": {&"wood": 100.0, &"gold": 60.0}, "days": 4.0,
		"fx": "+40 militia room and +2 militiamen per day per level. Raises Pilgrim Militia / Mutatawwi'a Volunteers; level 1 Armenian Javelinmen."},
}
const BUILD_ORDER := [&"keep", &"walls", &"towers", &"barracks", &"range", &"stables", &"workshop", &"market",
	&"granary", &"farms", &"lumber", &"quarry", &"mine", &"temple", &"hospital", &"militia"]

## ------------------------------------------------------------------ troops
## tier 1..3, gold = recruit price per man, src = building whose level gates it (req), keep = keep tier
## needed, up = upgrade targets. Recruit pool per unit refills daily (see RATE).
## Round 4 roster: militia raises pilgrims / volunteers and javelinmen; the range, barracks and
## stables gate the medium and heavy specialists (crossbows, the orders, Kurdish and barded horse).
const TROOPS := {
	&"Spearmen": {"tier": 1, "gold": 12.0, "src": &"barracks", "req": 0, "keep": 0, "up": [&"MenAtArms", &"Sergeants"]},
	&"Archers": {"tier": 1, "gold": 14.0, "src": &"range", "req": 0, "keep": 0, "up": [&"Crossbowmen"]},
	&"Pilgrims": {"tier": 1, "gold": 8.0, "src": &"militia", "req": 0, "keep": 0, "up": [&"Spearmen"]},
	&"MaroniteArchers": {"tier": 1, "gold": 13.0, "src": &"range", "req": 1, "keep": 0, "up": []},
	&"ArmenianJavelins": {"tier": 1, "gold": 12.0, "src": &"militia", "req": 1, "keep": 0, "up": []},
	&"Crossbowmen": {"tier": 2, "gold": 30.0, "src": &"range", "req": 2, "keep": 1, "up": []},
	&"HospitallerSergeants": {"tier": 2, "gold": 32.0, "src": &"barracks", "req": 2, "keep": 1, "up": [&"Hospitallers"]},
	&"Turcopoles": {"tier": 2, "gold": 32.0, "src": &"stables", "req": 1, "keep": 0, "up": []},
	&"DismountedKnights": {"tier": 3, "gold": 80.0, "src": &"barracks", "req": 3, "keep": 2, "up": []},
	&"FrankishKnights": {"tier": 3, "gold": 85.0, "src": &"stables", "req": 2, "keep": 1, "up": []},
	&"Hospitallers": {"tier": 3, "gold": 95.0, "src": &"stables", "req": 3, "keep": 2, "up": []},
	&"MenAtArms": {"tier": 2, "gold": 34.0, "src": &"barracks", "req": 2, "keep": 1, "up": [&"Knights"]},
	&"Axemen": {"tier": 2, "gold": 36.0, "src": &"barracks", "req": 3, "keep": 2, "up": []},
	&"Sergeants": {"tier": 2, "gold": 40.0, "src": &"stables", "req": 1, "keep": 0, "up": [&"Knights"]},
	&"Knights": {"tier": 3, "gold": 95.0, "src": &"stables", "req": 2, "keep": 2, "up": []},
	&"Monks": {"tier": 2, "gold": 30.0, "src": &"hospital", "req": 1, "keep": 0, "up": []},
	&"Ahdath": {"tier": 1, "gold": 12.0, "src": &"barracks", "req": 0, "keep": 0, "up": [&"Ghilman"]},
	&"Bowmen": {"tier": 1, "gold": 14.0, "src": &"range", "req": 0, "keep": 0, "up": [&"HorseArchers"]},
	&"Ghilman": {"tier": 2, "gold": 34.0, "src": &"barracks", "req": 2, "keep": 1, "up": [&"Jandariya", &"Mamluks"]},
	&"Jandariya": {"tier": 3, "gold": 60.0, "src": &"barracks", "req": 3, "keep": 2, "up": []},
	&"HorseArchers": {"tier": 2, "gold": 38.0, "src": &"stables", "req": 1, "keep": 0, "up": [&"Mamluks"]},
	&"CamelRiders": {"tier": 2, "gold": 34.0, "src": &"stables", "req": 2, "keep": 0, "up": []},
	&"CamelArchers": {"tier": 2, "gold": 38.0, "src": &"stables", "req": 2, "keep": 0, "up": []},
	&"Mamluks": {"tier": 3, "gold": 90.0, "src": &"stables", "req": 3, "keep": 2, "up": []},
	&"Physicians": {"tier": 2, "gold": 30.0, "src": &"hospital", "req": 1, "keep": 0, "up": []},
	&"Mutatawwia": {"tier": 1, "gold": 8.0, "src": &"militia", "req": 0, "keep": 0, "up": [&"Ahdath"]},
	&"ArabArchers": {"tier": 1, "gold": 12.0, "src": &"range", "req": 0, "keep": 0, "up": [&"Bowmen"]},
	&"Daylami": {"tier": 2, "gold": 30.0, "src": &"barracks", "req": 1, "keep": 0, "up": []},
	&"BedouinLancers": {"tier": 2, "gold": 26.0, "src": &"stables", "req": 1, "keep": 0, "up": []},
	&"GhulamArchers": {"tier": 2, "gold": 32.0, "src": &"range", "req": 2, "keep": 1, "up": []},
	&"SyrianCrossbowmen": {"tier": 2, "gold": 30.0, "src": &"range", "req": 2, "keep": 1, "up": []},
	&"Naffatun": {"tier": 2, "gold": 40.0, "src": &"workshop", "req": 1, "keep": 1, "up": []},
	&"KurdishCavalry": {"tier": 3, "gold": 80.0, "src": &"stables", "req": 2, "keep": 1, "up": []},
	&"TawashiLancers": {"tier": 3, "gold": 110.0, "src": &"stables", "req": 3, "keep": 2, "up": []},
}
const BASIC := {&"crusader": [&"Spearmen", &"Archers"], &"sultanate": [&"Ahdath", &"Bowmen"]}
const UPKEEP := [0.0, 0.30, 0.60, 1.20]           ## gold per man per day by tier (garrison: half)
## Ayyubid emirs paid their askar largely from iqta' land grants: lower cash wages.
const UPKEEP_CULTURE := {&"crusader": 1.0, &"sultanate": 0.65}
## Market (buy/sell with gold at a fief): base price per unit; buy x (1.3 - 0.1 market),
## sell x (0.5 + 0.05 market).
const PRICE := {&"food": 1.0, &"wood": 1.5, &"stone": 2.0}
const UPGRADE_XP := [0.0, 0.0, 90.0, 220.0]        ## xp per man needed to reach tier
const UPGRADE_GOLD := [0.0, 0.0, 18.0, 45.0]       ## gold per man to reach tier (arms, horse)
const RECRUIT_FOOD := 0.1                          ## food per recruit (one day of provisions)

## Recruit pool refill per day for a unit: base by kind * level factor (+ per village for tier 1).
const RATE := {&"city": 4.0, &"castle": 2.0}
const RATE_VILLAGE := 0.9
const POOL_DAYS := 14.0                             ## pool cap = rate * POOL_DAYS

## ------------------------------------------------------------------ fief economy
const TAX := {&"city": [70.0, 140.0], &"castle": [22.0, 42.0], &"village": [5.0, 9.0]}   ## base + per prosperity
const VILLAGE_FOOD := [9.0, 8.0]                   ## base + per prosperity
const VILLAGE_SPECIAL := {&"wood": {&"wood": 5.0}, &"stone": {&"stone": 4.0}, &"gold": {&"gold": 3.0},
	&"food": {&"food": 5.0}, &"fish": {&"food": 8.0, &"gold": 1.5}}
const FIEF_PRODUCE := {&"city": {&"food": 6.0, &"wood": 2.0, &"stone": 2.0, &"gold": 6.0},
	&"castle": {&"food": 3.0, &"wood": 1.5, &"stone": 1.5, &"gold": 1.0}}
const FOOD_CAP := {&"city": 1600.0, &"castle": 700.0}
const GARRISON_ROOM := {&"city": 200, &"castle": 80}   ## + 60 per keep tier
const MILITIA_ROOM := {&"city": 120, &"castle": 30}    ## + 40 per militia level
const REALM_SHARE := 0.10                          ## share of taxes to the realm treasury
