extends Node
## Camera shake (only Camera3D.h_offset / v_offset, never the camera node) and the screen
## blood / pain overlay for the embodied player (CanvasLayer).

const SHADER := preload("res://fx/shaders/screen_blood.gdshader")

var fx: Node3D
var max_offset := 0.45        ## metres of h/v offset at full trauma
var trauma_decay := 1.6       ## per second
var blood_fade := 0.12        ## amount per second

var _trauma := 0.0
var _applied := Vector2.ZERO
var _cam: Camera3D
var _t := 0.0
var _layer: CanvasLayer
var _rect: ColorRect
var _mat: ShaderMaterial
var _amount := 0.0
var _run := 0.0
var _pain := 0.0
var _noise := FastNoiseLite.new()
var _who: Soldier               ## embodied soldier: blood is capped by his missing health


func setup(f: Node3D) -> void:
	fx = f
	_noise.frequency = 2.5
	_noise.seed = 77
	_layer = CanvasLayer.new()
	_layer.layer = 40
	_layer.name = "ScreenBlood"
	add_child(_layer)
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("blood_tex", fx.textures.get("screen_blood"))
	_rect.material = _mat
	_rect.visible = false
	_layer.add_child(_rect)


func on_embodied(_s: Soldier) -> void:
	_who = _s
	if _s == null:
		_amount = 0.0
		_pain = 0.0


func add_blood(amount: float) -> void:
	if amount <= 0.0:
		return
	if _amount < 0.05:
		_mat.set_shader_parameter("seed", 1.0 if randf() < 0.5 else 0.0)
	# light wounds only fleck the edges; the screen fills as health runs out
	var cap := 1.0
	if _who and is_instance_valid(_who) and _who.max_hp > 0.0:
		cap = clampf(0.3 + 0.75 * (1.0 - _who.hp / _who.max_hp), 0.3, 1.0)
	_amount = clampf(_amount + amount, 0.0, maxf(cap, _amount))
	_run = 0.0


func pain(amount: float) -> void:
	_pain = clampf(maxf(_pain, amount), 0.0, 1.0)


func shake(pos: Vector3, strength: float) -> void:
	var d: float = fx.cam_dist(pos)
	var reach := 40.0 + 220.0 * clampf(strength, 0.0, 1.5)
	var f := clampf(1.0 - d / reach, 0.0, 1.0)
	_trauma = clampf(_trauma + strength * f * f, 0.0, 1.0)


func update(real_dt: float) -> void:
	_t += real_dt
	var cam: Camera3D = fx.cam
	# remove our previous offset (and from a camera that is no longer active)
	if _cam and is_instance_valid(_cam) and _applied != Vector2.ZERO:
		_cam.h_offset -= _applied.x
		_cam.v_offset -= _applied.y
	_applied = Vector2.ZERO
	_cam = cam
	if cam and _trauma > 0.001 and not Game.paused:
		var k := _trauma * _trauma * max_offset
		var off := Vector2(_noise.get_noise_2d(_t * 25.0, 0.0), _noise.get_noise_2d(0.0, _t * 25.0)) * k
		cam.h_offset += off.x
		cam.v_offset += off.y
		_applied = off
	_trauma = maxf(0.0, _trauma - trauma_decay * real_dt)
	# screen blood
	if _amount > 0.002 or _pain > 0.002:
		_rect.visible = true
		_run += real_dt
		_amount = maxf(0.0, _amount - blood_fade * real_dt * (0.4 + _amount))
		_pain = maxf(0.0, _pain - 2.5 * real_dt)
		_mat.set_shader_parameter("amount", _amount)
		_mat.set_shader_parameter("run", _run)
		_mat.set_shader_parameter("pain", _pain)
	elif _rect.visible:
		_rect.visible = false
