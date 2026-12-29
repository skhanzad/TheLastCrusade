extends RefCounted
## Weapon handling data for the embodied soldier (avatar-local; candidates for Defs later).
## Every body model carries a fused weapon; this table says how it fights.
##
## reach  m from the body centre to the useful edge/point
## dmg    base damage of a full-power blow (before power/direction/attack scaling)
## kinds  damage kind per attack direction (Game.soldier_hit kinds)
## windup s to full wind-up, strike s from release to impact, recover s after impact
## arc    half-width (deg) of the horizontal swing sector
## pose   procedural pose family: &"one_hand" &"two_hand" &"spear" &"bow" &"unarmed"
## shield carried shield (wider block arc, blocks from every direction)
## cleave fraction of damage carried into a second victim on a horizontal swing
## crush  fraction of damage that goes through a block on a full-power blow

const OVERHEAD := 0
const LEFT := 1
const RIGHT := 2
const THRUST := 3
const DIR_NAMES := ["overhead", "left", "right", "thrust"]

const WEAPONS := {
	&"sword": {"name": "Arming sword", "reach": 1.65, "dmg": 30.0, "windup": 0.42, "strike": 0.24, "recover": 0.34,
		"arc": 85.0, "pose": &"one_hand", "kinds": [&"blade", &"blade", &"blade", &"pierce"], "cleave": 0.0, "crush": 0.0},
	&"sword_shield": {"name": "Sword and shield", "reach": 1.6, "dmg": 28.0, "windup": 0.42, "strike": 0.24, "recover": 0.36,
		"arc": 80.0, "pose": &"one_hand", "shield": true, "kinds": [&"blade", &"blade", &"blade", &"pierce"], "cleave": 0.0, "crush": 0.0},
	&"axe": {"name": "Dane axe", "reach": 1.9, "dmg": 40.0, "windup": 0.6, "strike": 0.3, "recover": 0.5,
		"arc": 95.0, "pose": &"two_hand", "kinds": [&"chop", &"chop", &"chop", &"blunt"], "cleave": 0.45, "crush": 0.35},
	&"poleaxe": {"name": "Poleaxe", "reach": 2.1, "dmg": 37.0, "windup": 0.58, "strike": 0.3, "recover": 0.48,
		"arc": 95.0, "pose": &"two_hand", "kinds": [&"chop", &"chop", &"chop", &"pierce"], "cleave": 0.35, "crush": 0.3},
	&"spear": {"name": "Spear", "reach": 2.6, "dmg": 27.0, "windup": 0.36, "strike": 0.2, "recover": 0.32,
		"arc": 60.0, "pose": &"spear", "kinds": [&"blunt", &"blunt", &"blunt", &"pierce"], "cleave": 0.0, "crush": 0.0,
		"lance": true, "thrust_bias": true},
	&"banner": {"name": "Banner spear", "reach": 2.4, "dmg": 20.0, "windup": 0.45, "strike": 0.26, "recover": 0.4,
		"arc": 70.0, "pose": &"spear", "kinds": [&"blunt", &"blunt", &"blunt", &"pierce"], "cleave": 0.0, "crush": 0.0,
		"lance": true, "thrust_bias": true},
	&"pitchfork": {"name": "Pitchfork", "reach": 2.2, "dmg": 16.0, "windup": 0.45, "strike": 0.26, "recover": 0.4,
		"arc": 60.0, "pose": &"spear", "kinds": [&"blunt", &"blunt", &"blunt", &"pierce"], "cleave": 0.0, "crush": 0.0,
		"thrust_bias": true},
	&"staff": {"name": "Staff", "reach": 1.9, "dmg": 14.0, "windup": 0.4, "strike": 0.24, "recover": 0.36,
		"arc": 85.0, "pose": &"two_hand", "kinds": [&"blunt", &"blunt", &"blunt", &"blunt"], "cleave": 0.0, "crush": 0.0},
	&"bow": {"name": "Bow (melee: knife)", "reach": 1.2, "dmg": 13.0, "windup": 0.32, "strike": 0.2, "recover": 0.3,
		"arc": 70.0, "pose": &"bow", "kinds": [&"blade", &"blade", &"blade", &"pierce"], "cleave": 0.0, "crush": 0.0},
	&"unarmed": {"name": "Fists", "reach": 1.05, "dmg": 8.0, "windup": 0.3, "strike": 0.18, "recover": 0.28,
		"arc": 60.0, "pose": &"unarmed", "kinds": [&"blunt", &"blunt", &"blunt", &"blunt"], "cleave": 0.0, "crush": 0.0},
}

## Body model -> weapon key (what the fused mesh shows).
const MODEL_WEAPON := {
	&"Knight": &"sword_shield", &"Spearman": &"spear", &"Axeman": &"axe", &"Archer": &"bow",
	&"StandardBearer": &"banner", &"King": &"sword", &"Duke": &"sword_shield", &"Baron": &"poleaxe",
	&"Bishop": &"staff", &"Monk": &"unarmed", &"Farmer": &"pitchfork", &"Villager": &"unarmed",
	&"Faris": &"sword_shield", &"Spearguard": &"spear", &"AxeGuard": &"poleaxe", &"Bowman": &"bow",
	&"AlamBearer": &"banner", &"Sultan": &"sword", &"Emir": &"sword", &"Wali": &"staff",
	&"Qadi": &"staff", &"Scribe": &"unarmed", &"Grower": &"pitchfork", &"Weaver": &"unarmed",
	# round 4 bodies (recolour variants resolve through Defs.MODELS[m].base, see model_key)
	&"Crossbowman": &"bow", &"Pilgrim": &"staff", &"Javelineer": &"spear",
}

## Bow handling per body (draw seconds to full, arrow speed m/s for lead/flight display).
const BOWS := {
	&"Archer": {"name": "Self bow", "draw": 1.05, "speed": 62.0, "spread": 0.9},
	&"Bowman": {"name": "Composite bow", "draw": 0.85, "speed": 66.0, "spread": 0.8},
	&"Crossbowman": {"name": "Crossbow", "draw": 1.9, "speed": 78.0, "spread": 0.45},
	&"_default": {"name": "Bow", "draw": 0.95, "speed": 60.0, "spread": 1.0},
}


## The body model whose weapon tables apply: a recolour variant uses its base model's.
static func model_key(m: StringName) -> StringName:
	if MODEL_WEAPON.has(m):
		return m
	var md: Dictionary = Defs.MODELS.get(m, {})
	return md.get("base", m)


static func for_soldier(s: Soldier) -> Dictionary:
	var key: StringName = MODEL_WEAPON.get(model_key(s.model), &"sword")
	var d: Dictionary = (WEAPONS[key] as Dictionary).duplicate()
	d["key"] = key
	if s.shield > 0.0 and key != &"bow" and d.pose == &"one_hand":
		d["shield"] = true
	return d


## True when the soldier shoots (bow in hand or a missile stat with no better melee weapon).
static func has_bow(s: Soldier) -> bool:
	return s.missile_range > 0.0 and s.missile_damage > 0.0


static func bow_for(s: Soldier) -> Dictionary:
	return BOWS.get(model_key(s.model), BOWS[&"_default"])


## Starts in ranged mode when the fused weapon is a bow.
static func prefers_bow(s: Soldier) -> bool:
	return has_bow(s) and MODEL_WEAPON.get(model_key(s.model), &"") == &"bow"
