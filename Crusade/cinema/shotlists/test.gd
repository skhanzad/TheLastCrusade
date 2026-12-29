extends RefCounted
## Pipeline test: two regiments clash, three shots (static, orbit, track) and a title.

func sequences() -> Dictionary:
	return {"test": _test(), "siege_dbg": _siege_dbg()}


## Debug: siege tower and rams against the trailer citadel (Sultanate gate) and a small Kingdom fort
## (Kingdom gate), no engines; probed every 3 s. Run headless with --dbg-ram for the ram trace.
func _siege_dbg() -> Dictionary:
	var T = load("res://cinema/shotlists/trailer.gd").new()
	var setup: Array = T._citadel_setup()
	setup.append_array([
		{"do": "reg", "name": "tower", "unit": "SiegeTower", "side": 0, "at": Vector3(592, 0, -271.5), "face": "bld:cit_w7_0"},
		# rams start well out and must find the doors themselves
		{"do": "reg", "name": "ram", "unit": "BatteringRam", "side": 0, "at": ["pt:cf", Vector3(-6, 0, 78)], "face": "bld:cit_gate"},
		{"do": "point", "name": "k0", "at": Vector3(420, 0, -170)},
		{"do": "citadel", "name": "kc", "side": 0, "at": "pt:k0", "face": "pt:camp", "radius": 30.0, "sides": 6},
		{"do": "point", "name": "kf", "at": "pt:k0", "face": "pt:camp"},
		{"do": "reg", "name": "ram2", "unit": "BatteringRam", "side": 1, "at": ["pt:kf", Vector3(8, 0, 62)], "face": "bld:kc_gate"},
		# idle engines: m_hold holds fire (must stay silent until engine_fire), m_free may pick a target
		{"do": "reg", "name": "m_hold", "unit": "Mangonel", "side": 0, "at": ["pt:cf", Vector3(-40, 0, 150)], "face": "pt:c0", "fire_at_will": false},
		{"do": "reg", "name": "m_free", "unit": "Mangonel", "side": 0, "at": ["pt:cf", Vector3(40, 0, 150)], "face": "pt:c0"},
		{"do": "probe", "blds": ["cit_gate", "kc_gate", "cit_w7_0"]},
	])
	var shots := []
	var acts := []
	for k in 40:
		acts.append({"do": "probe", "regs": ["tower", "ram", "ram2"], "blds": ["cit_gate", "kc_gate", "cit_w6_0"], "at": 3.0 * k,
			"events": ["fired:m_hold", "fired:m_free", "fired:ram", "fired:ram2"], "clock": true})
	acts.append({"at": 30.0, "do": "engine_fire", "regs": ["m_hold"], "where": ["bld:cit_w6_0", Vector3(0, 3, 0)]})
	acts.append({"at": 31.0, "do": "engine_fire", "regs": ["tower"], "where": ["bld:cit_w7_0", Vector3(0, 3, 0)]})
	acts.append({"at": 32.0, "do": "clock", "hours": 19.0})
	shots.append({"name": "approach", "dur": 120.0,
		"pre": [{"do": "attack_bld", "regs": ["tower"], "target": "cit_w7_0"}, {"do": "attack_bld", "regs": ["ram"], "target": "cit_gate"},
			{"do": "attack_bld", "regs": ["ram2"], "target": "kc_gate"}],
		"actions": acts,
		"cam": {"type": "static", "pos": ["pt:cf", Vector3(-20, 8, 70)], "look": ["bld:cit_gate", Vector3(0, 3, 0)], "fov": 40}})
	return {"biome": &"river", "seed": 1187, "time": 0.6, "weather": &"clear", "preroll": 2.0, "setup": setup, "shots": shots}


func _test() -> Dictionary:
	return {
		"biome": &"levant", "seed": 1187, "time": 0.36, "weather": &"clear", "preroll": 2.0,
		"setup": [
			{"do": "find", "name": "field", "near": Vector3(200, 0, 350), "r": 150, "want": "flat", "face": 90.0},
			{"do": "reg", "name": "men", "unit": "MenAtArms", "side": 0, "at": ["pt:field", Vector3(0, 0, -30)], "face": "pt:field"},
			{"do": "reg", "name": "ghil", "unit": "Ghilman", "side": 1, "at": ["pt:field", Vector3(0, 0, 30)], "face": "pt:field"},
		],
		"shots": [
			{"name": "static", "dur": 3.0, "fade_in": 0.5,
				"pre": [{"do": "attack", "regs": ["men"], "target": "ghil"}, {"do": "attack", "regs": ["ghil"], "target": "men"}],
				"cam": {"type": "static", "pos": ["pt:field", Vector3(40, 6, 0)], "look": ["pt:field", Vector3(0, 1.5, 0)], "fov": 35},
				"title": {"at": 0.3, "dur": 2.5, "lines": [["ANNO DOMINI MCLXXXVII", "title_bold", 44, "gold"], ["٥٨٣ هـ", "naskh_bold", 40, "gold", "ar"]], "marks": true}},
			{"name": "orbit", "dur": 3.0, "wait": {"engaged": "men", "max": 20},
				"cam": {"type": "orbit", "center": ["reg:men", Vector3(0, 0, 0)], "r": 18, "h": [4, 8], "ang": [0, 40], "look": ["reg:men", Vector3(0, 1.4, 6)], "fov": 38, "shake": 0.4, "dof": {"amount": 0.06}}},
			{"name": "track", "dur": 3.0, "speed": [[0.0, 1.0], [1.0, 0.3], [3.0, 0.3]],
				"cam": {"type": "track", "target": "front:men", "off": [Vector3(2.5, 1.8, -3.5), Vector3(3.5, 1.6, -2.0)], "look_off": Vector3(0, 1.4, 3.0), "lag": 0.25, "fov": 42, "shake": 0.6, "dof": {"amount": 0.1, "near": false}}, "fade_out": 0.5},
		]}
