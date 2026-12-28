extends Node3D
## Measures how many particles emit_particle() can create per frame with the fx particle
## setup: emits a grid of N particles in one frame (or spread over frames), renders them as
## white quads, saves a screenshot; count the dots with fx/tools/count_dots.py.
## tools/godot.sh --resolution 1280x720 res://fx/test/emit_test.tscn -- --n 400 --emitting 1 --ratio 0 --lifetime 3 --amount 4096 --out D:/.../emit.png

const PROCESS := preload("res://fx/shaders/particles_process.gdshader")

var p: GPUParticles3D
var frame := 0
var n := 400
var per_frame := 400
var emitted := 0


func _ready() -> void:
	n = int(_arg("n", "400"))
	per_frame = int(_arg("per-frame", str(n)))
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0, 0, 30)
	cam.current = true
	p = GPUParticles3D.new()
	p.amount = int(_arg("amount", "4096"))
	p.lifetime = float(_arg("lifetime", "3"))
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-100, -100, -100), Vector3(200, 200, 200))
	var pm := ShaderMaterial.new()
	pm.shader = PROCESS
	pm.set_shader_parameter("gravity", 0.0)
	pm.set_shader_parameter("grow", 1.0)
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.35, 0.35)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color.WHITE
	q.material = m
	p.draw_pass_1 = q
	p.emitting = _arg("emitting", "1") == "1"
	p.amount_ratio = float(_arg("ratio", "0"))
	add_child(p)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLACK
	add_child(env)


func _arg(k: String, d: String) -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--" + k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else d


func _process(_delta: float) -> void:
	frame += 1
	if frame >= 5 and emitted < n:
		var k := mini(per_frame, n - emitted)
		for j in k:
			var idx := emitted + j
			var x := float(idx % 40) - 19.5
			var y := float(idx / 40) - 9.5
			p.emit_particle(Transform3D(Basis.IDENTITY, Vector3(x * 0.9, y * 0.9, 0)), Vector3.ZERO, Color.WHITE,
					Color(20.0, 1.0, -1000.0, 0.0), GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_VELOCITY
					| GPUParticles3D.EMIT_FLAG_COLOR | GPUParticles3D.EMIT_FLAG_CUSTOM)
		emitted += k
	if frame == 5 + int(ceil(float(n) / per_frame)) + 20:
		var img := get_viewport().get_texture().get_image()
		img.save_png(_arg("out", "D:/myGame/TheLastCrusade/Crusade/tools/out/fx/emit.png"))
		print("EMIT_TEST n=%d per_frame=%d saved" % [n, per_frame])
		get_tree().quit()
