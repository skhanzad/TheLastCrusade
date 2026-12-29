extends Node3D
## Pre-fractured destruction (ARCHITECTURE.md "Pre-fractured buildings"): <Model>_frac.glb,
## children chunk_<n> (pivot at the centroid, closed meshes, inner faces use `Inner`).
##
## Loading: the .glb is parsed with GLTFDocument on a worker thread (CPU-side arrays; reading
## imported meshes back from the GPU costs ~14 ms a surface). Chunks are merged into one
## ArrayMesh per material (CUSTOM0 = chunk id), each gets a convex hull (26 extreme points,
## shrunk 8%) and a mass from its closed volume. Models are cached for the session; buildings
## queue theirs when placed, so the work is done long before the first stone flies.
## Site (one per damaged building): the merged mesh replaces the GLB model under b.node and is
## drawn by shaders/frac.gdshader from a tiny pose texture. Every chunk has a Jolt RigidBody3D
## (layer 4) that sits frozen (static) while attached, so loose pieces land on what still stands.
##   hit       heavy hits knock 1-3 chunks loose near the impact (holes, spalled corners); pieces
##             left without support fall with them (crumbling crenellations, broken parapets)
##   stage     stage 1 / 2 shed ~5% / 8% more, from the top (merlons, roof tiles); walls breach
##   collapse  a jagged stump stays; the middle implodes; tall towers topple as one mass about a
##             hinge on the weakened side and break up mid-fall; every falling chunk is a rigid
##             body; impacts throw dust, pebbles, sound and shake; a dust wave rolls out
##   settle    still bodies freeze where they lie (static, batched rubble); timber smoulders
## Siege engines and gate doors break into their mesh parts as box bodies.
## Budgets: <= MAX_ACTIVE moving bodies (overflow pieces crumble into particles), <= BODY_BUDGET
## body creations a frame, <= MAX_SITES fractured buildings. In slow motion (Engine.time_scale
## < 1) the physics tick rate is raised while pieces move, so falls stay smooth.

const P := preload("res://fx/particles.gd")
const FRAC_SHADER := preload("res://fx/shaders/frac.gdshader")
const MASONRY_MAT := "res://assets/buildings/look/building.tres"
const INNER_MAT := "res://assets/buildings/look/building_inner.tres"
const LAYER := 1 << 3                ## Debris: moving pieces
const STATIC_LAYER := 1 << 7         ## layer 8: attached and settled pieces (static rubble)
## Moving pieces hit the terrain and the static rubble but not each other: the chunks fill the
## building solidly and their hulls interlock, so piece-on-piece contacts while everything
## falls at once would blast the pile apart. Settled pieces turn static and catch later ones.
const MASK := 1 | STATIC_LAYER
const MAX_ACTIVE := 240
const MAX_SITES := 10
const BODY_BUDGET := 32
const SHUDDER := 0.55
const HULL_SHRINK := 0.92
const DENSITY := [2300.0, 1900.0, 650.0]   ## stone, roof covering, timber / cloth

enum { ATTACHED, LOOSE, SETTLED, GONE, KINEMATIC }


## Per model (cached for the session).
class Model extends RefCounted:
	var path := ""
	var state := 0                      ## 0 queued, 1 parsing, 2 finishing, 3 ready, 4 failed
	var n := 0
	var rest := PackedVector3Array()    ## chunk pivots, model space
	var mn := PackedVector3Array()      ## chunk bounds, chunk-local
	var mx := PackedVector3Array()
	var mass := PackedFloat32Array()
	var kind := PackedByteArray()       ## 0 stone, 1 roof covering, 2 timber / cloth
	var outer := PackedByteArray()      ## 1 = on the outside (has a building-look surface)
	var grounded := PackedByteArray()
	var nb: Array = []                  ## PackedInt32Array of touching chunks, per chunk
	var hull: Array = []                ## PackedVector3Array per chunk (chunk-local, shrunk)
	var shapes: Array = []              ## ConvexPolygonShape3D per chunk
	var surf: Array = []                ## [arrays, inner] per surface until the mesh exists
	var mesh: ArrayMesh
	var mats: Array = []                ## template ShaderMaterial per mesh surface
	var lo := Vector3.ZERO
	var hi := Vector3.ZERO
	var tris := 0
	var parse_ms := 0.0

	func radius(c: int) -> float:
		return (mx[c] - mn[c]).length() * 0.5


## Merged vertex streams of one material (worker thread).
class Acc extends RefCounted:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var tan := PackedFloat32Array()
	var col := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var id := PackedFloat32Array()
	var idx := PackedInt32Array()

	func add(arr: Array, bas: Basis, nbas: Basis, cid: int, pts: PackedVector3Array) -> int:
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nv := verts.size()
		var base := v.size()
		var norms: Variant = arr[Mesh.ARRAY_NORMAL]
		var tans: Variant = arr[Mesh.ARRAY_TANGENT]
		var cols: Variant = arr[Mesh.ARRAY_COLOR]
		var uvs: Variant = arr[Mesh.ARRAY_TEX_UV]
		var uv2s: Variant = arr[Mesh.ARRAY_TEX_UV2]
		var nn: PackedVector3Array = norms if norms is PackedVector3Array else PackedVector3Array()
		var tf: PackedFloat32Array = tans if tans is PackedFloat32Array else PackedFloat32Array()
		var cc: PackedColorArray = cols if cols is PackedColorArray else PackedColorArray()
		var u1: PackedVector2Array = uvs if uvs is PackedVector2Array else PackedVector2Array()
		var u2: PackedVector2Array = uv2s if uv2s is PackedVector2Array else PackedVector2Array()
		var has_n := nn.size() == nv
		var has_t := tf.size() == nv * 4
		var has_c := cc.size() == nv
		var has_uv := u1.size() == nv
		var has_uv2 := u2.size() == nv
		for i in nv:
			var p := bas * verts[i]
			v.append(p)
			pts.append(p)
			nrm.append((nbas * nn[i]).normalized() if has_n else Vector3.UP)
			if has_t:
				var t3 := (bas * Vector3(tf[i * 4], tf[i * 4 + 1], tf[i * 4 + 2])).normalized()
				tan.append(t3.x)
				tan.append(t3.y)
				tan.append(t3.z)
				tan.append(tf[i * 4 + 3])
			else:
				tan.append(1.0)
				tan.append(0.0)
				tan.append(0.0)
				tan.append(1.0)
			col.append(cc[i] if has_c else Color(1, 1, 1, 0))
			uv.append(u1[i] if has_uv else Vector2.ZERO)
			uv2.append(u2[i] if has_uv2 else Vector2.ZERO)
			id.append(float(cid))
		var ix: Variant = arr[Mesh.ARRAY_INDEX]
		if ix is PackedInt32Array and (ix as PackedInt32Array).size() > 0:
			for k in (ix as PackedInt32Array):
				idx.append(base + k)
		else:
			for k in nv:
				idx.append(base + k)
		return nv

	func arrays() -> Array:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = nrm
		a[Mesh.ARRAY_TANGENT] = tan
		a[Mesh.ARRAY_COLOR] = col
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_TEX_UV2] = uv2
		a[Mesh.ARRAY_CUSTOM0] = id
		a[Mesh.ARRAY_INDEX] = idx
		return a


## One fractured building. Packed arrays are only written through these methods (in place).
class Site extends RefCounted:
	var b: Building
	var M: Model
	var mi: MeshInstance3D
	var mats: Array = []
	var scale := Vector3.ONE
	var xf := Transform3D.IDENTITY
	var inv := Transform3D.IDENTITY
	var pose := PackedFloat32Array()
	var img: Image
	var tex: ImageTexture
	var dirty := false
	var st := PackedByteArray()
	var bodies: Array = []
	var shapes: Array = []              ## hulls scaled for stretched wall pieces
	var vprev := PackedVector3Array()
	var still := PackedFloat32Array()
	var t_loose := PackedFloat32Array()
	var loose := PackedInt32Array()
	var exc: Array = []                 ## [chunk, until, [neighbour bodies]]
	var delayed: Array = []             ## [chunk, at]
	var detached := 0
	var born := 0.0
	var foot := 10.0
	var height := 10.0
	var center := Vector3.ZERO          ## footprint centre at ground level, site space
	var dust_col := Color(0.62, 0.56, 0.47, 0.8)
	# collapse
	var col_t := -1.0
	var mode := 0                       ## 0 implode, 1 tower topples, 2 wall falls over
	var hinge := Vector3.ZERO
	var axis := Vector3.RIGHT
	var lever := 10.0
	var theta := 0.0
	var omega := 0.0
	var theta_rel := 0.4
	var sink := 0.0
	var sink_v := 0.0
	var sink_max := 0.0
	var group := PackedInt32Array()
	var fall := PackedInt32Array()
	var fall_at := PackedFloat32Array()
	var cut := PackedInt32Array()
	var group_out := false
	var impacts := 0
	var wave := false
	var settled_t := -1.0
	var embers: Array = []
	var fx_t := 0.0
	var snd_t := 0.0
	var shake_t := 0.0
	var dust_acc := 0.0
	var mound: Node3D
	var mound_y := 0.0
	var burn := 0.0
	var religious := false
	var freed := false
	var slump := PackedByteArray()      ## times a resting piece slid off a too-steep heap
	var moved := PackedByteArray()      ## 1 = has been loose (its pose is no longer the rest pose)
	var stump_h := 0.0
	var cap := 6.0                      ## highest the rubble heap stands (metres above ground)

	func init(m: Model, s: Vector3) -> void:
		M = m
		scale = s
		var n := m.n
		pose.resize(n * 20)
		st.resize(n)
		vprev.resize(n)
		still.resize(n)
		t_loose.resize(n)
		slump.resize(n)
		moved.resize(n)
		bodies.resize(n)
		for c in n:
			var r := m.rest[c] * s
			set_xf(c, Transform3D(Basis.IDENTITY, r))
			var i := (4 * n + c) * 4
			pose[i] = r.x
			pose[i + 1] = r.y
			pose[i + 2] = r.z
			set_look(c, 0.0, 0.0, 0.0, 1.0)
		img = Image.create_from_data(n, 5, false, Image.FORMAT_RGBAF, pose.to_byte_array())
		tex = ImageTexture.create_from_image(img)
		dirty = false
		height = (m.hi.y - maxf(m.lo.y, 0.0)) * s.y
		foot = maxf((m.hi.x - m.lo.x) * s.x, (m.hi.z - m.lo.z) * s.z)
		center = Vector3((m.lo.x + m.hi.x) * 0.5 * s.x, 0.0, (m.lo.z + m.hi.z) * 0.5 * s.z)

	func rest(c: int) -> Vector3:
		return M.rest[c] * scale

	func set_xf(c: int, t: Transform3D) -> void:
		var n := M.n
		var bs := t.basis
		var i := c * 4
		pose[i] = bs.x.x
		pose[i + 1] = bs.y.x
		pose[i + 2] = bs.z.x
		pose[i + 3] = t.origin.x
		i = (n + c) * 4
		pose[i] = bs.x.y
		pose[i + 1] = bs.y.y
		pose[i + 2] = bs.z.y
		pose[i + 3] = t.origin.y
		i = (2 * n + c) * 4
		pose[i] = bs.x.z
		pose[i + 1] = bs.y.z
		pose[i + 2] = bs.z.z
		pose[i + 3] = t.origin.z
		dirty = true

	func get_xf(c: int) -> Transform3D:
		var n := M.n
		var a := c * 4
		var e := (n + c) * 4
		var d := (2 * n + c) * 4
		return Transform3D(Vector3(pose[a], pose[e], pose[d]), Vector3(pose[a + 1], pose[e + 1], pose[d + 1]),
				Vector3(pose[a + 2], pose[e + 2], pose[d + 2]), Vector3(pose[a + 3], pose[e + 3], pose[d + 3]))

	func set_look(c: int, soot: float, dust: float, glow: float, vis: float) -> void:
		var i := (3 * M.n + c) * 4
		pose[i] = soot
		pose[i + 1] = dust
		pose[i + 2] = glow
		pose[i + 3] = vis
		dirty = true

	func add_dust(c: int, a: float) -> void:
		var i := (3 * M.n + c) * 4 + 1
		pose[i] = minf(1.0, pose[i] + a)
		dirty = true

	func add_soot(c: int, a: float) -> void:
		var i := (3 * M.n + c) * 4
		pose[i] = minf(1.0, pose[i] + a)
		dirty = true

	func set_glow(c: int, g: float) -> void:
		pose[(3 * M.n + c) * 4 + 2] = g
		dirty = true

	func set_vis(c: int, v: float) -> void:
		pose[(3 * M.n + c) * 4 + 3] = v
		dirty = true

	func set_state(c: int, v: int) -> void:
		st[c] = v

	func set_fall_at(i: int, v: float) -> void:
		fall_at[i] = v

	func add_cut(c: int) -> void:
		cut.append(c)

	func add_group(c: int) -> void:
		group.append(c)
		st[c] = KINEMATIC

	func add_fall(c: int, at: float) -> void:
		fall.append(c)
		fall_at.append(at)

	func add_loose(c: int, v: Vector3, now: float) -> void:
		loose.append(c)
		st[c] = LOOSE
		moved[c] = 1
		vprev[c] = v
		still[c] = 0.0
		t_loose[c] = now
		detached += 1

	func push(c: int, v: Vector3) -> int:
		vprev[c] = v
		still[c] = 0.0
		slump[c] = slump[c] + 1
		return slump[c]

	## How high a resting piece may sit above the ground here (site space): rubble lies in a
	## heap with a flat top over the footprint and ~40 degree flanks.
	func allowed(lp: Vector3) -> float:
		var d := Vector2(lp.x - center.x, lp.z - center.z).length() - foot * 0.3
		return maxf(cap - maxf(d, 0.0) * 0.8, 0.9)

	func drop_loose(i: int) -> void:
		loose[i] = loose[loose.size() - 1]
		loose.resize(loose.size() - 1)

	## Returns the speed before an impact (a sharp change of velocity), else -1.
	func track(c: int, v: Vector3, calm: bool, dt: float) -> float:
		var pv := vprev[c]
		vprev[c] = v
		still[c] = still[c] + dt if calm else 0.0
		var ps := pv.length()
		if ps > 4.0 and (pv - v).length() > 4.5:
			return ps
		return -1.0

	## Attached chunks that would lose every path to the ground if `extra` broke away.
	func orphans(extra: PackedInt32Array) -> PackedInt32Array:
		var n := M.n
		var mark := PackedByteArray()
		mark.resize(n)
		for c in extra:
			mark[c] = 2
		var stack := PackedInt32Array()
		for c in n:
			if st[c] == ATTACHED and mark[c] == 0 and M.grounded[c] == 1:
				mark[c] = 1
				stack.append(c)
		while stack.size() > 0:
			var c := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var nbs: PackedInt32Array = M.nb[c]
			for d in nbs:
				if mark[d] == 0 and st[d] == ATTACHED:
					mark[d] = 1
					stack.append(d)
		var out := PackedInt32Array()
		for c in n:
			if mark[c] == 0 and st[c] == ATTACHED:
				out.append(c)
		return out

	## Attached outside chunks nearest to p (site space), by distance to their bounds.
	func nearest(p: Vector3, k: int) -> PackedInt32Array:
		var best: Array = []
		for c in M.n:
			if st[c] != ATTACHED or M.outer[c] == 0:
				continue
			var r := rest(c)
			var q := p.clamp(r + M.mn[c] * scale, r + M.mx[c] * scale)
			var rad := M.radius(c)
			best.append([q.distance_squared_to(p) + rad * rad * 2.0, c])
		best.sort_custom(func(a: Array, e: Array) -> bool: return a[0] < e[0])
		var out := PackedInt32Array()
		for i in mini(k, best.size()):
			out.append(best[i][1])
		return out

	func upload() -> void:
		if dirty:
			img.set_data(M.n, 5, false, Image.FORMAT_RGBAF, pose.to_byte_array())
			tex.update(img)
			dirty = false


static var _models := {}             ## frac .glb path -> Model
static var _exists := {}             ## frac .glb path -> bool

var fx: Node3D
var rng := RandomNumberGenerator.new()
var enabled := true
var active := 0                      ## moving (unfrozen) bodies: chunks + parts
var cpu_ms := 0.0
var peak_ms := 0.0
var bodies_total := 0
var _queue: Array[Model] = []
var _job: Model = null
var _job_task := -1
var _job_out := {}
var _final: Array[Model] = []
var _sites: Array[Site] = []
var _by_id := {}                     ## building id -> Site
var _by_node := {}                   ## b.node instance id -> Site
var _pending: Array = []             ## [site, chunk]: static bodies still to build
var _pool: Array[RigidBody3D] = []
var _parts: Array[Dictionary] = []   ## engine / door pieces
var _pmat: PhysicsMaterial
var _noise: Texture2D
var _dirs: Array[Vector3] = []


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 7741
	enabled = not Game.flag("no-frac")
	_noise = fx.textures.get("noise")
	_pmat = PhysicsMaterial.new()
	_pmat.friction = 0.9
	_pmat.bounce = 0.04
	# 13 axes; the hull takes the extreme point at both ends of each (26 directions)
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			for z in [-1, 0, 1]:
				var d := Vector3(x, y, z)
				if d != Vector3.ZERO and (x > 0 or (x == 0 and (y > 0 or (y == 0 and z > 0)))):
					_dirs.append(d.normalized())
	Game.building_placed.connect(_on_placed)


func _exit_tree() -> void:
	if _job_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_job_task)
		_job_task = -1
	# models that never finished are dropped from the cache so the next battle starts over
	for M in _queue:
		_models.erase(M.path)
	if _job:
		_models.erase(_job.path)
	for M in _final:
		_models.erase(M.path)


func site_count() -> int:
	return _sites.size()


func ready_for(b: Building) -> bool:
	return _model_for(b, true) != null


func has_site(b: Building) -> bool:
	return _by_id.has(b.id)


# ---------------------------------------------------------------------------
# models
# ---------------------------------------------------------------------------
func frac_path(b: Building) -> String:
	var p := Defs.building_path(b.type)
	if p == "":
		return ""
	var fp := p.get_basename() + "_frac.glb"
	if not _exists.has(fp):
		_exists[fp] = FileAccess.file_exists(fp)
	return fp if _exists[fp] else ""


func _on_placed(b: Building) -> void:
	if enabled:
		_model_for(b, true)


## Ready model for b (queues the load on first sight), else null.
func _model_for(b: Building, request: bool) -> Model:
	var fp := frac_path(b)
	if fp == "":
		return null
	var M: Model = _models.get(fp)
	if M == null:
		if not request:
			return null
		M = Model.new()
		M.path = fp
		_models[fp] = M
		_queue.append(M)
	return M if M.state == 3 else null


func _pump_models() -> void:
	if _job == null and not _queue.is_empty():
		_job = _queue.pop_front()
		_job.state = 1
		_job_out = {}
		_job_task = WorkerThreadPool.add_task(_parse.bind(_job.path, _job_out), false, "fx frac")
	elif _job != null and WorkerThreadPool.is_task_completed(_job_task):
		WorkerThreadPool.wait_for_task_completion(_job_task)
		_job_task = -1
		if _job_out.has("err"):
			_job.state = 4
			push_warning("frac: %s: %s" % [_job.path, _job_out.err])
		else:
			_take(_job, _job_out)
			_job.state = 2
			_final.append(_job)
		_job = null
		_job_out = {}
	if not _final.is_empty() and _finish_step(_final[0]):
		var M: Model = _final.pop_front()
		M.state = 3
		print("FRAC ready %s chunks=%d tris=%d parse=%.0f ms" % [M.path.get_file(), M.n, M.tris, M.parse_ms])


## Worker thread: parse the glTF, merge the chunks, hulls, masses, contacts.
func _parse(path: String, out: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	var err := doc.append_from_file(path, gs)
	if err != OK:
		out["err"] = "glTF read failed (%d)" % err
		return
	var nodes: Array = gs.get_nodes()
	var meshes: Array = gs.get_meshes()
	var found: Array = []
	for i in nodes.size():
		var gn: GLTFNode = nodes[i]
		if gn.mesh < 0:
			continue
		var nm := ""
		if "original_name" in gn:
			nm = String(gn.get("original_name"))
		if nm == "":
			nm = String(gn.resource_name)
		if not nm.to_lower().begins_with("chunk"):
			continue
		var xf: Transform3D = gn.xform
		var p := gn.parent
		while p >= 0:
			var pn: GLTFNode = nodes[p]
			xf = pn.xform * xf
			p = pn.parent
		found.append([nm.get_slice("_", nm.get_slice_count("_") - 1).to_int(), xf, (meshes[gn.mesh] as GLTFMesh).mesh])
	if found.is_empty():
		out["err"] = "no chunk_<n> meshes"
		return
	found.sort_custom(func(a: Array, e: Array) -> bool: return a[0] < e[0])
	var n := found.size()
	var acc: Array[Acc] = [Acc.new(), Acc.new()]
	var rest := PackedVector3Array()
	var mn := PackedVector3Array()
	var mx := PackedVector3Array()
	var mass := PackedFloat32Array()
	var kind := PackedByteArray()
	var outer := PackedByteArray()
	var hull: Array = []
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	var tris := 0
	for k in n:
		var xf: Transform3D = found[k][1]
		var im: ImporterMesh = found[k][2]
		var bas := xf.basis
		var nbas := bas.inverse().transposed()
		var pts := PackedVector3Array()
		var vol := 0.0
		var cls := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0])
		var has_outer := false
		for si in im.get_surface_count():
			var arr: Array = im.get_surface_arrays(si)
			var mat: Material = im.get_surface_material(si)
			var mname := String(mat.resource_name) if mat else String(im.get_surface_name(si))
			var inner := mname.to_lower().begins_with("inner")
			var tans: Variant = arr[Mesh.ARRAY_TANGENT]
			if not (tans is PackedFloat32Array) or (tans as PackedFloat32Array).is_empty():
				var stool := SurfaceTool.new()
				stool.create_from_arrays(arr)
				stool.generate_tangents()
				arr = stool.commit_to_arrays()
			var first := pts.size()
			acc[1 if inner else 0].add(arr, bas, nbas, k, pts)
			# closed volume (signed tetrahedra) over every surface of the chunk
			var ix: Variant = arr[Mesh.ARRAY_INDEX]
			if ix is PackedInt32Array:
				var ia: PackedInt32Array = ix
				var t := 0
				while t + 2 < ia.size():
					vol += pts[first + ia[t]].dot(pts[first + ia[t + 1]].cross(pts[first + ia[t + 2]]))
					t += 3
				tris += ia.size() / 3
			if not inner:
				has_outer = true
				var u2: Variant = arr[Mesh.ARRAY_TEX_UV2]
				if u2 is PackedVector2Array:
					for q in (u2 as PackedVector2Array):
						cls[clampi(int(q.y + 0.5), 0, 7)] += 1
		var cmin := Vector3(INF, INF, INF)
		var cmax := -cmin
		for q in pts:
			cmin = cmin.min(q)
			cmax = cmax.max(q)
		if pts.is_empty():
			cmin = Vector3.ZERO
			cmax = Vector3.ZERO
		rest.append(xf.origin)
		mn.append(cmin)
		mx.append(cmax)
		lo = lo.min(xf.origin + cmin)
		hi = hi.max(xf.origin + cmax)
		outer.append(1 if has_outer else 0)
		var tot := 0
		for q in cls:
			tot += q
		var kd := 0
		if tot > 0 and float(cls[3] + cls[4]) / tot > 0.4:
			kd = 2
		elif tot > 0 and float(cls[1]) / tot > 0.4:
			kd = 1
		kind.append(kd)
		var box := cmax - cmin
		var v := absf(vol) / 6.0
		if v < box.x * box.y * box.z * 0.05:
			v = box.x * box.y * box.z * 0.35
		mass.append(clampf(v * DENSITY[kd], 30.0, 90000.0))
		hull.append(_hull(pts))
	# contacts: bounds that touch (grown 15 cm)
	var nb: Array = []
	var grounded := PackedByteArray()
	for a in n:
		var la := rest[a] + mn[a] - Vector3.ONE * 0.15
		var ha := rest[a] + mx[a] + Vector3.ONE * 0.15
		var list := PackedInt32Array()
		for e in n:
			if e == a:
				continue
			var le := rest[e] + mn[e]
			var he := rest[e] + mx[e]
			if la.x <= he.x and ha.x >= le.x and la.y <= he.y and ha.y >= le.y and la.z <= he.z and ha.z >= le.z:
				list.append(e)
		nb.append(list)
		grounded.append(1 if rest[a].y + mn[a].y <= lo.y + 0.9 else 0)
	out["n"] = n
	out["rest"] = rest
	out["mn"] = mn
	out["mx"] = mx
	out["mass"] = mass
	out["kind"] = kind
	out["outer"] = outer
	out["grounded"] = grounded
	out["nb"] = nb
	out["hull"] = hull
	out["surf"] = [[acc[0].arrays(), false], [acc[1].arrays(), true]]
	out["lo"] = lo
	out["hi"] = hi
	out["tris"] = tris
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0


## Extreme points along 26 directions (a good hull for a chunk), shrunk toward the pivot.
func _hull(pts: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	if pts.is_empty():
		return out
	var nd := _dirs.size()
	var hi_v := PackedFloat32Array()
	var lo_v := PackedFloat32Array()
	var hi_i := PackedInt32Array()
	var lo_i := PackedInt32Array()
	hi_v.resize(nd)
	lo_v.resize(nd)
	hi_i.resize(nd)
	lo_i.resize(nd)
	hi_v.fill(-INF)
	lo_v.fill(INF)
	for i in pts.size():
		var p := pts[i]
		for d in nd:
			var s := p.dot(_dirs[d])
			if s > hi_v[d]:
				hi_v[d] = s
				hi_i[d] = i
			if s < lo_v[d]:
				lo_v[d] = s
				lo_i[d] = i
	var seen := {}
	for d in nd:
		for i in [hi_i[d], lo_i[d]]:
			if not seen.has(i):
				seen[i] = true
				out.append(pts[i] * HULL_SHRINK)
	return out


func _take(M: Model, o: Dictionary) -> void:
	M.n = o.n
	M.rest = o.rest
	M.mn = o.mn
	M.mx = o.mx
	M.mass = o.mass
	M.kind = o.kind
	M.outer = o.outer
	M.grounded = o.grounded
	M.nb = o.nb
	M.hull = o.hull
	M.surf = o.surf
	M.lo = o.lo
	M.hi = o.hi
	M.tris = o.tris
	M.parse_ms = o.ms


## Main thread, a slice a frame: the merged mesh and materials, then the hull shapes.
func _finish_step(M: Model) -> bool:
	if not M.surf.is_empty():
		# one merged surface a frame (each is a ~1-2 ms upload)
		if M.mesh == null:
			M.mesh = ArrayMesh.new()
		var e: Array = M.surf.pop_front()
		var arr: Array = e[0]
		if not (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
			var src_path := INNER_MAT if e[1] else MASONRY_MAT
			var src: Material = load(src_path) if ResourceLoader.exists(src_path) else null
			M.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			var fm := _frac_mat(src)
			fm.set_shader_parameter("inner_surface", bool(e[1]))
			M.mats.append(fm)
		return false
	var k := M.shapes.size()
	var end := mini(k + 24, M.n)
	while k < end:
		var sh := ConvexPolygonShape3D.new()
		sh.points = M.hull[k]
		M.shapes.append(sh)
		k += 1
	return M.shapes.size() >= M.n


func _frac_mat(src: Material) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FRAC_SHADER
	if src is ShaderMaterial and (src as ShaderMaterial).shader:
		var sm := src as ShaderMaterial
		for u: Dictionary in sm.shader.get_shader_uniform_list():
			var v: Variant = sm.get_shader_parameter(u.name)
			if v != null:
				m.set_shader_parameter(u.name, v)
	m.set_shader_parameter("noise_tex", _noise)
	return m


# ---------------------------------------------------------------------------
# sites
# ---------------------------------------------------------------------------
## The fractured stand-in for b (made on first need when its model is ready), else null.
func _site(b: Building, create := true) -> Site:
	var s: Site = _by_id.get(b.id)
	if s != null or not create or not enabled:
		return s
	if b.node == null or not is_instance_valid(b.node) or not b.node.is_inside_tree() or b.user.has("rts.site"):
		return null
	var model: Node3D = b.user.get("rts.model")
	if model == null or not is_instance_valid(model) or not model.visible:
		return null
	var M := _model_for(b, true)
	if M == null:
		return null
	if _sites.size() >= MAX_SITES and not _retire():
		return null
	s = Site.new()
	s.b = b
	s.init(M, model.scale)
	var mi := MeshInstance3D.new()
	mi.name = "Frac"
	mi.mesh = M.mesh
	mi.set_meta("fx_frac", true)
	model.get_parent().add_child(mi)
	mi.transform = Transform3D(model.transform.basis.orthonormalized(), model.transform.origin)
	for k in M.mats.size():
		var m: ShaderMaterial = (M.mats[k] as ShaderMaterial).duplicate()
		m.set_shader_parameter("pose_tex", s.tex)
		m.set_shader_parameter("site_scale", s.scale)
		mi.set_surface_override_material(k, m)
		s.mats.append(m)
	var lo := M.lo * s.scale
	var hi := M.hi * s.scale
	mi.custom_aabb = AABB(lo, hi - lo).grow(maxf(12.0, (hi - lo).length() * 0.7))
	for src in model.find_children("*", "MeshInstance3D", true, false):
		var tc: Variant = (src as MeshInstance3D).get_instance_shader_parameter(&"team_color")
		if tc != null:
			mi.set_instance_shader_parameter(&"team_color", tc)
			break
	model.visible = false
	s.mi = mi
	s.xf = Transform3D(mi.global_transform.basis.orthonormalized(), mi.global_transform.origin)
	s.inv = s.xf.affine_inverse()
	s.born = Game.time
	s.religious = b.role() in [&"temple", &"wonder"]
	if s.scale != Vector3.ONE:
		for c in M.n:
			var pts: PackedVector3Array = (M.hull[c] as PackedVector3Array).duplicate()
			for i in pts.size():
				pts[i] = pts[i] * s.scale
			var sh := ConvexPolygonShape3D.new()
			sh.points = pts
			s.shapes.append(sh)
	_sites.append(s)
	_by_id[b.id] = s
	_by_node[b.node.get_instance_id()] = s
	for c in M.n:
		_pending.append([s, c])
	# soot and cracks the overlay already showed carry over
	var dch: float = b.fire * 0.6
	set_char(b.node, dch, 0.0)
	return s


## Drop the oldest finished rubble site out of view to make room.
func _retire() -> bool:
	for s in _sites:
		if s.settled_t >= 0.0 and Game.time - s.settled_t > 30.0 and fx.cam_dist(s.xf.origin) > 300.0:
			_free_site(s)
			return true
	return false


func _free_site(s: Site) -> void:
	s.freed = true
	for c in s.M.n:
		var body: RigidBody3D = s.bodies[c]
		if body and is_instance_valid(body):
			if s.st[c] == LOOSE:
				active -= 1
			_recycle(body)
	s.bodies.fill(null)
	if is_instance_valid(s.mi):
		s.mi.queue_free()
	if s.mound and is_instance_valid(s.mound):
		s.mound.position.y = 0.0
	_sites.erase(s)
	_by_id.erase(s.b.id)
	for k in _by_node.keys():
		if _by_node[k] == s:
			_by_node.erase(k)


## The procedural rubble bed (destruction.gd) rises under a fractured collapse.
func set_mound(b: Building, holder: Variant, y0: float) -> void:
	var s: Site = _by_id.get(b.id)
	if s and holder is Node3D:
		s.mound = holder
		s.mound_y = y0


## Soot / cracks on a fractured building (destruction.gd overlay values).
func set_char(node: Node3D, char_v: float, crack_v: float) -> void:
	if node == null:
		return
	var s: Site = _by_node.get(node.get_instance_id())
	if s == null:
		return
	for m: ShaderMaterial in s.mats:
		if char_v >= 0.0:
			m.set_shader_parameter("char_amount", char_v)
		if crack_v >= 0.0:
			m.set_shader_parameter("crack_amount", crack_v)


func _body(s: Site, c: int) -> RigidBody3D:
	var body: RigidBody3D = s.bodies[c]
	if body:
		return body
	var cs: CollisionShape3D
	if _pool.size() > 0:
		body = _pool.pop_back()
		cs = body.get_child(0)
	else:
		body = RigidBody3D.new()
		body.physics_material_override = _pmat
		body.can_sleep = true
		cs = CollisionShape3D.new()
		body.add_child(cs)
	body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	body.freeze = true
	body.collision_layer = 0 if s.st[c] == KINEMATIC else STATIC_LAYER
	body.collision_mask = MASK
	body.linear_damp = 0.05
	body.angular_damp = 0.35
	body.mass = s.M.mass[c]
	cs.shape = s.shapes[c] if not s.shapes.is_empty() else s.M.shapes[c]
	add_child(body)
	body.global_transform = s.xf * s.get_xf(c)
	s.bodies[c] = body
	bodies_total += 1
	return body


func _recycle(body: RigidBody3D) -> void:
	for o in body.get_collision_exceptions():
		body.remove_collision_exception_with(o)
	body.freeze = true
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	if body.get_parent() == self:
		remove_child(body)
	bodies_total -= 1
	if _pool.size() < 400:
		_pool.append(body)
	else:
		body.free()


func _pump_bodies() -> void:
	var k := 0
	while k < BODY_BUDGET and not _pending.is_empty():
		var e: Array = _pending.pop_back()
		var s: Site = e[0]
		var c: int = e[1]
		if s.freed or s.bodies[c] != null or s.st[c] == GONE or s.st[c] == LOOSE:
			continue
		_body(s, c)
		k += 1


## Set chunk c moving (world velocities). Over budget it crumbles into particles instead.
func _release(s: Site, c: int, vel: Vector3, ang: Vector3) -> bool:
	var stc := s.st[c]
	if stc == LOOSE or stc == GONE or stc == SETTLED:
		return false
	if active >= MAX_ACTIVE:
		_crumble(s, c)
		return false
	var body := _body(s, c)
	if stc == KINEMATIC:
		body.global_transform = s.xf * s.get_xf(c)
	body.collision_layer = LAYER
	body.collision_mask = MASK
	# the pieces start interlocked with their neighbours: ignore those for a moment
	var ex: Array = []
	var nbs: PackedInt32Array = s.M.nb[c]
	for d in nbs:
		var ob: RigidBody3D = s.bodies[d]
		if ob:
			body.add_collision_exception_with(ob)
			ex.append(ob)
	if not ex.is_empty():
		s.exc.append([body, Game.time + 0.45, ex])
	body.freeze = false
	body.sleeping = false
	body.linear_velocity = vel
	body.angular_velocity = ang
	s.add_loose(c, vel, Game.time)
	s.add_dust(c, 0.12)
	active += 1
	return true


## A moving piece (loose index k) breaks up: its body goes, dust and stones take its place.
func _shatter(s: Site, c: int, k: int) -> void:
	var body: RigidBody3D = s.bodies[c]
	var p := s.xf * s.get_xf(c).origin
	s.drop_loose(k)
	active -= 1
	if body and is_instance_valid(body):
		_recycle(body)
	s.bodies[c] = null
	_crumble(s, c)
	var r := s.M.radius(c)
	if fx.lod(p, 80.0, 700.0) > 0.0:
		var col := s.dust_col
		col.a = 0.7
		for q in int(clampf(r * 2.0, 3.0, 9.0) * fx.particle_quality):
			var v: Vector3 = fx.rand_dir() * rng.randf_range(1.5, 4.0) + Vector3.UP * rng.randf_range(0.5, 2.0)
			fx.parts.emit(P.DUST, p + fx.rand_dir() * r * 0.5, v, col, rng.randf_range(6.0, 12.0), rng.randf_range(1.5, 3.2), fx.ground_y(p) - 1.0)
		for q in int(clampf(r * 4.0, 6.0, 18.0) * fx.particle_quality):
			var v: Vector3 = fx.rand_dir() * rng.randf_range(2.0, 6.0) + Vector3.UP * rng.randf_range(1.0, 4.0)
			fx.parts.emit(P.CHUNKS, p + fx.rand_dir() * r * 0.5, v, s.dust_col.darkened(rng.randf() * 0.4), rng.randf_range(14.0, 24.0),
					rng.randf_range(0.15, 0.45), fx.ground_y(p) + 0.05, 0.0)


## A piece that cannot get a body: dust and pebbles where it was.
func _crumble(s: Site, c: int) -> void:
	var p := s.xf * s.get_xf(c).origin
	s.set_state(c, GONE)
	s.set_vis(c, 0.0)
	var r := s.M.radius(c)
	if fx.lod(p, 80.0, 700.0) > 0.0:
		fx.impacts.dust(p, clampf(r, 1.0, 4.0), 0.8, &"stone")
		for k in int(clampf(r * 3.0, 3.0, 10.0) * fx.particle_quality):
			fx.parts.emit(P.CHUNKS, p + fx.rand_dir() * r * 0.4, fx.rand_dir() * 2.5 + Vector3.UP, s.dust_col.darkened(rng.randf() * 0.35),
					rng.randf_range(10.0, 18.0), rng.randf_range(0.08, 0.25), fx.ground_y(p) + 0.02, 0.0)


# ---------------------------------------------------------------------------
# damage
# ---------------------------------------------------------------------------
## Heavy hit at p (world): knock loose 1-3 chunks near it, unsupported pieces follow.
func hit(b: Building, p: Vector3, power: float) -> void:
	var hd := p - b.pos
	hd.y = 0.0
	if hd.length() > 0.1:
		b.user["fx.fall_dir"] = hd.normalized()
	var s := _site(b)
	if s == null or s.col_t >= 0.0 or s.detached >= int(s.M.n * 0.14):
		return
	var lp := s.inv * p
	var want := 1 + int(power > 1.8)
	var took := 0
	for c in s.nearest(lp, 6):
		if took >= want:
			break
		if took > 0 and rng.randf() < 0.35:
			continue
		var orph := s.orphans(PackedInt32Array([c]))
		if orph.size() > 3:
			continue
		var out := s.rest(c) - s.center
		out.y = 0.0
		out = out.normalized() if out.length_squared() > 0.01 else Vector3.FORWARD
		var v := out * rng.randf_range(1.5, 4.5) + Vector3.UP * rng.randf_range(0.5, 2.5)
		_release(s, c, s.xf.basis * v, fx.rand_dir() * rng.randf_range(1.0, 4.0))
		for o in orph:
			s.delayed.append([o, Game.time + rng.randf_range(0.08, 0.5)])
		var wp := s.xf * s.rest(c)
		fx.impacts.dust(wp, clampf(s.M.radius(c), 1.2, 4.0), 0.9, &"stone")
		took += 1


## Damage stage 1 / 2: the top sheds merlons and roof covering; walls open a breach.
func stage(b: Building, stg: int) -> void:
	var s := _site(b)
	if s == null or s.col_t >= 0.0 or stg >= 3:
		return
	var M := s.M
	var want := int(ceil(M.n * (0.05 if stg == 1 else 0.08)))
	var hx := 0.0
	var fd: Vector3 = b.user.get("fx.fall_dir", Vector3.ZERO)
	var breach := b.is_wall() and stg == 2 and fd != Vector3.ZERO
	if breach:
		hx = (s.inv.basis * fd).x * s.foot * 0.3
	var scored: Array = []
	for c in M.n:
		if s.st[c] != ATTACHED or M.outer[c] == 0:
			continue
		var r := s.rest(c)
		var sc := r.y / maxf(s.height, 1.0) + rng.randf() * 0.45 + (0.25 if M.kind[c] == 1 else 0.0)
		if breach:
			sc = 1.0 - absf(r.x - hx) / maxf(s.foot * 0.25, 2.0) + rng.randf() * 0.3
		scored.append([sc, c])
	scored.sort_custom(func(a: Array, e: Array) -> bool: return a[0] > e[0])
	var took := 0
	for e: Array in scored:
		if took >= want:
			break
		var c: int = e[1]
		if s.st[c] != ATTACHED:
			continue
		var orph := s.orphans(PackedInt32Array([c]))
		if orph.size() > (8 if breach else 3):
			continue
		var out := s.rest(c) - s.center
		out.y = 0.0
		out = out.normalized() if out.length_squared() > 0.01 else Vector3.FORWARD
		var v := out * rng.randf_range(0.6, 2.2) + Vector3.UP * rng.randf_range(0.0, 1.2)
		_release(s, c, s.xf.basis * v, fx.rand_dir() * rng.randf_range(0.5, 2.5))
		for o in orph:
			s.delayed.append([o, Game.time + rng.randf_range(0.1, 0.7)])
		took += 1
	for c in M.n:
		s.add_dust(c, 0.06 * stg)


# ---------------------------------------------------------------------------
# collapse
# ---------------------------------------------------------------------------
## Bring b down from its fracture. False when it has no ready model (procedural fallback).
func collapse(b: Building) -> bool:
	var s := _site(b)
	if s == null:
		return false
	if s.col_t >= 0.0:
		return true
	var M := s.M
	s.col_t = 0.0
	s.burn = b.fire
	# the fractured mesh outlives the building node
	if s.mi.get_parent() != self:
		s.mi.reparent(self, true)
	for k in _by_node.keys():
		if _by_node[k] == s:
			_by_node.erase(k)
	var H := s.height
	var F := s.foot
	var fd: Vector3 = b.user.get("fx.fall_dir", Vector3.ZERO)
	var ld := s.inv.basis * fd
	ld.y = 0.0
	if ld.length_squared() < 0.01:
		var a := rng.randf() * TAU
		ld = Vector3(cos(a), 0.0, sin(a))
	ld = ld.normalized()
	var stump := H * rng.randf_range(0.12, 0.28)
	var split := stump
	s.mode = 0
	if b.is_wall():
		s.mode = 2
		ld = Vector3(0.0, 0.0, 1.0 if ld.z >= 0.0 else -1.0)
		stump = H * rng.randf_range(0.2, 0.4)
		split = stump
	elif H > 1.25 * F:
		s.mode = 1
		split = lerpf(stump, H, 0.2 if H > 2.0 * F else 0.42)
	s.stump_h = stump
	s.cap = maxf(clampf(H * 0.26, 3.0, 10.0), stump + 2.0)
	var noise := 0.1 * H
	for c in M.n:
		var y := s.rest(c).y
		var thr := stump + rng.randf_range(-noise, noise)
		if y < thr:
			if y > thr - 3.5:
				s.add_cut(c)
			s.add_dust(c, 0.2)
			continue
		if s.st[c] == SETTLED:
			# earlier debris lying on ledges and roofs comes down with what holds it
			var wp := s.xf * s.get_xf(c).origin
			if wp.y - fx.ground_y(wp) < 1.5:
				continue
			y = s.get_xf(c).origin.y
			s.set_state(c, ATTACHED)
			s.add_fall(c, rng.randf_range(0.1, 0.4) + (y - stump) / maxf(H, 1.0) * 0.25)
			continue
		if s.st[c] != ATTACHED:
			continue
		if s.mode != 0 and y > split + rng.randf_range(-0.05, 0.05) * H:
			s.add_group(c)
			var body: RigidBody3D = s.bodies[c]
			if body:
				body.collision_layer = 0
		else:
			s.add_fall(c, rng.randf_range(0.0, 0.3) + (y - stump) / maxf(H, 1.0) * 0.25)
	if not s.group.is_empty():
		var ext := Vector2(absf(ld.x) * F * 0.5, absf(ld.z) * F * 0.5).length()
		if s.mode == 2:
			ext = (M.hi.z - M.lo.z) * s.scale.z * 0.5
		s.hinge = s.center + ld * ext * 0.85 + Vector3.UP * split
		s.axis = Vector3.UP.cross(ld).normalized()
		s.lever = maxf(H - split, 2.0)
		s.theta = 0.0
		s.omega = 0.12 if s.mode == 1 else 0.08
		# the top drops with the middle that gives way under it
		s.sink_max = maxf(split - stump, 0.0) * 0.8
		s.theta_rel = rng.randf_range(0.3, 0.5) if s.mode == 1 else rng.randf_range(0.25, 0.4)
	# moving chunks get their bodies first
	for c in s.fall:
		_pending.append([s, c])
	for c in s.group:
		_pending.append([s, c])
	fx.shake(s.xf.origin, clampf(0.35 + H * 0.02, 0.35, 0.9))
	return true


func _step_collapse(s: Site, dt: float) -> void:
	s.col_t += dt
	var t := s.col_t
	var now := Game.time
	var lodf: float = fx.lod(s.xf.origin, 120.0, 1400.0)
	# the break: grinding, dust jets from the cracks, pebbles trickling
	if t < SHUDDER + 1.2 and not s.cut.is_empty():
		s.dust_acc += dt * (30.0 if t < SHUDDER else 60.0) * maxf(lodf, 0.25) * fx.particle_quality
		var nd := mini(int(s.dust_acc), 12)
		s.dust_acc -= nd
		for k in nd:
			var c := s.cut[rng.randi() % s.cut.size()]
			var lp := s.rest(c)
			var o := lp - s.center
			o.y = 0.0
			o = o.normalized() if o.length_squared() > 0.01 else fx.rand_dir()
			var wp := s.xf * (lp + Vector3.UP * rng.randf_range(0.0, 2.5))
			var v: Vector3 = (s.xf.basis * o) * rng.randf_range(2.0, 7.0) + Vector3.UP * rng.randf_range(0.0, 1.5)
			var col := s.dust_col
			col.a = rng.randf_range(0.5, 0.8)
			fx.parts.emit(P.DUST, wp, v, col, rng.randf_range(7.0, 13.0), rng.randf_range(1.2, 2.6), fx.ground_y(wp) - 1.0)
			if rng.randf() < 0.5:
				fx.parts.emit(P.CHUNKS, wp, v * 0.4 + Vector3.UP * 2.0, s.dust_col.darkened(rng.randf() * 0.4), rng.randf_range(10.0, 18.0),
						rng.randf_range(0.06, 0.2), fx.ground_y(wp) + 0.02, 0.0)
	if t < SHUDDER:
		var a := 0.05 * t / SHUDDER
		for c in s.group:
			s.set_xf(c, Transform3D(Basis.IDENTITY, s.rest(c) + Vector3(rng.randf_range(-a, a), -a * 0.5, rng.randf_range(-a, a))))
		for c in s.fall:
			if s.st[c] == ATTACHED:
				s.set_xf(c, Transform3D(Basis.IDENTITY, s.rest(c) + Vector3(rng.randf_range(-a, a), -a * 0.5, rng.randf_range(-a, a))))
		return
	var tf := t - SHUDDER
	# the middle gives way: near-simultaneous releases, lower first
	for i in s.fall.size():
		var at := s.fall_at[i]
		if at >= 0.0 and tf >= at:
			s.set_fall_at(i, -1.0)
			var c := s.fall[i]
			var r := s.rest(c)
			if s.moved[c] == 0:
				s.set_xf(c, Transform3D(Basis.IDENTITY, r))
			# walls burst and lean out as the floors behind them drop: the higher, the further
			var out := r - s.center
			out.y = 0.0
			out = out.normalized() if out.length_squared() > 0.01 else Vector3.ZERO
			var hk := clampf((r.y - s.stump_h) / maxf(s.height - s.stump_h, 1.0), 0.0, 1.0)
			var v: Vector3 = out * rng.randf_range(0.3, 1.6) * (0.4 + 1.2 * hk) + Vector3.DOWN * rng.randf_range(0.0, 1.5) + fx.rand_dir() * 0.6
			_release(s, c, s.xf.basis * v, fx.rand_dir() * rng.randf_range(0.2, 1.5))
	# the top topples about the hinge like a felled tree, then breaks up
	if not s.group.is_empty() and not s.group_out:
		s.omega += 1.5 * 9.81 / s.lever * sin(s.theta + 0.08) * dt
		s.theta += s.omega * dt
		if s.sink < s.sink_max:
			s.sink_v += 9.81 * 0.75 * dt
			s.sink = minf(s.sink + s.sink_v * dt, s.sink_max)
		var R := Basis(s.axis, s.theta)
		var T := Transform3D(R, s.hinge - R * s.hinge - Vector3.UP * s.sink)
		for c in s.group:
			s.set_xf(c, T * Transform3D(Basis.IDENTITY, s.rest(c)))
		if s.theta >= s.theta_rel or (s.sink_max > 0.5 and s.sink >= s.sink_max):
			s.group_out = true
			var w := s.axis * s.omega
			var down := Vector3.DOWN * (s.sink_v if s.sink < s.sink_max else s.sink_v * 0.3)
			for c in s.group:
				var p := T * s.rest(c)
				var v: Vector3 = w.cross(p - (s.hinge - Vector3.UP * s.sink)) + down + fx.rand_dir() * 0.6
				_release(s, c, s.xf.basis * v, s.xf.basis * (w + fx.rand_dir() * 0.3))
	# debris that came to rest on the building while it stood: nothing holds it up now
	if t < 16.0 and int(t - dt) != int(t):
		fx.destruction.wake_debris(s.xf * s.center, s.foot * 0.8 + 4.0)
	if not s.wave and (s.impacts >= 8 or tf > 2.8):
		s.wave = true
		_dust_wave(s)
	# the rubble bed rises under the dust
	if s.mound and is_instance_valid(s.mound):
		var k2 := clampf((tf - 0.6) / 3.0, 0.0, 1.0)
		s.mound.position.y = lerpf(s.mound_y, 0.0, 1.0 - (1.0 - k2) * (1.0 - k2))
	# dust sliding off the settling rubble
	if s.wave and tf < 22.0 and rng.randf() < dt * 5.0 * maxf(lodf, 0.2):
		var c := rng.randi() % s.M.n
		if s.st[c] == SETTLED or s.st[c] == LOOSE:
			var wp := s.xf * s.get_xf(c).origin
			var col := s.dust_col
			col.a = 0.45
			fx.parts.emit(P.DUST, wp + Vector3.UP * 0.5, fx.rand_dir() * 0.6 + Vector3.UP * 0.4, col, rng.randf_range(6.0, 11.0),
					rng.randf_range(1.0, 2.2), wp.y - 1.0)
	var waiting := not s.group_out and not s.group.is_empty()
	if not waiting:
		for i in s.fall_at.size():
			if s.fall_at[i] >= 0.0:
				waiting = true
				break
	if s.settled_t < 0.0 and not waiting and s.loose.is_empty() and s.delayed.is_empty():
		s.settled_t = now
		var t0 := Time.get_ticks_usec()
		_aftermath(s)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		if ms > 3.0 and Game.flag("bench"):
			print("FXSLOW frac.aftermath %.1f ms" % ms)


func _dust_wave(s: Site) -> void:
	var c := s.xf * s.center
	var lodf: float = fx.lod(c, 150.0, 1600.0)
	if lodf <= 0.0:
		return
	var R := s.foot * 0.55
	var sz := clampf(s.foot / 14.0, 0.8, 2.0)
	var n := int(clampf(s.foot * 3.0, 28.0, 96.0) * maxf(lodf, 0.35) * fx.particle_quality)
	for k in n:
		var a := TAU * k / n + rng.randf_range(-0.12, 0.12)
		var o := Vector3(cos(a), 0.0, sin(a))
		var p := c + o * R * rng.randf_range(0.5, 1.0)
		p.y = fx.ground_y(p) + rng.randf_range(0.6, 3.5)
		var v := o * rng.randf_range(4.0, 11.0) * sz + Vector3.UP * rng.randf_range(0.3, 2.2)
		var col := s.dust_col
		col.a = rng.randf_range(0.6, 0.85)
		fx.parts.emit(P.DUST, p, v, col, rng.randf_range(11.0, 14.0), rng.randf_range(2.6, 4.8) * sz, p.y - 4.0)
	for k in int(n * 0.5):
		var p := c + Vector3(rng.randf_range(-R, R), 0.0, rng.randf_range(-R, R)) * 0.6
		p.y = fx.ground_y(p) + rng.randf_range(2.0, maxf(3.0, s.height * 0.5))
		var v: Vector3 = Vector3.UP * rng.randf_range(1.5, 5.0) + fx.rand_dir() * 1.5
		var col := s.dust_col.lightened(0.05)
		col.a = rng.randf_range(0.5, 0.75)
		fx.parts.emit(P.DUST, p, v, col, rng.randf_range(12.0, 14.0), rng.randf_range(3.0, 5.5) * sz, p.y - 6.0)
	fx.shake(c, clampf(0.5 + s.height * 0.015, 0.5, 1.0))


## After the fall: smouldering timber, a smoke column, the ground fire around the pile.
func _aftermath(s: Site) -> void:
	var M := s.M
	fx.destruction.wake_debris(s.xf * s.center, s.foot * 0.8 + 4.0)
	if Game.flag("frac-debug"):
		for c in M.n:
			var wp := s.xf * s.get_xf(c).origin
			var h: float = wp.y - fx.ground_y(wp)
			if h > 5.0 and s.pose[(3 * M.n + c) * 4 + 3] > 0.0:
				var body: RigidBody3D = s.bodies[c]
				print("FRACDBG high c=%d st=%d h=%.1f r=%.2f kind=%d moved=%d rest_y=%.1f body=%s frz=%s layer=%s" % [c, s.st[c], h, M.radius(c), M.kind[c], s.moved[c], s.rest(c).y,
						body != null, body.freeze if body else false, body.collision_layer if body else -1])
	var c0 := s.xf * s.center
	var wood := 0
	for c in M.n:
		if M.kind[c] == 2:
			wood += 1
	var burning := s.burn > 0.05
	var flames := 0
	if not s.religious:
		var order: Array = []
		for c in M.n:
			if s.st[c] != SETTLED:
				continue
			var pr := (2.0 if M.kind[c] == 2 else (1.0 if M.kind[c] == 1 else 0.0)) + rng.randf()
			if burning or M.kind[c] == 2:
				order.append([pr, c])
		order.sort_custom(func(a: Array, e: Array) -> bool: return a[0] > e[0])
		for e: Array in order:
			if flames >= (10 if burning else 5):
				break
			var c: int = e[1]
			var p := s.xf * s.get_xf(c).origin
			var r := M.radius(c)
			var dur := rng.randf_range(40.0, 120.0)
			s.set_glow(c, 0.9)
			s.add_soot(c, 0.7)
			s.embers.append([c, Game.time + dur])
			fx.wildfire.spot_flame(p + Vector3.UP * 0.2, clampf(r * 0.8, 0.8, 2.4), clampf(r * 0.9, 0.9, 2.6), dur, 0.9)
			flames += 1
	fx.fire.smoke_source(c0 + Vector3.UP * 1.0, s.foot * 0.3, 90.0 if s.religious else 240.0, &"smoulder")
	if burning and not s.religious:
		# the burning ruin: a dense dark column for a few minutes
		fx.fire.smoke_source(c0 + Vector3.UP * 2.0, s.foot * 0.45, 180.0, &"column")
	_rubble_nav(s)
	if (burning or wood > 0) and not s.religious:
		fx.wildfire.ignite_area(c0, s.foot * 0.65, 0.6)


## Rubble thrown beyond the footprint (toppled towers) is slow ground too (economy marks the
## footprint itself): nav weight 3 on the cells under big settled pieces.
func _rubble_nav(s: Site) -> void:
	if Game.nav == null:
		return
	var seen := {}
	for c in s.M.n:
		if s.st[c] != SETTLED or s.M.radius(c) < 0.9:
			continue
		var lp := s.get_xf(c).origin
		var off := lp - s.center
		off.y = 0.0
		if off.length() < s.foot * 0.55:
			continue
		var cell: Vector2i = Game.nav.to_cell(s.xf * lp)
		if seen.has(cell):
			continue
		seen[cell] = true
		for g: AStarGrid2D in Game.nav.grids:
			if g.is_in_boundsv(cell) and not g.is_point_solid(cell) and g.get_point_weight_scale(cell) < 3.0:
				g.set_point_weight_scale(cell, 3.0)
		if Game.sim and Game.sim.get(&"grid"):
			Game.sim.grid.set_ground_rect(Game.nav.cell_center(cell), 1.0, 0.6)   # slow ground for the sim too


func _step_site(s: Site, dt: float) -> void:
	var now := Game.time
	if dt > 0.0:
		if s.col_t >= 0.0:
			_step_collapse(s, dt)
		var i := s.delayed.size() - 1
		while i >= 0:
			var e: Array = s.delayed[i]
			if now >= float(e[1]):
				s.delayed.remove_at(i)
				var c: int = e[0]
				if s.st[c] == ATTACHED:
					var out := s.rest(c) - s.center
					out.y = 0.0
					out = out.normalized() if out.length_squared() > 0.01 else Vector3.ZERO
					_release(s, c, s.xf.basis * (out * rng.randf_range(0.3, 1.5)), fx.rand_dir() * rng.randf_range(0.3, 2.0))
			i -= 1
		i = s.exc.size() - 1
		while i >= 0:
			var e: Array = s.exc[i]
			if now >= float(e[1]):
				s.exc.remove_at(i)
				var body: RigidBody3D = e[0]
				if is_instance_valid(body):
					for ob: RigidBody3D in e[2]:
						if is_instance_valid(ob):
							body.remove_collision_exception_with(ob)
			i -= 1
		if not s.embers.is_empty() and rng.randf() < dt:
			var j := s.embers.size() - 1
			while j >= 0:
				var e: Array = s.embers[j]
				var left := float(e[1]) - now
				if left <= 0.0:
					s.set_glow(e[0], 0.0)
					s.embers.remove_at(j)
				elif left < 20.0:
					s.set_glow(e[0], 0.9 * left / 20.0)
				j -= 1
	# moving pieces: follow the bodies, detect impacts, freeze when still
	var trail := 0
	var lodf: float = fx.lod(s.xf.origin, 150.0, 1400.0)
	var k := s.loose.size() - 1
	while k >= 0:
		var c := s.loose[k]
		var body: RigidBody3D = s.bodies[c]
		if body == null or not is_instance_valid(body):
			s.drop_loose(k)
			s.set_state(c, GONE)
			active -= 1
			k -= 1
			continue
		var gx := body.global_transform
		s.set_xf(c, s.inv * gx)
		if dt > 0.0:
			var v := body.linear_velocity
			var age := now - s.t_loose[c]
			if age < 0.6 and (body.sleeping or body.freeze):
				# a body switched from static to dynamic can come up asleep: wake it with its push
				body.freeze = false
				body.sleeping = false
				body.linear_velocity = s.vprev[c]
				v = s.vprev[c]
			var calm := age > 0.5 and (body.sleeping or (v.length_squared() < 0.05 and body.angular_velocity.length_squared() < 0.1))
			var hit_v := s.track(c, v, calm, dt)
			if hit_v > 0.0:
				_impact(s, c, gx.origin, hit_v)
				# big masonry landing hard from a collapse breaks up into rubble and dust
				if hit_v > 11.0 and s.col_t >= 0.0 and s.M.kind[c] == 0 and s.M.radius(c) > 2.4 and rng.randf() < 0.25:
					_shatter(s, c, k)
					k -= 1
					continue
			elif trail < 3 and v.length_squared() > 25.0 and lodf > 0.0 and rng.randf() < 0.25:
				trail += 1
				var col := s.dust_col
				col.a = 0.4
				fx.parts.emit(P.DUST, gx.origin, v * 0.15, col, rng.randf_range(3.0, 6.0), clampf(s.M.radius(c) * 0.6, 0.6, 2.0), gx.origin.y - 20.0)
				if rng.randf() < 0.5:
					fx.parts.emit(P.CHUNKS, gx.origin, v * 0.8 + fx.rand_dir() * 1.5, s.dust_col.darkened(rng.randf() * 0.4), rng.randf_range(10.0, 16.0),
							rng.randf_range(0.05, 0.16), fx.ground_y(gx.origin) + 0.02, 0.0)
			if s.still[c] > 0.5 or age > 16.0 or gx.origin.y < -400.0:
				if s.col_t >= 0.0 and gx.origin.y > -400.0:
					# no rubble tower: a piece resting above the heap's slope slides off, then breaks up
					var lp := s.inv * gx.origin
					if gx.origin.y - fx.ground_y(gx.origin) > s.allowed(lp) + 0.35 * s.M.radius(c):
						var o := lp - s.center
						o.y = 0.0
						o = o.normalized() if o.length_squared() > 0.01 else Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)).normalized()
						var pv: Vector3 = s.xf.basis * (o * rng.randf_range(2.5, 4.5)) + Vector3.DOWN * 0.5
						if age <= 16.0 and s.push(c, pv) <= 2:
							body.freeze = false
							body.sleeping = false
							body.linear_velocity = pv
							body.angular_velocity = s.xf.basis * (Vector3.UP.cross(o) * rng.randf_range(0.8, 2.0))
						else:
							_shatter(s, c, k)
						k -= 1
						continue
				body.freeze = true
				body.collision_layer = STATIC_LAYER
				s.set_state(c, SETTLED)
				s.drop_loose(k)
				active -= 1
				s.add_dust(c, 0.12)
				if gx.origin.y < fx.ground_y(gx.origin) - 4.0:
					s.set_vis(c, 0.0)
		k -= 1
	s.upload()
	# long after the dust settled the rubble needs no physics
	if s.settled_t >= 0.0 and now - s.settled_t > 45.0 and not s.bodies.is_empty() and s.loose.is_empty():
		for c in s.M.n:
			var body: RigidBody3D = s.bodies[c]
			if body and is_instance_valid(body):
				_recycle(body)
		s.bodies.fill(null)


func _impact(s: Site, c: int, p: Vector3, speed: float) -> void:
	var now := Game.time
	s.impacts += 1
	s.add_dust(c, 0.06)
	if now - s.fx_t < 0.025:
		return
	s.fx_t = now
	var lodf: float = fx.lod(p, 80.0, 1000.0)
	if lodf <= 0.0:
		return
	var M := s.M
	var r := M.radius(c) * maxf(s.scale.x, 1.0)
	var mass := M.mass[c]
	var g: float = fx.ground_y(p)
	var wood := M.kind[c] == 2
	if p.y - g < r + 1.5:
		fx.impacts.dust(p, clampf(r * 1.3, 1.2, 7.0), clampf(speed / 9.0, 0.4, 1.8), &"stone")
	else:
		var col := s.dust_col
		col.a = 0.6
		for j in 3:
			fx.parts.emit(P.DUST, p + fx.rand_dir() * r * 0.4, fx.rand_dir() * 1.5, col, rng.randf_range(5.0, 9.0), clampf(r * 0.7, 0.8, 2.5), g - 1.0)
	var n := int(clampf(r * 4.0, 3.0, 14.0) * lodf * fx.particle_quality)
	for j in n:
		var v: Vector3 = fx.rand_dir() * speed * rng.randf_range(0.1, 0.35) + Vector3.UP * rng.randf_range(1.0, 4.0)
		if wood:
			fx.parts.emit(P.SPLINTERS, p, v, Color(0.36, 0.26, 0.16).darkened(rng.randf() * 0.4), rng.randf_range(10.0, 18.0),
					rng.randf_range(0.06, 0.18), g + 0.02, 0.0)
		else:
			fx.parts.emit(P.CHUNKS, p + fx.rand_dir() * r * 0.3, v, s.dust_col.darkened(rng.randf_range(0.05, 0.45)), rng.randf_range(12.0, 20.0),
					rng.randf_range(0.05, 0.22) * clampf(r * 0.5, 0.7, 1.6), g + 0.02, 0.0)
	if Game.audio and mass > 1200.0 and speed > 5.0 and now - s.snd_t > 0.12:
		s.snd_t = now
		var vol := clampf(-14.0 + log(mass) / log(10.0) * 3.0, -12.0, 4.0)
		Game.audio.play(&"wood_crash" if wood else &"stone_crash", p, vol, rng.randf_range(0.75, 1.05))
	if mass > 6000.0 and speed > 7.0 and now - s.shake_t > 0.3:
		s.shake_t = now
		fx.shake(p, clampf(mass / 50000.0, 0.15, 0.6))


# ---------------------------------------------------------------------------
# siege engines and gate doors: mesh parts as box bodies
# ---------------------------------------------------------------------------
func break_engine(e: SiegeEngine) -> void:
	if not enabled or e == null or e.node == null or not is_instance_valid(e.node):
		return
	if fx.cam_dist(e.pos) > 700.0:
		return
	var biggest: RigidBody3D = null
	var big_v := 0.0
	for n in e.node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if not mi.is_visible_in_tree() or mi.mesh == null:
			continue
		var out := mi.global_position - e.pos
		out.y = 0.0
		out = out.normalized() if out.length_squared() > 0.01 else fx.rand_dir()
		var v := out * rng.randf_range(1.5, 4.5) + Vector3.UP * rng.randf_range(2.0, 5.5)
		var body := _part(mi, v, fx.rand_dir() * rng.randf_range(1.5, 6.0), 520.0)
		if body:
			var sz := mi.get_aabb().size
			if sz.x * sz.y * sz.z > big_v:
				big_v = sz.x * sz.y * sz.z
				biggest = body
	if biggest and e.fire > 0.05:
		fx.fire.start_fire(biggest.global_position, 1.4, clampf(e.fire + 0.3, 0.5, 1.2), rng.randf_range(30.0, 60.0), biggest, &"object")


## Gate destroyed: the doors are torn off and thrown inward.
func doors(b: Building) -> void:
	if not enabled:
		return
	var list: Array = b.user.get("rts.doors", [])
	var fd: Vector3 = b.user.get("fx.fall_dir", Vector3.ZERO)
	var inward := -fd if fd != Vector3.ZERO else b.basis() * Vector3.FORWARD
	for d in list:
		if d == null or not is_instance_valid(d):
			continue
		var mis: Array = []
		if d is MeshInstance3D:
			mis.append(d)
		mis.append_array((d as Node).find_children("*", "MeshInstance3D", true, false))
		for n in mis:
			var mi := n as MeshInstance3D
			if mi.is_visible_in_tree() and mi.mesh:
				_part(mi, inward * rng.randf_range(4.0, 8.0) + Vector3.UP * rng.randf_range(1.0, 3.0),
						fx.rand_dir() * rng.randf_range(0.5, 3.0), 650.0)


func _part(src: MeshInstance3D, v: Vector3, w: Vector3, density: float) -> RigidBody3D:
	if active >= MAX_ACTIVE:
		return null
	var aabb := src.get_aabb()
	var gxf := src.global_transform
	var size := (aabb.size * gxf.basis.get_scale()).abs()
	if size.length() < 0.25:
		return null
	var body := RigidBody3D.new()
	body.collision_layer = LAYER
	body.collision_mask = MASK
	body.physics_material_override = _pmat
	body.angular_damp = 0.4
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = (size * 0.9).max(Vector3(0.08, 0.08, 0.08))
	cs.shape = box
	body.add_child(cs)
	var dup := MeshInstance3D.new()
	dup.mesh = src.mesh
	dup.material_override = src.material_override
	for si in src.mesh.get_surface_count():
		dup.set_surface_override_material(si, src.get_surface_override_material(si))
	var tc: Variant = src.get_instance_shader_parameter(&"team_color")
	if tc != null:
		dup.set_instance_shader_parameter(&"team_color", tc)
	body.add_child(dup)
	body.mass = clampf(size.x * size.y * size.z * density * 0.35, 15.0, 4000.0)
	add_child(body)
	body.global_transform = Transform3D(gxf.basis.orthonormalized(), gxf * aabb.get_center())
	dup.global_transform = gxf
	src.visible = false
	body.linear_velocity = v
	body.angular_velocity = w
	_parts.append({"body": body, "t": 0.0, "still": 0.0, "frozen": false, "y0": 0.0})
	active += 1
	return body


func _step_parts(dt: float) -> void:
	var i := _parts.size() - 1
	while i >= 0:
		var d: Dictionary = _parts[i]
		var body: RigidBody3D = d.body
		if not is_instance_valid(body):
			if not d.frozen:
				active -= 1
			_parts.remove_at(i)
			i -= 1
			continue
		d.t += dt
		if not d.frozen:
			if body.sleeping or (body.linear_velocity.length_squared() < 0.03 and body.angular_velocity.length_squared() < 0.06):
				d.still += dt
			else:
				d.still = 0.0
			if d.still > 0.6 or d.t > 20.0:
				body.freeze = true
				body.collision_layer = STATIC_LAYER
				d.frozen = true
				d.t = 0.0
				d.y0 = body.global_position.y
				active -= 1
		elif d.t > 100.0:
			var p := body.global_position
			p.y = float(d.y0) - (d.t - 100.0) * 0.1
			body.global_position = p
			if d.t > 112.0:
				body.queue_free()
				_parts.remove_at(i)
		i -= 1


# ---------------------------------------------------------------------------
# frame
# ---------------------------------------------------------------------------
func update(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	_pump_models()
	_pump_bodies()
	for s in _sites:
		if not s.freed:
			_step_site(s, dt)
	if dt > 0.0:
		_step_parts(dt)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	cpu_ms = lerpf(cpu_ms, ms, 0.05)
	peak_ms = maxf(peak_ms * 0.995, ms)


func stats() -> Dictionary:
	var ready := 0
	for k in _models:
		if (_models[k] as Model).state == 3:
			ready += 1
	return {"frac_sites": _sites.size(), "frac_active": active, "frac_bodies": bodies_total, "frac_models": ready,
		"frac_ms": cpu_ms, "frac_peak_ms": peak_ms}
