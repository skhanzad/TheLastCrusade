extends RefCounted
## Key poses for the procedural arm layer (used while the GLBs have no attack/block/shoot
## clips). Directions are in the chest frame before torso twist: +X = character's left,
## +Y up, +Z forward. ru/rl = right upper arm / forearm, lu/ll = left; rw/lw = where the
## fused weapon in that hand points (the wrist is solved for it; axis found from the mesh);
## rh/lh = fallback hand euler (deg); tw = torso twist (deg, + = turn left), bd = bend fwd.
## Attack directions index: 0 overhead, 1 from the left, 2 from the right, 3 thrust.

const ONE_HAND := {
	"idle": {"ru": Vector3(-0.15, -0.97, 0.15), "rl": Vector3(-0.1, -0.6, 0.8), "rw": Vector3(-0.1, -0.55, 0.83),
		"lu": Vector3(0.18, -0.95, 0.15), "ll": Vector3(0.05, -0.55, 0.85)},
	"guard": {"ru": Vector3(-0.4, -0.8, 0.45), "rl": Vector3(-0.1, 0.0, 1.0), "rw": Vector3(0.15, 0.6, 0.78),
		"lu": Vector3(0.3, -0.75, 0.6), "ll": Vector3(-0.35, 0.15, 0.95)},
	"block": {"ru": Vector3(-0.45, -0.55, 0.7), "rl": Vector3(0.1, 0.4, 0.9), "rw": Vector3(0.0, 0.85, 0.5),
		"lu": Vector3(0.25, -0.35, 0.9), "ll": Vector3(-0.8, 0.3, 0.5), "bd": 6.0},
	"parry": {"ru": Vector3(-0.4, -0.45, 0.8), "rl": Vector3(0.3, 0.7, 0.65), "rw": Vector3(1.0, 0.25, 0.1), "bd": 4.0},
	"windup": [
		{"ru": Vector3(-0.3, 0.92, -0.2), "rl": Vector3(0.05, 0.45, -0.9), "rw": Vector3(0.1, -0.35, -0.93),
			"tw": -15.0, "bd": -10.0, "lu": Vector3(0.3, -0.6, 0.7), "ll": Vector3(-0.3, 0.2, 0.95)},
		{"ru": Vector3(0.4, 0.3, 0.85), "rl": Vector3(0.85, 0.4, -0.3), "rw": Vector3(0.55, 0.45, -0.7),
			"tw": 40.0, "lu": Vector3(0.45, -0.75, -0.2), "ll": Vector3(0.3, -0.4, 0.8)},
		{"ru": Vector3(-0.95, 0.2, -0.25), "rl": Vector3(-0.55, 0.65, -0.5), "rw": Vector3(-0.4, 0.35, -0.85),
			"tw": -40.0, "lu": Vector3(0.2, -0.6, 0.75), "ll": Vector3(-0.4, 0.1, 0.9)},
		{"ru": Vector3(-0.5, -0.35, -0.75), "rl": Vector3(-0.1, 0.0, 1.0), "rw": Vector3(0.0, 0.05, 1.0),
			"tw": -28.0, "bd": -4.0, "lu": Vector3(0.3, -0.6, 0.7), "ll": Vector3(-0.3, 0.2, 0.95)},
	],
	"strike": [
		{"ru": Vector3(-0.15, -0.25, 0.95), "rl": Vector3(0.0, -0.5, 0.85), "rw": Vector3(0.0, -0.55, 0.83),
			"tw": 6.0, "bd": 22.0, "lu": Vector3(0.35, -0.8, 0.3), "ll": Vector3(0.1, -0.6, 0.8)},
		{"ru": Vector3(-0.85, -0.1, 0.5), "rl": Vector3(-0.95, -0.1, 0.3), "rw": Vector3(-0.95, -0.05, 0.3),
			"tw": -35.0, "bd": 8.0, "lu": Vector3(0.35, -0.7, 0.4), "ll": Vector3(0.1, -0.4, 0.9)},
		{"ru": Vector3(0.45, -0.15, 0.85), "rl": Vector3(0.85, -0.1, 0.5), "rw": Vector3(0.95, -0.05, 0.3),
			"tw": 35.0, "bd": 8.0, "lu": Vector3(0.45, -0.75, -0.25), "ll": Vector3(0.3, -0.5, 0.6)},
		{"ru": Vector3(-0.1, 0.05, 1.0), "rl": Vector3(0.0, 0.05, 1.0), "rw": Vector3(0.0, 0.0, 1.0),
			"tw": 16.0, "bd": 12.0, "lu": Vector3(0.35, -0.75, -0.2), "ll": Vector3(0.2, -0.5, 0.7)},
	],
}

const TWO_HAND := {
	"idle": {"ru": Vector3(-0.2, -0.9, 0.35), "rl": Vector3(0.1, -0.2, 1.0), "rw": Vector3(0.2, 0.9, 0.35),
		"lu": Vector3(0.2, -0.92, 0.3), "ll": Vector3(-0.35, -0.3, 0.9)},
	"guard": {"ru": Vector3(-0.3, -0.75, 0.55), "rl": Vector3(0.1, 0.2, 1.0), "rw": Vector3(0.25, 0.85, 0.45),
		"lu": Vector3(0.25, -0.8, 0.5), "ll": Vector3(-0.45, 0.05, 0.9)},
	"block": {"ru": Vector3(-0.45, -0.3, 0.85), "rl": Vector3(0.6, 0.7, 0.35), "rw": Vector3(1.0, 0.15, 0.1),
		"lu": Vector3(0.45, -0.3, 0.85), "ll": Vector3(-0.6, 0.7, 0.35), "bd": 5.0},
	"windup": [
		{"ru": Vector3(-0.2, 0.95, -0.1), "rl": Vector3(0.1, 0.5, -0.85), "rw": Vector3(0.0, -0.1, -1.0),
			"tw": -10.0, "bd": -12.0, "lu": Vector3(0.25, 0.9, 0.1), "ll": Vector3(-0.35, 0.5, -0.8)},
		{"ru": Vector3(0.4, 0.25, 0.85), "rl": Vector3(0.85, 0.45, -0.3), "rw": Vector3(0.55, 0.5, -0.65),
			"tw": 45.0, "lu": Vector3(0.6, 0.1, 0.75), "ll": Vector3(0.7, 0.6, -0.35)},
		{"ru": Vector3(-0.9, 0.35, -0.3), "rl": Vector3(-0.6, 0.6, -0.5), "rw": Vector3(-0.5, 0.45, -0.75),
			"tw": -45.0, "lu": Vector3(-0.2, -0.3, 0.95), "ll": Vector3(-0.95, 0.2, -0.1)},
		{"ru": Vector3(-0.5, -0.4, -0.6), "rl": Vector3(-0.05, 0.1, 1.0), "rw": Vector3(0.0, 0.3, 0.95),
			"tw": -25.0, "lu": Vector3(0.3, -0.5, 0.6), "ll": Vector3(-0.2, 0.1, 1.0)},
	],
	"strike": [
		{"ru": Vector3(-0.1, -0.2, 1.0), "rl": Vector3(0.0, -0.5, 0.85), "rw": Vector3(0.0, -0.6, 0.8),
			"tw": 4.0, "bd": 28.0, "lu": Vector3(0.15, -0.25, 1.0), "ll": Vector3(-0.2, -0.45, 0.85)},
		{"ru": Vector3(-0.85, -0.15, 0.5), "rl": Vector3(-0.95, -0.15, 0.3), "rw": Vector3(-0.95, -0.1, 0.3),
			"tw": -45.0, "bd": 10.0, "lu": Vector3(-0.3, -0.35, 0.9), "ll": Vector3(-0.9, -0.15, 0.35)},
		{"ru": Vector3(0.5, -0.2, 0.85), "rl": Vector3(0.9, -0.15, 0.4), "rw": Vector3(0.95, -0.1, 0.3),
			"tw": 45.0, "bd": 10.0, "lu": Vector3(0.6, -0.4, 0.7), "ll": Vector3(0.9, -0.2, 0.3)},
		{"ru": Vector3(-0.15, 0.0, 1.0), "rl": Vector3(0.0, 0.05, 1.0), "rw": Vector3(0.0, 0.2, 1.0),
			"tw": 14.0, "bd": 12.0, "lu": Vector3(0.2, -0.1, 1.0), "ll": Vector3(-0.1, 0.0, 1.0)},
	],
}

## Spears, banners and pitchforks: rw = the point. Couched lance = "couch".
const SPEAR := {
	"idle": {},
	"guard": {"ru": Vector3(-0.3, -0.9, -0.2), "rl": Vector3(-0.05, -0.3, 0.95), "rw": Vector3(0.0, 0.05, 1.0),
		"lu": Vector3(0.25, -0.7, 0.65), "ll": Vector3(-0.15, 0.05, 1.0)},
	"block": {"ru": Vector3(-0.45, -0.5, 0.75), "rl": Vector3(0.5, 0.75, 0.4), "rw": Vector3(1.0, 0.1, 0.0),
		"lu": Vector3(0.45, -0.5, 0.75), "ll": Vector3(-0.5, 0.75, 0.4), "bd": 4.0},
	"couch": {"ru": Vector3(-0.25, -0.95, -0.15), "rl": Vector3(0.0, -0.5, 0.85), "rw": Vector3(0.05, -0.04, 1.0),
		"lu": Vector3(0.3, -0.75, 0.5), "ll": Vector3(-0.1, -0.2, 1.0), "bd": 10.0},
	"windup": [
		{"ru": Vector3(-0.55, 0.6, -0.55), "rl": Vector3(-0.1, 0.9, 0.4), "rw": Vector3(0.0, -0.1, 1.0),
			"tw": -15.0, "bd": -6.0, "lu": Vector3(0.3, -0.4, 0.85), "ll": Vector3(-0.2, 0.3, 1.0)},
		{"ru": Vector3(-0.1, -0.5, 0.85), "rl": Vector3(0.5, -0.1, 0.85), "rw": Vector3(0.75, 0.1, 0.65),
			"tw": 30.0, "lu": Vector3(0.35, -0.6, 0.7), "ll": Vector3(0.1, 0.0, 1.0)},
		{"ru": Vector3(-0.6, -0.5, -0.6), "rl": Vector3(-0.4, -0.2, 0.9), "rw": Vector3(-0.5, 0.1, 0.85),
			"tw": -30.0, "lu": Vector3(0.2, -0.6, 0.75), "ll": Vector3(-0.3, 0.0, 1.0)},
		{"ru": Vector3(-0.4, -0.5, -0.75), "rl": Vector3(0.05, -0.1, 1.0), "rw": Vector3(0.0, 0.05, 1.0),
			"tw": -22.0, "bd": -4.0, "lu": Vector3(0.25, -0.6, 0.75), "ll": Vector3(-0.15, 0.05, 1.0)},
	],
	"strike": [
		{"ru": Vector3(-0.2, 0.45, 0.85), "rl": Vector3(0.0, 0.1, 1.0), "rw": Vector3(0.0, -0.3, 0.95),
			"tw": 8.0, "bd": 16.0, "lu": Vector3(0.3, -0.5, 0.8), "ll": Vector3(-0.1, 0.1, 1.0)},
		{"ru": Vector3(-0.6, -0.5, 0.6), "rl": Vector3(-0.6, -0.1, 0.8), "rw": Vector3(-0.75, 0.0, 0.65),
			"tw": -25.0, "bd": 8.0, "lu": Vector3(0.1, -0.5, 0.85), "ll": Vector3(-0.5, 0.0, 0.9)},
		{"ru": Vector3(0.1, -0.5, 0.85), "rl": Vector3(0.5, -0.1, 0.85), "rw": Vector3(0.75, 0.05, 0.65),
			"tw": 25.0, "bd": 8.0, "lu": Vector3(0.5, -0.5, 0.7), "ll": Vector3(0.3, 0.0, 1.0)},
		{"ru": Vector3(-0.15, -0.3, 0.95), "rl": Vector3(0.0, -0.05, 1.0), "rw": Vector3(0.0, 0.0, 1.0),
			"tw": 18.0, "bd": 14.0, "lu": Vector3(0.2, -0.3, 0.95), "ll": Vector3(-0.1, 0.0, 1.0)},
	],
}

## Bow in the left hand: lw = upper limb (kept upright). The torso turns right (tw < 0) so
## the bow arm leads; arm directions are given in the chest frame, so "at the target" after
## a -55 deg twist is (sin 55, 0, cos 55).
const BOW := {
	"idle": {},
	"guard": {"ru": Vector3(-0.1, -0.85, 0.5), "rl": Vector3(0.3, -0.3, 0.9),
		"lu": Vector3(0.3, -0.8, 0.5), "ll": Vector3(0.2, -0.3, 0.93), "lw": Vector3(0.1, 0.95, 0.3), "tw": -15.0},
	"block": {"ru": Vector3(-0.4, -0.55, 0.7), "rl": Vector3(0.3, 0.7, 0.6),
		"lu": Vector3(0.3, -0.4, 0.85), "ll": Vector3(-0.6, 0.5, 0.6), "lw": Vector3(0.9, 0.4, 0.1)},
	"draw0": {"ru": Vector3(0.3, -0.2, 0.93), "rl": Vector3(0.82, 0.1, 0.55),
		"lu": Vector3(0.8, 0.05, 0.6), "ll": Vector3(0.82, 0.05, 0.57), "lw": Vector3(0.0, 1.0, 0.0), "tw": -50.0},
	"draw1": {"ru": Vector3(-0.8, 0.12, -0.55), "rl": Vector3(0.82, 0.12, 0.55),
		"lu": Vector3(0.82, 0.06, 0.57), "ll": Vector3(0.82, 0.05, 0.57), "lw": Vector3(0.0, 1.0, 0.0), "tw": -55.0},
	"windup": ONE_HAND.windup,
	"strike": ONE_HAND.strike,
}


static func family(pose_name: StringName) -> Dictionary:
	match pose_name:
		&"two_hand": return TWO_HAND
		&"spear": return SPEAR
		&"bow": return BOW
		_: return ONE_HAND


## Blend two key poses. Missing keys fall back to `fallback` (normally the guard pose).
static func mix(a: Dictionary, b: Dictionary, t: float, fallback: Dictionary) -> Dictionary:
	var out := {}
	for k in ["ru", "rl", "lu", "ll", "rw", "lw"]:
		var va: Variant = a.get(k, fallback.get(k))
		var vb: Variant = b.get(k, fallback.get(k))
		if va is Vector3 and vb is Vector3:
			out[k] = (va as Vector3).normalized().slerp((vb as Vector3).normalized(), t)
		elif vb is Vector3 and t > 0.5:
			out[k] = vb
		elif va is Vector3:
			out[k] = va
	for k in ["rh", "lh"]:
		var ha: Variant = a.get(k, fallback.get(k))
		var hb: Variant = b.get(k, fallback.get(k))
		if ha is Vector3 or hb is Vector3:
			var x: Vector3 = ha if ha is Vector3 else Vector3.ZERO
			var y: Vector3 = hb if hb is Vector3 else Vector3.ZERO
			out[k] = x.lerp(y, t)
	out["tw"] = lerpf(float(a.get("tw", 0.0)), float(b.get("tw", 0.0)), t)
	out["bd"] = lerpf(float(a.get("bd", 0.0)), float(b.get("bd", 0.0)), t)
	return out
