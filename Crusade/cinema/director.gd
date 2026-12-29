extends Node
## Shot runner. One sequence per process: setup actions, a fast pre-roll, then each shot:
##   pre actions -> wait (gap: black, fast-forwarded, not used) -> settle frames -> record.
## Every rendered frame is written by Movie Maker; the director logs which frames belong to which
## shot (cuts.json), and Workflows/Trailer/assemble.py cuts the film from that list. A magenta
## one-frame flash at the start and end lines the PNG numbering up with the logged frames.
##
## Shot keys: "name", "dur" (s of film), "pre": [actions], "wait": cond, "ff" (gap speed, <= 2),
##   "sync": {"event": key | "cond": cond, "lead": s, "tail": s, "max": s}, "cam": move,
##   "speed": [[t, scale], ...] (t from the cut start, or from the sync event), "actions":
##   [{"at": s, "do": ...} | {"at_sync": s, ...}], "title": spec | [specs], "fade_in"/"fade_out": s,
##   "grade": {...}, "settle": frames.
## Conditions: {"time": s} | {"near": [anchor, anchor], "lt": m} | {"far": [a, b], "gt": m} |
##   {"event": key} (a new one since the shot began) | {"docked": reg} | {"deployed": reg} |
##   {"dead": bld} | {"engaged": reg}, each with optional "max" (game seconds).

enum St { BOOT, SETUP, PREROLL, PRE, WAIT, SETTLE, RECORD, END }

const FPS := 30.0
const DT := 1.0 / 30.0

var seq: Dictionary
var stage
var rig
var overlay
var out_dir := ""
var from_shot := 0
var to_shot := 9999
var stills := ""             ## dir: save a still at the middle of each shot (tests without Movie Maker)
var capture := ""            ## dir: write every recorded frame as <process frame>.png (the film's frames)

var _cap_frame := -1
var _saving := 0
var _save_lock := Mutex.new()

var _st := St.BOOT
var _i := -1
var _shot: Dictionary = {}
var _t := 0.0                ## real seconds in the current state
var _gt0 := 0.0              ## game time when the state began
var _frames := 0
var _rec_frames := 0
var _sync_frame := -1
var _sync_snap := 0
var _pending: Array = []
var _cuts: Array = []
var _flash := []
var _cur := {}
var _still_done := false
var _end_t := 0
var _rules: Array = []       ## [{"on": event key, "do": ..., "n": seen count, "once": bool}]


func _init() -> void:
	name = "Director"
	process_priority = 5


func start() -> void:
	_st = St.BOOT
	_t = 0.0
	if capture != "":
		DirAccess.make_dir_recursive_absolute(capture)
		RenderingServer.frame_post_draw.connect(_on_post_draw)


## Movie Maker records the window at the project's override size, so the film frames are read back
## here at the viewport's real size after each frame is drawn and written by worker threads.
func _on_post_draw() -> void:
	if _cap_frame != Engine.get_process_frames():
		return
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return
	var path := capture.path_join("%06d.png" % _cap_frame)
	_save_lock.lock()
	_saving += 1
	_save_lock.unlock()
	WorkerThreadPool.add_task(_save_frame.bind(img, path))


func _save_frame(img: Image, path: String) -> void:
	img.convert(Image.FORMAT_RGB8)
	img.save_png(path)
	_save_lock.lock()
	_saving -= 1
	_save_lock.unlock()


func pending_saves() -> int:
	_save_lock.lock()
	var n := _saving
	_save_lock.unlock()
	return n


func _process(_delta: float) -> void:
	_frames += 1
	overlay.advance(DT)
	if not _rules.is_empty():
		_run_rules()
	match _st:
		St.BOOT:
			overlay.set_fade(1.0)
			if _frames == 3:
				overlay.set_flash(true)
				_flash.append(Engine.get_process_frames())
				_cap_frame = Engine.get_process_frames()
			elif _frames == 4:
				overlay.set_flash(false)
				_st = St.SETUP
		St.SETUP:
			overlay.set_grade(seq.get("grade", {}))
			for a in seq.get("setup", []):
				stage.run_action(a)
			for r in seq.get("rules", []):
				_add_rule(r)
			_gt0 = Game.time
			_st = St.PREROLL
			Engine.time_scale = 2.0
		St.PREROLL:
			overlay.set_fade(1.0)
			if Game.time - _gt0 >= float(seq.get("preroll", 4.0)):
				Engine.time_scale = 1.0
				_next_shot()
		St.PRE:
			_begin_shot()
		St.WAIT:
			overlay.set_fade(1.0)
			_t += DT
			var w: Dictionary = _shot.get("wait", {})
			var skip := _i < from_shot
			if _cond(w) or (w.has("max") and Game.time - _gt0 > float(w.max)) or (skip and Game.time - _gt0 > float(w.get("max", 30.0))):
				Engine.time_scale = 1.0
				_enter_settle()
		St.SETTLE:
			_t += 1.0
			rig.advance(0.0, 1.0)
			overlay.set_fade(1.0)
			if _t >= float(_shot.get("settle", 3)):
				_enter_record()
		St.RECORD:
			_record_frame()
		St.END:
			_end_t += 1
			if _end_t == 2:
				overlay.set_flash(true)
				_flash.append(Engine.get_process_frames())
				_cap_frame = Engine.get_process_frames()
			elif _end_t == 3:
				overlay.set_flash(false)
				_write_cuts()
			elif _end_t > 6 and pending_saves() == 0:
				print("CINEMA_DONE ", seq.get("name", ""))
				get_tree().quit(0)


# -----------------------------------------------------------------------------
func _add_rule(r: Dictionary) -> void:
	var e: Dictionary = r.duplicate()
	e["n"] = stage.event_count(String(r.on))
	_rules.append(e)


func _run_rules() -> void:
	var keep: Array = []
	for r in _rules:
		var c: int = stage.event_count(String(r.on))
		var fired := false
		while int(r.n) < c:
			r.n = int(r.n) + 1
			stage.run_action(r)
			fired = true
		if not (fired and bool(r.get("once", true))):
			keep.append(r)
	_rules = keep


func _next_shot() -> void:
	_i += 1
	var shots: Array = seq.get("shots", [])
	if _i >= shots.size() or _i > to_shot:
		_st = St.END
		Engine.time_scale = 1.0
		overlay.set_fade(1.0)
		overlay.clear_titles()
		return
	_shot = shots[_i]
	_st = St.PRE


func _begin_shot() -> void:
	for a in _shot.get("pre", []):
		stage.run_action(a)
	for r in _shot.get("on", []):
		_add_rule(r)
	_gt0 = Game.time
	_t = 0.0
	_sync_snap = 0
	var sy: Dictionary = _shot.get("sync", {})
	if sy.has("event"):
		_sync_snap = stage.event_count(String(sy.event))
	var w: Dictionary = _shot.get("wait", {})
	if w.has("event"):
		_sync_snap = stage.event_count(String(w.event)) if not sy.has("event") else _sync_snap
		_shot["_wait_snap"] = stage.event_count(String(w.event))
	if not w.is_empty() or _i < from_shot:
		_st = St.WAIT
		Engine.time_scale = clampf(float(_shot.get("ff", 2.0)), 0.25, 3.0)
	else:
		_enter_settle()


func _enter_settle() -> void:
	_st = St.SETTLE
	_t = 0.0
	rig.set_move(_shot.get("cam", {}), float(_shot.get("dur", 4.0)))
	var g: Dictionary = seq.get("grade", {}).duplicate()
	g.merge(_shot.get("grade", {}), true)
	overlay.set_grade(g)


func _enter_record() -> void:
	_st = St.RECORD
	_t = 0.0
	_rec_frames = 0
	_sync_frame = -1
	_still_done = false
	# sync on the next occurrence after the cut starts (one during the black wait has no lead-in)
	var sy0: Dictionary = _shot.get("sync", {})
	if sy0.has("event"):
		_sync_snap = stage.event_count(String(sy0.event))
	_pending = []
	for a in _shot.get("actions", []):
		_pending.append(a.duplicate())
	var titles = _shot.get("title", [])
	if titles is Dictionary:
		titles = [titles]
	for tt in titles:
		_pending.append({"at": float(tt.get("at", 0.0)), "do": "_title", "spec": tt})
	_cur = {"name": _shot.get("name", "shot%d" % _i), "index": _i, "first": Engine.get_process_frames(),
		"dur": float(_shot.get("dur", 4.0)), "sync": _shot.get("sync", {}).duplicate(), "sfx_db": _shot.get("sfx_db", 0.0),
		"skip": _i < from_shot}
	print("CINEMA shot %d %s frame=%d t=%.1f" % [_i, _cur.name, _cur.first, Game.time])


func _record_frame() -> void:
	var f := Engine.get_process_frames()
	if _rec_frames == 0:
		_cur["first"] = f
	if not bool(_cur.get("skip", false)):
		_cap_frame = f
	# keep the frame writers from falling far behind (memory)
	while capture != "" and pending_saves() > 48:
		OS.delay_msec(5)
	var sy: Dictionary = _shot.get("sync", {})
	var dur := float(_shot.get("dur", 4.0))
	# sync detection
	if not sy.is_empty() and _sync_frame < 0:
		var hit := false
		if sy.has("event"):
			hit = stage.event_count(String(sy.event)) > _sync_snap
		elif sy.has("cond"):
			hit = _cond(sy.cond)
		if hit:
			_sync_frame = f
			print("CINEMA   sync %s at frame %d (+%.2fs)" % [sy.get("event", "cond"), f, _t])
	# time keys
	var t_cut := _t
	var t_rel := _t if sy.is_empty() else (INF * -1.0 if _sync_frame < 0 else (f - _sync_frame) / FPS)
	var sp := _speed(t_rel)
	if bool(_cur.get("skip", false)):
		sp = 1.0
	Engine.time_scale = sp
	# actions
	var keep: Array = []
	for a in _pending:
		var due := false
		if a.has("at_sync"):
			due = _sync_frame >= 0 and t_rel >= float(a.at_sync)
		else:
			due = t_cut >= float(a.get("at", 0.0))
		if due:
			if String(a.get("do", "")) == "_title":
				overlay.show_title(a.spec)
			else:
				stage.run_action(a)
		else:
			keep.append(a)
	_pending = keep
	# fades (timed shots)
	var fade := 0.0
	var fi := float(_shot.get("fade_in", 0.0))
	var fo := float(_shot.get("fade_out", 0.0))
	if sy.is_empty():
		if fi > 0.0:
			fade = maxf(fade, 1.0 - clampf(t_cut / fi, 0.0, 1.0))
		if fo > 0.0:
			fade = maxf(fade, 1.0 - clampf((dur - t_cut - DT) / fo, 0.0, 1.0))
	overlay.set_fade(1.0 if bool(_cur.get("skip", false)) else fade)
	rig.advance(DT, sp)
	# stills for review
	if stills != "" and not _still_done and not bool(_cur.get("skip", false)) and ((sy.is_empty() and t_cut >= dur * 0.5) or (_sync_frame >= 0 and t_rel >= 0.4)):
		_still_done = true
		_save_still.call_deferred(stills.path_join("%02d_%s.png" % [_i, String(_cur.name).validate_filename()]))
	_t += DT
	_rec_frames += 1
	var done := false
	if sy.is_empty():
		done = _t >= dur - DT * 0.5
	else:
		if _sync_frame >= 0:
			done = (f - _sync_frame) / FPS >= float(sy.get("tail", dur * 0.6))
		done = done or _t >= float(sy.get("max", 25.0))
	if done:
		_cur["last"] = f
		_cur["sync_frame"] = _sync_frame
		if not sy.is_empty():
			var lead := float(sy.get("lead", dur * 0.4))
			if _sync_frame >= 0:
				_cur["in"] = maxi(int(_cur.first), _sync_frame - int(round(lead * FPS)))
			else:
				_cur["in"] = maxi(int(_cur.first), f - int(round(dur * FPS)) + 1)
				push_warning("CINEMA shot %s: sync never happened" % _cur.name)
			_cur["out"] = f
		else:
			_cur["in"] = int(_cur.first)
			_cur["out"] = f
		_cuts.append(_cur)
		print("CINEMA   cut %s in=%d out=%d (%.2fs)" % [_cur.name, _cur["in"], _cur["out"], (_cur["out"] - _cur["in"] + 1) / FPS])
		if bool(_shot.get("clear_titles", false)):
			overlay.clear_titles()
		_next_shot()


func _speed(t_rel: float) -> float:
	var keys: Array = _shot.get("speed", [])
	if keys.is_empty():
		return 1.0
	if t_rel <= float(keys[0][0]):
		return float(keys[0][1])
	for k in range(1, keys.size()):
		if t_rel <= float(keys[k][0]):
			var a: Array = keys[k - 1]
			var b: Array = keys[k]
			var u := (t_rel - float(a[0])) / maxf(0.001, float(b[0]) - float(a[0]))
			return lerpf(float(a[1]), float(b[1]), smoothstep(0.0, 1.0, u))
	return float(keys[keys.size() - 1][1])


func _cond(c: Dictionary) -> bool:
	if c.is_empty():
		return true
	if c.has("time"):
		return Game.time - _gt0 >= float(c.time)
	if c.has("near"):
		var a: Vector3 = stage.pos(c.near[0])
		var b: Vector3 = stage.pos(c.near[1])
		return Vector2(a.x - b.x, a.z - b.z).length() < float(c.lt)
	if c.has("far"):
		var a: Vector3 = stage.pos(c.far[0])
		var b: Vector3 = stage.pos(c.far[1])
		return Vector2(a.x - b.x, a.z - b.z).length() > float(c.gt)
	if c.has("event"):
		return stage.event_count(String(c.event)) > int(_shot.get("_wait_snap", 0))
	if c.has("docked"):
		var r: Regiment = stage.reg(String(c.docked))
		return r != null and r.siege_engine != null and r.siege_engine.docked
	if c.has("deployed"):
		var r: Regiment = stage.reg(String(c.deployed))
		return r != null and r.siege_engine != null and r.siege_engine.deployed
	if c.has("dead"):
		var b: Building = stage.blds.get(String(c.dead), null)
		return b == null or not b.alive
	if c.has("engaged"):
		var r: Regiment = stage.reg(String(c.engaged))
		return r != null and r.engaged
	return true


func _save_still(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		img.save_png(path)
		print("CINEMA still ", path)


func _write_cuts() -> void:
	if out_dir == "":
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var data := {"seq": seq.get("name", ""), "fps": FPS, "flash": _flash, "shots": _cuts, "frames": capture,
		"music": seq.get("music", {}), "order": seq.get("order", 0)}
	var f := FileAccess.open(out_dir.path_join("cuts.json"), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data, "  "))
		print("CINEMA cuts -> ", out_dir.path_join("cuts.json"))
