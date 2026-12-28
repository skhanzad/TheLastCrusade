extends AvatarApi
## Embodiment: take over any soldier and fight in third person (Mount & Blade style)
## while the battle runs on. See avatar/README.md for controls and tuning.
##
## Owns while active: soldier.pos/yaw/vel/anim/state/stamina/knock, the
## "avatar.*" keys in soldier.user, Game.time_scale dips (hit-stop, death slow-mo),
## the mouse mode, and the active camera. Never pauses the simulation.

const Rig = preload("res://avatar/rig.gd")
const Motor = preload("res://avatar/motor.gd")
const Melee = preload("res://avatar/melee.gd")
const Archery = preload("res://avatar/archery.gd")
const CameraRig = preload("res://avatar/camera_rig.gd")
const Hud = preload("res://avatar/hud.gd")
const Weapons = preload("res://avatar/weapons.gd")

const ACTIONS := {
	"avatar_forward": [KEY_W, KEY_UP], "avatar_back": [KEY_S, KEY_DOWN],
	"avatar_left": [KEY_A, KEY_LEFT], "avatar_right": [KEY_D, KEY_RIGHT],
	"avatar_sprint": [KEY_SHIFT], "avatar_jump": [KEY_SPACE],
	"avatar_next": [KEY_TAB], "avatar_exit": [KEY_B, KEY_ESCAPE],
	"avatar_order_follow": [KEY_1], "avatar_order_hold": [KEY_2],
	"avatar_order_charge": [KEY_3], "avatar_order_line": [KEY_4],
	"avatar_shoulder": [KEY_V], "avatar_switch_weapon": [KEY_X],
}
const MOUSE_ACTIONS := {
	"avatar_attack": MOUSE_BUTTON_LEFT, "avatar_block": MOUSE_BUTTON_RIGHT,
	"avatar_zoom_in": MOUSE_BUTTON_WHEEL_UP, "avatar_zoom_out": MOUSE_BUTTON_WHEEL_DOWN,
}

var rig: Rig
var cam: CameraRig
var hud: Hud
var motor := Motor.new()
var melee := Melee.new()
var archery := Archery.new()

# --- loadout ----------------------------------------------------------------
var weapon := {}
var bow := {}
var has_bow := false
var ranged := false

# --- kinematics (authoritative while embodied) -----------------------------
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var body_yaw := 0.0
var y_vel := 0.0
var jump_h := 0.0
var gait := 0                    ## mounted: -1 back, 0 halt, 1 walk, 2 trot, 3 canter, 4 gallop
var speed := 0.0                 ## mounted forward speed (signed)
var loco_speed := 0.0            ## signed ground speed for the rig
var hips_yaw := 0.0
var stunned := 0.0
var sprinting := false
var couched := false

# --- input (polled each frame; the test driver injects real InputEvents) ----
var in_move := Vector2.ZERO
var in_sprint := false
var in_attack := false
var in_block := false
var in_attack_edge := false
var in_jump_edge := false
var in_fwd_edge := false
var in_back_edge := false
var mouse_recent := Vector2.ZERO
var mouse_dir_explicit := false
var indicated_dir := Weapons.RIGHT
var _look := Vector2.ZERO
var _prev := {}

# --- presentation shared with rig/hud ---------------------------------------
var proc_arm_w := 0.0
var proc_pose := {}
var twist_attack := 0.0
var bend_attack := 0.0
var twist_now := 0.0
var windup_amount := 0.0
var dmg_flash := 0.0
var hit_marker_t := 0.0
var hit_marker_kill := false
var flash_msg := ""
var flash_msg_t := 0.0
var kill_feed: Array = []
var kills := 0
var last_order := ""
var _combat_t := -10.0

# --- death ------------------------------------------------------------------
var dead := false
var death_t := 0.0
var killer_name := ""
var _death_clip: StringName = &""
var _death_anim_t := 0.0

# --- regiment orders --------------------------------------------------------
var _follow := false
var _follow_t := 0.0

# --- time scale -------------------------------------------------------------
var _base_ts := 1.0
var _hs_until := 0
var _hs_scale := 1.0
var _slow_until := 0
var _ts_dipped := false

# --- stats (tests) ----------------------------------------------------------
var stats := {"hits_dealt": 0, "damage_dealt": 0.0, "hits_taken": 0, "blocked": 0, "kills": 0}


func start() -> void:
	super.start()
	name = "Avatar"
	_setup_input()
	cam = CameraRig.new()
	cam.name = "AvatarCam"
	add_child(cam)
	rig = Rig.new()
	rig.name = "AvatarBody"
	add_child(rig)
	hud = Hud.new()
	hud.name = "AvatarHud"
	hud.av = self
	hud.visible = false
	add_child(hud)
	Game.soldier_hit.connect(_on_soldier_hit)
	Game.soldier_died.connect(_on_soldier_died)
	Game.blocked.connect(_on_blocked)
	Game.battle_ended.connect(func(_w: int) -> void:
		if is_active() and not dead:
			flash_text("The battle is decided"))
	if Game.flag("avatar-test"):
		var drv: Node = load("res://avatar/test_driver.gd").new()
		drv.name = "AvatarTest"
		drv.set("av", self)
		add_child(drv)


func _setup_input() -> void:
	for a: String in ACTIONS:
		if not InputMap.has_action(a):
			InputMap.add_action(a, 0.2)
			for k: int in ACTIONS[a]:
				var e := InputEventKey.new()
				e.physical_keycode = k
				InputMap.action_add_event(a, e)
	for a: String in MOUSE_ACTIONS:
		if not InputMap.has_action(a):
			InputMap.add_action(a, 0.2)
			var m := InputEventMouseButton.new()
			m.button_index = MOUSE_ACTIONS[a]
			InputMap.action_add_event(a, m)


# ---------------------------------------------------------------------------
# Contract
# ---------------------------------------------------------------------------
func can_embody(s: Soldier) -> bool:
	if s == null or not s.alive or s.faction < 0:
		return false
	if s.state == Soldier.State.GARRISON or (not s.visible and s != soldier):
		return false
	if s.embodied and s != soldier:
		return false
	var pf := Game.player_id()
	return s.faction == pf or Game.flag("autoplay") or Game.flag("avatar-test") or Game.player() == null \
		or not Game.player().is_player


func embody(s: Soldier) -> bool:
	if not can_embody(s):
		return false
	if s == soldier and not dead:
		return true
	var prev_cam := Game.active_camera()
	var was_active := is_active()
	if was_active:
		_leave_body(false)
	else:
		_base_ts = Game.time_scale
	soldier = s
	dead = false
	death_t = 0.0
	killer_name = ""
	s.embodied = true
	s.visible = false
	s.has_goal = false
	s.knock = Vector3.ZERO
	pos = s.pos
	vel = s.vel
	vel.y = 0.0
	body_yaw = s.yaw
	y_vel = 0.0
	jump_h = 0.0
	stunned = 0.0
	hips_yaw = 0.0
	weapon = Weapons.for_soldier(s)
	has_bow = Weapons.has_bow(s)
	bow = Weapons.bow_for(s) if has_bow else {}
	ranged = Weapons.prefers_bow(s)
	melee.reset()
	archery.reset()
	proc_arm_w = 0.0
	proc_pose = {}
	_prev.clear()
	if s.is_mounted():
		var gs := Motor.gait_speeds(s.mount)
		speed = s.vel.length()
		gait = 1
		for i in range(1, gs.size()):
			if speed >= gs[i] * 0.8:
				gait = i - 1
	else:
		speed = 0.0
		gait = 0
	rig.clear()
	rig.build(s)
	_place_rig()
	cam.activate(prev_cam, s.pos, s.yaw, s.is_mounted())
	hud.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.command.set_enabled(false)
	if Game.command.camera:
		Game.command.camera.current = false
	cam.camera.current = true
	_follow = false
	last_order = ""
	Game.embodied_changed.emit(s)
	print("AVATAR embody uid=%d type=%s model=%s mount=%s weapon=%s bow=%s clips=%d mount_clips=%d" % [
		s.uid, s.type, s.model, s.mount, weapon.key, has_bow, rig.clips.size(), rig.mount_clips.size()])
	return true


func release() -> void:
	if not is_active():
		return
	var s := soldier
	_leave_body(true)
	cam.deactivate()
	hud.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_restore_time()
	Game.command.set_enabled(true)
	if s:
		Game.command.focus(s.pos)
	super.release()
	Game.embodied_changed.emit(null)
	print("AVATAR release")


## Hand the body back to the sim (and the crowd renderer).
func _leave_body(_to_command: bool) -> void:
	var s := soldier
	if s == null:
		return
	for k in ["avatar.blocking", "avatar.block_yaw", "avatar.block_arc"]:
		s.user.erase(k)
	s.embodied = false
	s.visible = true
	if s.alive:
		s.vel = Vector3.ZERO
		s.state = Soldier.State.IDLE
		s.play(&"Ride" if s.is_mounted() else &"Idle")
		if s.is_mounted():
			s.play_mount(&"Idle")
	rig.clear()
	soldier = null
	_follow = false


func is_active() -> bool:
	return soldier != null


# ---------------------------------------------------------------------------
# Frame
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	_update_time_scale()
	if soldier == null:
		return
	var t0 := Time.get_ticks_usec()
	_frame(delta)
	stats.cpu_ms = lerpf(float(stats.get("cpu_ms", 0.0)), (Time.get_ticks_usec() - t0) / 1000.0, 0.05)


func _frame(delta: float) -> void:
	var real_dt := minf(delta, 0.1)
	var dt := Game.step(delta)
	if Game.paused:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		cam.update(real_dt, _focus_point())
		hud.tick(real_dt)
		return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.window_is_focused():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_gather_input(real_dt)
	dmg_flash = maxf(0.0, dmg_flash - real_dt * 1.2)
	hit_marker_t = maxf(0.0, hit_marker_t - real_dt)
	flash_msg_t = maxf(0.0, flash_msg_t - real_dt)
	if dead:
		_update_dead(real_dt, dt)
		hud.tick(real_dt)
		return
	if not soldier.alive:
		_begin_death(Vector3.ZERO, soldier.killer)
		return
	cam.look(_look)
	_look = Vector2.ZERO
	stunned = maxf(0.0, stunned - dt)
	if dt > 0.0:
		if soldier.is_mounted():
			couched = weapon.get("lance", false) and not ranged and melee.state == Melee.READY \
				and speed >= Motor.gait_speeds(soldier.mount)[4] * 0.85
			motor.update_mount(self, dt)
		else:
			couched = false
			motor.update_foot(self, dt)
		if ranged:
			archery.update(self, dt)
		else:
			melee.update(self, dt)
		_stamina(dt)
		_orders_tick(dt)
	_write_soldier()
	_drive_rig(dt)
	_place_rig()
	cam.aim = archery.aim if ranged else 0.0
	cam.update(real_dt, _focus_point())
	hud.tick(real_dt)


func _focus_point() -> Vector3:
	if soldier == null:
		return pos
	return Vector3(pos.x, pos.y + jump_h, pos.z)


func _gather_input(real_dt: float) -> void:
	var f := Input.is_action_pressed("avatar_forward")
	var b := Input.is_action_pressed("avatar_back")
	var l := Input.is_action_pressed("avatar_left")
	var r := Input.is_action_pressed("avatar_right")
	in_move = Vector2((1.0 if r else 0.0) - (1.0 if l else 0.0), (1.0 if f else 0.0) - (1.0 if b else 0.0))
	in_sprint = Input.is_action_pressed("avatar_sprint")
	var atk := Input.is_action_pressed("avatar_attack")
	in_block = Input.is_action_pressed("avatar_block")
	var jump := Input.is_action_pressed("avatar_jump")
	in_attack_edge = atk and not _prev.get("atk", false)
	in_jump_edge = jump and not _prev.get("jump", false)
	in_fwd_edge = f and not _prev.get("f", false)
	in_back_edge = b and not _prev.get("b", false)
	in_attack = atk
	_prev["atk"] = atk
	_prev["jump"] = jump
	_prev["f"] = f
	_prev["b"] = b
	mouse_recent *= exp(-real_dt / 0.16)
	if mouse_recent.length() > 6.0:
		mouse_dir_explicit = true
		indicated_dir = _classify(mouse_recent)
	elif melee.state == Melee.READY:
		mouse_dir_explicit = false
		indicated_dir = Weapons.THRUST if weapon.get("thrust_bias", false) else melee.last_dir
	if melee.state in [Melee.WINDUP, Melee.STRIKE, Melee.RECOVER]:
		indicated_dir = melee.dir
	windup_amount = melee.windup_frac(weapon)


func _input(e: InputEvent) -> void:
	if soldier == null:
		return
	if e is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Game.flag("avatar-test")):
		var mm := e as InputEventMouseMotion
		_look += mm.relative
		mouse_recent += mm.relative


func _unhandled_input(e: InputEvent) -> void:
	if soldier == null or e.is_echo():
		return
	if not e.is_pressed():
		return
	var handled := true
	if dead:
		if e.is_action_pressed("avatar_jump"):
			_take_next_man()
		elif e.is_action_pressed("avatar_exit"):
			release()
		else:
			handled = false
	elif e.is_action_pressed("avatar_exit"):
		release()
	elif e.is_action_pressed("avatar_next"):
		_next_in_regiment()
	elif e.is_action_pressed("avatar_order_follow"):
		order(1)
	elif e.is_action_pressed("avatar_order_hold"):
		order(2)
	elif e.is_action_pressed("avatar_order_charge"):
		order(3)
	elif e.is_action_pressed("avatar_order_line"):
		order(4)
	elif e.is_action_pressed("avatar_shoulder"):
		cam.swap_shoulder()
	elif e.is_action_pressed("avatar_switch_weapon"):
		switch_weapon()
	elif e.is_action_pressed("avatar_zoom_in"):
		cam.zoom(-1.0)
	elif e.is_action_pressed("avatar_zoom_out"):
		cam.zoom(1.0)
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


static func _classify(v: Vector2) -> int:
	if absf(v.y) > absf(v.x) * 1.1:
		return Weapons.OVERHEAD if v.y < 0.0 else Weapons.THRUST
	return Weapons.LEFT if v.x < 0.0 else Weapons.RIGHT


func attack_dir_from_mouse(w: Dictionary) -> int:
	if mouse_dir_explicit:
		return _classify(mouse_recent) if mouse_recent.length() > 6.0 else indicated_dir
	if w.get("thrust_bias", false):
		return Weapons.THRUST
	return melee.last_dir


func switch_weapon() -> void:
	if not can_switch_weapon():
		return
	if archery.is_busy() or melee.is_busy():
		return
	ranged = not ranged
	melee.reset()
	archery.reset()
	flash_text("Bow" if ranged else weapon.get("name", "Melee"))


func can_switch_weapon() -> bool:
	return has_bow


func weapon_label() -> String:
	if ranged:
		return String(bow.get("name", "Bow"))
	return String(weapon.get("name", "Weapon")) + ("  +shield" if weapon.get("shield", false) and weapon.key != &"sword_shield" else "")


func busy_slow() -> bool:
	return melee.state == Melee.WINDUP or melee.state == Melee.BLOCK or (ranged and archery.is_busy())


func combat_stance() -> bool:
	return melee.state != Melee.READY or (ranged and (archery.is_busy() or archery.aim > 0.2)) \
		or Game.time - _combat_t < 4.0


## World position the arrow leaves from.
func muzzle() -> Vector3:
	var fwd := Vector3(sin(cam.yaw), 0, cos(cam.yaw))
	var h := 1.5 + jump_h
	if soldier.is_mounted():
		h = rig.seat + 0.75
	return pos + Vector3.UP * h + fwd * 0.6


func _stamina(dt: float) -> void:
	var s := soldier
	var drain := 0.0
	if sprinting and not s.is_mounted():
		drain += 0.075
	if s.is_mounted() and gait >= 4:
		drain += 0.02
	var regen := 0.0
	if drain <= 0.0 and not busy_slow() and melee.state == Melee.READY:
		regen = 0.11 if Vector2(vel.x, vel.z).length() < 2.0 else 0.06
	s.stamina = clampf(s.stamina - drain * dt + regen * dt, 0.0, 1.0)


func _write_soldier() -> void:
	var s := soldier
	s.pos = Vector3(pos.x, pos.y + jump_h, pos.z)
	s.yaw = body_yaw
	s.vel = vel
	s.running = sprinting or (s.is_mounted() and gait >= 3)
	s.airborne = false
	s.has_goal = false
	s.embodied = true
	s.visible = false
	var near := Game.sim.nearest_enemy(pos, s.faction, 3.5) if Engine.get_process_frames() % 6 == 0 else null
	if near:
		_combat_t = Game.time
	if melee.is_busy() or (ranged and archery.is_busy()) or Game.time - _combat_t < 1.0:
		s.state = Soldier.State.SHOOT if ranged else Soldier.State.FIGHT
	elif Vector2(vel.x, vel.z).length() > 0.3:
		s.state = Soldier.State.MOVE
	else:
		s.state = Soldier.State.IDLE
	# render block mirrors what the avatar body shows (fx/audio/ui may read it)
	var clip: StringName
	if s.is_mounted():
		clip = &"Ride"
		if rig.upper_clip != &"" and rig.upper_w > 0.5:
			clip = &"RideShoot" if ranged else &"RideAttack"
		var gs := Motor.gait_speeds(s.mount)
		var a := absf(speed)
		var mclip: StringName = &"Idle"
		if a > 0.25: mclip = &"Walk"
		if a > (gs[2] + gs[3]) * 0.5: mclip = &"Trot"
		if a > (gs[3] + gs[5]) * 0.5: mclip = &"Gallop"
		s.play_mount(mclip, 1.0)
	else:
		var a := absf(loco_speed)
		clip = &"Idle"
		if a > 0.2: clip = &"Walk"
		if a > 2.4: clip = &"Run"
		if melee.state in [Melee.WINDUP, Melee.STRIKE, Melee.RECOVER]:
			clip = Melee.FOOT_CLIPS[melee.dir]
		elif melee.state == Melee.BLOCK:
			clip = &"Block"
		elif ranged and archery.is_busy():
			clip = &"Shoot"
	s.play(clip, 1.0)


func _drive_rig(dt: float) -> void:
	if ranged:
		archery.drive_rig(self, rig, dt)
	else:
		melee.drive_rig(self, rig, dt)
	rig.speed = loco_speed
	rig.mount_speed = speed
	rig.jump_h = jump_h
	if rig.mount_one == &"Rear":
		rig.mount_one_t += dt
		if rig.mount_one_t >= float(rig.mount_clips.get(&"Rear", 1.2)):
			rig.mount_one = &""
	var p := rig.proc
	if p:
		var aim_twist := 0.0
		var aim_pitch := 0.0
		var look_yaw := angle_difference(body_yaw, cam.yaw)
		if soldier.is_mounted():
			# the rider turns in the saddle toward the camera when fighting or shooting
			if combat_stance() or ranged:
				aim_twist = clampf(look_yaw, -1.5, 2.2) * 0.85
		if ranged and (archery.is_busy() or archery.aim > 0.2):
			aim_pitch = -cam.pitch * 0.9
		twist_now = lerpf(twist_now, aim_twist, minf(1.0, dt * 8.0 + 0.001))
		p.twist = twist_now + twist_attack
		p.bend = bend_attack + aim_pitch + (0.12 if soldier.is_mounted() and gait >= 4 else 0.0) \
			+ (0.08 if sprinting else 0.0)
		p.hips_yaw = hips_yaw
		p.head_yaw = clampf(look_yaw - p.twist, -1.1, 1.1) if not (ranged and archery.is_busy()) else 0.0
		p.head_pitch = clampf(-cam.pitch * 0.6, -0.5, 0.6)
		p.arm_w = proc_arm_w
		p.pose = proc_pose
		var lean := 0.0
		if soldier.is_mounted():
			lean = clampf(-in_move.x * absf(speed) * 0.02, -0.18, 0.18)
		p.lean = lean
	rig.update(dt)


func _place_rig() -> void:
	if soldier == null:
		return
	rig.global_transform = Transform3D(Basis(Vector3.UP, body_yaw), pos)


# ---------------------------------------------------------------------------
# Feedback helpers (used by motor/melee/archery)
# ---------------------------------------------------------------------------
func hitstop(duration: float, scale := 0.08) -> void:
	if Game.flag("avatar-no-hitstop"):
		return
	var now := Time.get_ticks_usec()
	if now >= _hs_until:
		_hs_scale = scale
	else:
		_hs_scale = minf(_hs_scale, scale)
	_hs_until = maxi(_hs_until, now + int(duration * 1000000.0))


func punch(amount: float) -> void:
	cam.punch(amount)
	if Game.fx.get_script() == FxApi:
		cam.shake(amount * 0.35)


func hit_marker(killed: bool) -> void:
	hit_marker_t = 0.35
	hit_marker_kill = killed
	_combat_t = Game.time


func flash_text(t: String) -> void:
	flash_msg = t
	flash_msg_t = 2.0


func on_kill(victim: Soldier, how: String) -> void:
	kills += 1
	stats.kills += 1
	var nm: String = victim.def().get("name", String(victim.type))
	if victim.is_leader:
		var hero: bool = victim.def().get("hero", false)
		nm = String(victim.model) if hero else "the standard-bearer of " + (victim.regiment.name if victim.regiment else nm)
	kill_feed.push_front({"text": "You %s %s" % [how, nm], "t": Time.get_ticks_msec() / 1000.0})
	if kill_feed.size() > 6:
		kill_feed.pop_back()


func rear() -> void:
	if rig and rig.mount_has(&"Rear") and not dead:
		rig.mount_one = &"Rear"
		rig.mount_one_t = 0.0
	Game.audio.play(&"horse_neigh", pos)


func _update_time_scale() -> void:
	var now := Time.get_ticks_usec()
	var f := 1.0
	if now < _hs_until:
		f = minf(f, _hs_scale)
	if now < _slow_until:
		f = minf(f, 0.25)
	if f < 1.0:
		if not _ts_dipped:
			_base_ts = Game.time_scale
			_ts_dipped = true
		Game.time_scale = _base_ts * f
	elif _ts_dipped:
		_restore_time()


func _restore_time() -> void:
	if _ts_dipped:
		Game.time_scale = _base_ts
	_ts_dipped = false
	_hs_until = 0
	_slow_until = 0
	_hs_scale = 1.0


# ---------------------------------------------------------------------------
# Signals
# ---------------------------------------------------------------------------
func _on_soldier_hit(s: Soldier, attacker: Soldier, dmg: float, _hit_pos: Vector3, dir: Vector3, kind: StringName) -> void:
	if soldier == null:
		return
	if attacker == soldier and s != soldier:
		stats.hits_dealt += 1
		stats.damage_dealt += dmg
		_combat_t = Game.time
		return
	if s != soldier or dead:
		return
	# baseline sim does not know the avatar guard: honour it here (refund) when stubbed
	var blockable: bool = kind in [&"blade", &"chop", &"blunt", &"pierce"] or (kind in [&"arrow", &"bolt"] and weapon.get("shield", false))
	if Game.sim.get_script() == SimApi and blockable and _guard_covers(dir):
		s.hp = minf(s.max_hp, s.hp + dmg)
		s.stamina = maxf(0.0, s.stamina - 0.05)
		stats.blocked += 1
		melee.on_blocked(self)
		Game.blocked.emit(s, attacker, s.pos + Vector3.UP * 1.3)
		return
	stats.hits_taken += 1
	_combat_t = Game.time
	melee.on_hit(self, dmg)
	if ranged and archery.is_busy() and randf() < clampf(dmg / 20.0, 0.1, 0.9):
		archery.reset()     # a solid hit spoils the draw
	var frac := dmg / maxf(1.0, s.max_hp)
	dmg_flash = minf(1.0, dmg_flash + 0.35 + frac * 2.5)
	Game.fx.screen_blood(clampf(frac * 4.0, 0.15, 1.0))
	Game.fx.shake(s.pos, 0.25 + frac * 2.0)
	cam.punch(0.5 + frac * 3.0)
	if Game.fx.get_script() == FxApi:
		cam.shake(0.25 + frac * 2.0)


func _guard_covers(dir: Vector3) -> bool:
	if not soldier.user.get("avatar.blocking", false):
		return false
	var from := -dir
	from.y = 0.0
	if from.length() < 0.01:
		return true
	var ang := atan2(from.x, from.z)
	var arc: float = soldier.user.get("avatar.block_arc", deg_to_rad(60.0))
	return absf(angle_difference(float(soldier.user.get("avatar.block_yaw", body_yaw)), ang)) <= arc


func _on_blocked(s: Soldier, _attacker: Soldier, _p: Vector3) -> void:
	if soldier != null and s == soldier and not dead:
		if Game.sim.get_script() != SimApi:
			stats.blocked += 1
		melee.on_blocked(self)
		cam.punch(0.3)


func _on_soldier_died(s: Soldier, killer: Soldier, dir: Vector3, _kind: StringName) -> void:
	if soldier != null and s == soldier and not dead:
		_begin_death(dir, killer)


# ---------------------------------------------------------------------------
# Death
# ---------------------------------------------------------------------------
func _begin_death(dir: Vector3, killer: Soldier) -> void:
	dead = true
	death_t = 0.0
	_death_anim_t = 0.0
	killer_name = ""
	if killer:
		killer_name = String(killer.def().get("name", killer.type))
	soldier.user["avatar.blocking"] = false
	melee.reset()
	archery.reset()
	rig.death_dir = dir if dir.length() > 0.01 else -soldier.forward()
	_death_clip = &"Death1" if randf() < 0.5 else &"Death2"
	if not rig.has(_death_clip):
		_death_clip = &"Death1" if rig.has(&"Death1") else &""
	rig.full_clip = _death_clip
	rig.full_w = 1.0
	rig.upper_w = 0.0
	if soldier.is_mounted():
		rig.dismount_visual()
		rig.mount_one = &"Death"
		rig.mount_one_t = 0.0
		speed *= 0.5
	_slow_until = Time.get_ticks_usec() + 1500000
	cam.death_mode = true
	_follow = false
	dmg_flash = 1.0
	print("AVATAR died killer=%s" % killer_name)


func _update_dead(real_dt: float, dt: float) -> void:
	death_t += real_dt
	_death_anim_t += dt
	# the horse stumbles on a little
	if soldier.is_mounted() and absf(speed) > 0.05:
		speed = move_toward(speed, 0.0, dt * 6.0)
		pos += Vector3(sin(body_yaw), 0, cos(body_yaw)) * speed * dt
		pos.y = Game.terrain.height(pos.x, pos.z)
	if jump_h > 0.0:
		y_vel -= Motor.GRAVITY * dt
		jump_h = maxf(0.0, jump_h + y_vel * dt)
	rig.death = clampf(_death_anim_t / 1.1, 0.0, 1.0)
	rig.full_t = _death_anim_t
	rig.mount_one_t = _death_anim_t
	rig.speed = 0.0
	rig.mount_speed = speed
	if rig.proc:
		rig.proc.legs_w = 0.0
		rig.proc.arm_w = 0.0
		rig.proc.twist = 0.0
		rig.proc.bend = 0.0
		rig.proc.head_yaw = 0.0
	rig.update(dt)
	_place_rig()
	cam.update(real_dt, _focus_point())
	if death_t >= 5.0:
		release()


func _take_next_man() -> void:
	var dead_s := soldier
	var next: Soldier = null
	var bd := INF
	if dead_s.regiment:
		for c in dead_s.regiment.soldiers:
			if c != dead_s and c.alive and can_embody(c):
				var d := c.pos.distance_squared_to(dead_s.pos)
				if d < bd:
					bd = d
					next = c
	if next == null:
		for c: Soldier in Game.sim.query(dead_s.pos, 150.0, dead_s.faction):
			if c != dead_s and c.alive and c.regiment and can_embody(c):
				var d := c.pos.distance_squared_to(dead_s.pos)
				if d < bd:
					bd = d
					next = c
	if next == null:
		release()
		return
	_restore_time()
	embody(next)


func _next_in_regiment() -> void:
	var s := soldier
	if s == null or s.regiment == null:
		return
	var list := s.regiment.soldiers
	var i := list.find(s)
	for k in range(1, list.size()):
		var c: Soldier = list[(i + k) % list.size()]
		if c.alive and can_embody(c):
			embody(c)
			return
	flash_text("No one else left in the regiment")


# ---------------------------------------------------------------------------
# Regiment orders (Mount & Blade F-keys on 1-4)
# ---------------------------------------------------------------------------
func order(n: int) -> void:
	var s := soldier
	if s == null or s.regiment == null or dead:
		return
	var r := s.regiment
	var fwd := Vector3(sin(body_yaw), 0, cos(body_yaw))
	match n:
		1:
			_follow = true
			_follow_t = 0.0
			last_order = "Follow me"
			_shout(&"follow")
		2:
			_follow = false
			Game.sim.order_move([r], pos, body_yaw, -1.0, false)
			last_order = "Hold here"
			_shout(&"hold")
		3:
			_follow = false
			var foe := _nearest_enemy_regiment(500.0)
			if foe:
				Game.sim.order_attack([r], foe, true)
				last_order = "Charge"
				var cul := Game.faction(s.faction).culture if Game.faction(s.faction) else &"crusader"
				Game.audio.play(&"war_cry_crusader" if cul == &"crusader" else &"war_cry_sultanate", pos)
				Game.say(Defs.CULTURES.get(cul, {}).get("war_cry", "Charge!"), s.faction, pos, &"order")
			else:
				flash_text("No enemy in sight")
		4:
			_follow = false
			var n_alive := r.alive_count()
			r.files = clampi(int(ceil(n_alive / 2.0)), r.files, 40)
			Game.sim.order_move([r], pos + fwd * 1.5, body_yaw, -1.0, false)
			last_order = "Form line"
			_shout(&"line")
	print("AVATAR order %s regiment=%s" % [last_order, r.name])


func _shout(_kind: StringName) -> void:
	Game.audio.play(&"grunt", pos)


func _orders_tick(dt: float) -> void:
	if not _follow or soldier.regiment == null:
		return
	_follow_t -= dt
	if _follow_t > 0.0:
		return
	_follow_t = 1.0
	var fwd := Vector3(sin(body_yaw), 0, cos(body_yaw))
	var run := Vector2(vel.x, vel.z).length() > 2.0 or (soldier.is_mounted() and gait >= 2)
	Game.sim.order_move([soldier.regiment], pos - fwd * (6.0 if soldier.is_mounted() else 3.5), body_yaw, -1.0, run)


func _nearest_enemy_regiment(max_d: float) -> Regiment:
	var best: Regiment = null
	var bd := max_d
	for r: Regiment in Game.sim.regiments:
		if not Game.enemies(r.faction, soldier.faction) or r.alive_count() == 0:
			continue
		var d := r.center.distance_to(pos)
		if d < bd:
			bd = d
			best = r
	return best
