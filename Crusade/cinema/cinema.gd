extends Node
## Cinema.tscn root: films one sequence of a shot list with the real battle modules.
##
##   tools/godot.sh --resolution 1920x1080 --write-movie D:/.../renders/<seq>/f.png --fixed-fps 30 \
##       res://Cinema.tscn -- --cinema res://cinema/shotlists/trailer.gd --seq <seq> --out D:/.../renders/<seq>
## Test without Movie Maker (stills of each shot):
##   tools/godot.sh --resolution 1920x1080 --fixed-fps 30 res://Cinema.tscn -- --cinema ... --seq <seq> --stills D:/.../stills
## Options: --from N (shots before N run black), --to N (stop after shot N), --quality 0..3 (world).
## Without --seq it prints the sequence names and quits.
##
## The battle is a conquest setup with both sides human-less and AI-less, so nothing ends it and
## nothing commands the armies but the shot list. Battle.tscn is instanced as a child, like the fx
## showcase does; the HUD is hidden, the command camera disabled and the game's music bus muted (the
## trailer score is mixed in post). Sound effects play through the cinema camera and are captured.

const Stage = preload("res://cinema/stage.gd")
const CameraRig = preload("res://cinema/camera_rig.gd")
const Overlay = preload("res://cinema/overlay.gd")
const Director = preload("res://cinema/director.gd")

var seq: Dictionary
var stage
var rig
var overlay
var director


func _ready() -> void:
	# Movie Maker records the window as created from the project's size override (1600x900), so the
	# film size is forced here: --res WxH (default 1920x1080).
	var res := Game.arg("res", "1920x1080").split("x")
	if res.size() == 2 and DisplayServer.get_name() != "headless":
		get_window().size = Vector2i(int(res[0]), int(res[1]))
	var path := Game.arg("cinema", "res://cinema/shotlists/trailer.gd")
	if not ResourceLoader.exists(path):
		push_error("CINEMA no shot list at " + path)
		get_tree().quit(1)
		return
	var list = (load(path) as GDScript).new()
	var all: Dictionary = list.sequences()
	var sname := Game.arg("seq", "")
	if sname == "" or not all.has(sname):
		print("CINEMA sequences: ", all.keys())
		get_tree().quit(0)
		return
	seq = all[sname]
	seq["name"] = sname
	overlay = Overlay.new()
	add_child(overlay)
	overlay.setup()
	var s := BattleSetup.new()
	s.mode = &"conquest"
	s.name = String(seq.get("title", "The Last Crusade"))
	s.seed = int(Game.arg("cseed", str(seq.get("seed", 1187))))
	s.biome = StringName(Game.arg("cbiome", String(seq.get("biome", "levant"))))
	s.map_size = float(seq.get("size", 1536.0))
	s.time_of_day = float(seq.get("time", 0.36))
	s.day_cycle = false
	s.weather = StringName(seq.get("weather", "clear"))
	s.army_scale = float(seq.get("scale", 1.0))
	s.gore = true
	s.difficulty = 1
	s.sides = [
		{"culture": &"crusader", "player": false, "ai": false},
		{"culture": &"sultanate", "player": false, "ai": false},
	]
	Game.setup = s
	Game.battle_started.connect(_on_started, CONNECT_ONE_SHOT)
	Game.battle_ended.connect(_on_ended)
	add_child((load("res://Battle.tscn") as PackedScene).instantiate())


func _on_started(_s: BattleSetup) -> void:
	if Game.args.has("dump-terrain"):
		_dump_terrain(Game.arg("dump-terrain"))
		get_tree().quit(0)
		return
	_quiet_ui()
	if Game.command:
		Game.command.set_enabled(false)
	for bus in ["Music", "UI"]:
		var i := AudioServer.get_bus_index(bus)
		if i >= 0:
			AudioServer.set_bus_mute(i, true)
	stage = Stage.new()
	add_child(stage)
	stage.setup()
	rig = CameraRig.new()
	add_child(rig)
	rig.setup(stage)
	director = Director.new()
	director.seq = seq
	director.stage = stage
	director.rig = rig
	director.overlay = overlay
	director.out_dir = Game.arg("out", "")
	director.from_shot = int(Game.arg("from", "0"))
	director.to_shot = int(Game.arg("to", "9999"))
	director.stills = Game.arg("stills", "")
	director.capture = Game.arg("capture", Game.arg("out", "").path_join("frames") if Game.args.has("out") else "")
	var ss := float(Game.arg("ssaa", "1.0"))
	if ss > 1.0:
		get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		get_viewport().scaling_3d_scale = ss
	add_child(director)
	director.start()
	print("CINEMA start seq=%s biome=%s seed=%d time=%.2f" % [seq.name, Game.setup.biome, Game.setup.seed, Game.setup.time_of_day])


func _process(_delta: float) -> void:
	# keep the game's own screens out of the picture (some are created lazily)
	if Engine.get_process_frames() % 15 == 0 and stage:
		_quiet_ui()


func _quiet_ui() -> void:
	if Game.battle:
		_hide_layers(Game.battle)


func _hide_layers(n: Node) -> void:
	for c in n.get_children():
		if c is CanvasLayer:
			(c as CanvasLayer).visible = false
		_hide_layers(c)


func _on_ended(_w: int) -> void:
	# a scripted battle never ends: keep the simulation running for the camera
	push_warning("CINEMA battle_ended fired (winner %d); resuming" % _w)
	Game.running = true
	Game.winner = -1


## Scouting: --dump-terrain <abs path stem> writes <stem>.f32 (heights, 4 m grid, rows along z),
## <stem>_w.f32 (water depth), <stem>_s.u8 (surface code) and <stem>.json (grid, slots, codes).
func _dump_terrain(stem: String) -> void:
	var half := Game.terrain.map_size * 0.5
	var cell := 4.0
	var n := int(Game.terrain.map_size / cell)
	var h := PackedFloat32Array()
	var w := PackedFloat32Array()
	var su := PackedByteArray()
	h.resize(n * n)
	w.resize(n * n)
	su.resize(n * n)
	var codes := {&"grass": 0, &"dry": 1, &"sand": 2, &"rock": 3, &"dirt": 4, &"road": 5, &"mud": 6, &"water": 7, &"field": 8}
	for j in n:
		var z := -half + (j + 0.5) * cell
		for i in n:
			var x := -half + (i + 0.5) * cell
			h[j * n + i] = Game.terrain.height(x, z)
			w[j * n + i] = Game.terrain.water_depth(x, z)
			su[j * n + i] = int(codes.get(Game.terrain.surface(x, z), 9))
	var f := FileAccess.open(stem + ".f32", FileAccess.WRITE)
	f.store_buffer(h.to_byte_array())
	f = FileAccess.open(stem + "_w.f32", FileAccess.WRITE)
	f.store_buffer(w.to_byte_array())
	f = FileAccess.open(stem + "_s.u8", FileAccess.WRITE)
	f.store_buffer(su)
	var slots := []
	for sl in Game.terrain.start_slots():
		slots.append([sl.pos.x, sl.pos.z])
	var keeps := []
	if Game.economy:
		for b in Game.economy.buildings:
			keeps.append([String(b.type), b.pos.x, b.pos.z])
	f = FileAccess.open(stem + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"n": n, "cell": cell, "half": half, "slots": slots, "buildings": keeps, "codes": codes}))
	print("CINEMA dumped terrain %dx%d -> %s" % [n, n, stem])
