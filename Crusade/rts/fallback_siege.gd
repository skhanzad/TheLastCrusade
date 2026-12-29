extends RefCounted
## Adaptive building-damage fallback. The sim owns melee, missiles and siege engines and
## is expected to call Game.economy.damage_building() itself. If regiments have been
## ordered against a building and are in reach, but nothing has damaged that building for
## EXT_SILENCE seconds (sim stubbed, or the sim does not model building attacks yet),
## this applies an approximation: siege engines by their Defs missile / melee_building
## stats and vs_building factor, infantry by hacking and torching, archers by fire arrows.
## As soon as the real sim deals damage to a building, the fallback stays out of its way.

const EXT_SILENCE := 12.0
const TICK := 1.0

var eco
var _t := 0.0


func _init(e) -> void:
	eco = e


func tick(dt: float) -> void:
	_t += dt
	if _t < TICK:
		return
	var step := _t
	_t = 0.0
	# Regiments crewing a live engine are handled by the sim's own siege logic (the ram
	# rolls in and strikes on its own schedule); the fallback must not land extra blows.
	var crewed := {}
	for e in Game.sim.engines:
		if e != null and e.alive and e.crew != null:
			crewed[e.crew] = true
	for r in Game.sim.regiments:
		var b: Building = r.order_building
		if b == null or not b.alive or b.faction == r.faction or r.routing:
			continue
		if crewed.has(r):
			continue
		if Game.time - float(b.user.get("rts.ext_hit", -1000.0)) < EXT_SILENCE:
			continue
		var n := r.alive_count()
		if n == 0:
			continue
		_attack(r, b, n, step)


func _attack(r: Regiment, b: Building, n: int, dt: float) -> void:
	var d := r.def()
	var edge := b.closest_point(r.center)
	var dist := Vector2(edge.x - r.center.x, edge.z - r.center.z).length()
	eco.fallback_hit = true
	if r.role() == &"siege":
		var key := "rts.fb_reload"
		var left := float(r.user.get(key, 0.0)) - dt
		if d.has("melee_building"):
			if dist <= 9.0 and left <= 0.0:
				var mb: Dictionary = d.melee_building
				eco.damage_building(b, float(mb.get("damage", 300.0)), edge, &"crush", r.faction)
				Game.audio.play(&"ram_hit", edge)
				left = float(mb.get("reload", 3.5))
		elif d.has("missile"):
			var m: Dictionary = d.missile
			if dist <= float(m.get("range", 200.0)) and left <= 0.0:
				var vs: float = float(d.get("vs_building", 1.0))
				var hit := edge + Vector3(randf_range(-2, 2), randf_range(1, 5), randf_range(-2, 2))
				Game.sim.fire_projectile(m.get("kind", &"stone"), r.center + Vector3.UP * 6.0, hit, r.faction,
					float(m.get("damage", 100.0)) * 0.3, null, float(m.get("splash", 0.0)))
				eco.damage_building(b, float(m.get("damage", 100.0)) * vs, hit, &"crush", r.faction)
				if m.has("fire_kind") and randf() < 0.35:
					eco.ignite(b, 0.3, r.faction)
				left = float(m.get("reload", 8.0))
		r.user[key] = left
	elif d.has("missile") and dist <= float(d.missile.get("range", 100.0)):
		# archers loose fire arrows at buildings
		if randf() < 0.12 * dt:
			eco.ignite(b, 0.08, r.faction)
		eco.damage_building(b, float(n) * 0.4 * dt, edge, &"arrow", r.faction)
	elif dist <= 7.0:
		var att: float = float(d.get("attack", 6.0))
		var men := mini(n, 24)
		eco.damage_building(b, float(men) * att * 0.55 * dt, edge, &"chop", r.faction)
		# torches
		if randf() < 0.08 * dt * float(men) / 10.0:
			eco.damage_building(b, 20.0, edge + Vector3.UP * 2.0, &"fire", r.faction)
	eco.fallback_hit = false
