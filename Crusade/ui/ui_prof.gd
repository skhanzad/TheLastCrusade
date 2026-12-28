extends RefCounted
## Tiny CPU profiler for the UI module. `--ui-prof` prints, every 2 s, the average
## milliseconds per frame spent in each UI component and the total.

static var _acc := {}
static var _frames := 0
static var _t0 := 0
static var enabled := false


static func add(key: StringName, t0: int) -> void:
	if not enabled:
		return
	_acc[key] = float(_acc.get(key, 0.0)) + (Time.get_ticks_usec() - t0)


## Called once per frame by command.gd.
static func frame() -> void:
	if not enabled:
		return
	_frames += 1
	var now := Time.get_ticks_usec()
	if _t0 == 0:
		_t0 = now
	if now - _t0 >= 2000000 and _frames > 0:
		var parts := []
		var total := 0.0
		for k in _acc:
			var ms: float = _acc[k] / 1000.0 / _frames
			total += ms
			parts.append("%s=%.3f" % [k, ms])
		print("UI_PROF total=%.3f ms/frame  %s  soldiers=%d fps=%d" % [total, " ".join(parts),
			Game.sim.soldiers.size() if Game.sim else 0, Engine.get_frames_per_second()])
		_acc.clear()
		_frames = 0
		_t0 = now
