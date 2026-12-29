extends Node3D
## Terrain renderer + collision for the world module.
## - 128 m chunks; each chunk has 4 MeshInstance3Ds sharing LOD grid meshes (1/2/4/8 m)
##   switched by visibility ranges; skirts hide LOD cracks. Heights are displaced on the GPU
##   from an R32F 1 m height texture (texelFetch), so edits only re-upload textures.
## - Collision: one StaticBody3D (layer 1) with a HeightMapShape3D (129x129, 1 m) per chunk.
## - Outer ring: CPU mesh from the coarse 4 m grid covering the 640 m margin + far horizon.

const GroundTextures = preload("res://world/render/ground_textures.gd")
const Gen = preload("res://world/gen/terrain_gen.gd")
const SHADER = preload("res://world/shaders/terrain.gdshader")
const CH := 128
const STEPS := [1, 2, 4, 8]
const SKIRT := [2.0, 4.0, 8.0, 16.0]
const RANGES := [0.0, 210.0, 470.0, 1000.0, 0.0]

var gen: Gen
var ground := GroundTextures.new()
var hm_img: Image
var hm_tex: ImageTexture
var ca_img: Image
var cb_img: Image
var ca_tex: ImageTexture
var cb_tex: ImageTexture
var mat: ShaderMaterial
var outer_mat: ShaderMaterial
var lod_meshes: Array[ArrayMesh] = []
var chunks: Array = []          ## per chunk: Array[MeshInstance3D] (4 LODs)
var nch := 0
var body: StaticBody3D
var shapes: Array[HeightMapShape3D] = []
var _dirty_h := false
var _dirty_ctl := 0   ## bit 1: ctl_a changed, bit 2: ctl_b changed
var _dirty_chunks := {}
var _upload_t := 0.0
var timings := {}


func build(p_gen: Gen, quality := 2) -> void:
	gen = p_gen
	name = "Terrain"
	var t0 := Time.get_ticks_msec()
	ground.build(gen.seed)
	timings["ground_tex"] = Time.get_ticks_msec() - t0
	timings["ground_notes"] = ground.notes
	t0 = Time.get_ticks_msec()
	_make_textures()
	_make_materials()
	for k in STEPS.size():
		lod_meshes.append(_grid_mesh(STEPS[k], SKIRT[k]))
	nch = int(gen.size) / CH
	var ranges: Array = RANGES.duplicate()
	if quality <= 1:
		ranges = [0.0, 150.0, 380.0, 800.0, 0.0]
	for cj in nch:
		for ci in nch:
			var lods: Array[MeshInstance3D] = []
			var mm: Vector2 = _chunk_minmax(ci, cj)
			for k in STEPS.size():
				var mi := MeshInstance3D.new()
				mi.mesh = lod_meshes[k]
				mi.material_override = mat
				mi.position = Vector3(-gen.half + ci * CH, 0.0, -gen.half + cj * CH)
				mi.custom_aabb = AABB(Vector3(0.0, mm.x - SKIRT[k] - 1.0, 0.0), Vector3(CH, mm.y - mm.x + SKIRT[k] + 2.0, CH))
				mi.visibility_range_begin = ranges[k]
				mi.visibility_range_end = ranges[k + 1]
				# no margins: with fade disabled Godot uses them as hysteresis, which leaves
				# chunks that start invisible in a gap between two LODs.
				mi.layers = 1
				mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
				add_child(mi)
				lods.append(mi)
			chunks.append(lods)
	timings["meshes"] = Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	_make_collision()
	timings["collision"] = Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	_make_outer()
	timings["outer"] = Time.get_ticks_msec() - t0


func _chunk_minmax(ci: int, cj: int) -> Vector2:
	var k: int = (cj * nch + ci) * 2
	if gen.chunk_minmax.size() > k + 1:
		return Vector2(gen.chunk_minmax[k] - 2.0, gen.chunk_minmax[k + 1] + 2.0)
	return Vector2(-50.0, 200.0)


# -----------------------------------------------------------------------------
# textures & materials
# -----------------------------------------------------------------------------
func _make_textures() -> void:
	hm_img = Image.create_from_data(gen.n, gen.n, false, Image.FORMAT_RF, gen.h.to_byte_array())
	hm_tex = ImageTexture.create_from_image(hm_img)
	ca_img = Image.create_from_data(gen.m, gen.m, false, Image.FORMAT_RGBA8, gen.ctl_a)
	ca_img.generate_mipmaps()
	cb_img = Image.create_from_data(gen.m, gen.m, false, Image.FORMAT_RGBA8, gen.ctl_b)
	cb_img.generate_mipmaps()
	ca_tex = ImageTexture.create_from_image(ca_img)
	cb_tex = ImageTexture.create_from_image(cb_img)


func _make_materials() -> void:
	mat = ShaderMaterial.new()
	mat.shader = SHADER
	_apply_common(mat)
	mat.set_shader_parameter("outer", false)
	outer_mat = ShaderMaterial.new()
	outer_mat.shader = SHADER
	_apply_common(outer_mat)
	outer_mat.set_shader_parameter("outer", true)


func _apply_common(m: ShaderMaterial) -> void:
	m.set_shader_parameter("heightmap", hm_tex)
	m.set_shader_parameter("ctl_a", ca_tex)
	m.set_shader_parameter("ctl_b", cb_tex)
	m.set_shader_parameter("albedo_arr", ground.albedo)
	m.set_shader_parameter("normal_arr", ground.normal)
	m.set_shader_parameter("rough_arr", ground.rough)
	m.set_shader_parameter("macro_noise", ground.macro)
	m.set_shader_parameter("layer_scale", ground.scales)
	m.set_shader_parameter("layer_tint", ground.tints)
	m.set_shader_parameter("map_half", gen.half)
	m.set_shader_parameter("hm_size", float(gen.n))
	m.set_shader_parameter("biome", gen.bid)
	m.set_shader_parameter("water_level", gen.water_level)
	match gen.bid:
		1:
			m.set_shader_parameter("saturation", 0.95)
		2:
			m.set_shader_parameter("saturation", 0.95)
		3:
			m.set_shader_parameter("saturation", 0.95)
		4:
			m.set_shader_parameter("saturation", 0.9)
		_:
			m.set_shader_parameter("saturation", 0.92)


# -----------------------------------------------------------------------------
# meshes
# -----------------------------------------------------------------------------
func _grid_mesh(step: int, skirt: float) -> ArrayMesh:
	## Local grid 0..CH with `step` spacing; y = 0 on the surface, -skirt on the skirt ring.
	var k := CH / step
	var w := k + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(w * w)
	for j in w:
		for i in w:
			verts[j * w + i] = Vector3(i * step, 0.0, j * step)
	for j in k:
		for i in k:
			var a := j * w + i
			idx.append_array([a, a + 1, a + w, a + 1, a + w + 1, a + w])
	# skirt ring (perimeter, counter-clockwise walk)
	var ring := PackedInt32Array()
	for i in k:
		ring.append(i)
	for j in k:
		ring.append(j * w + k)
	for i in range(k, 0, -1):
		ring.append(k * w + i)
	for j in range(k, 0, -1):
		ring.append(j * w)
	var base := verts.size()
	for r in ring.size():
		var v := verts[ring[r]]
		verts.append(Vector3(v.x, -skirt, v.z))
	var rc := ring.size()
	for r in rc:
		var t0 := ring[r]
		var t1 := ring[(r + 1) % rc]
		var b0 := base + r
		var b1 := base + (r + 1) % rc
		idx.append_array([t0, t1, b0, t1, b1, b0])
		idx.append_array([t0, b0, t1, t1, b0, b1])
	norms.resize(verts.size())
	norms.fill(Vector3.UP)
	var uvs := PackedVector2Array()
	uvs.resize(verts.size())
	uvs.fill(Vector2(step, 0.0))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh


func _make_outer() -> void:
	## Coarse terrain beyond the playable map (16 m), then a far ring out to the horizon.
	var step := 16.0
	var ext: float = gen.half + gen.MARGIN - 8.0
	var cnt := int(ceil(ext * 2.0 / step)) + 1
	var org := -ext
	var stp := ext * 2.0 / (cnt - 1)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	var index := PackedInt32Array()
	index.resize(cnt * cnt)
	index.fill(-1)
	var inner: float = gen.half - 1.0
	for j in cnt:
		for i in cnt:
			var x := org + i * stp
			var z := org + j * stp
			if absf(x) < inner - stp and absf(z) < inner - stp:
				continue
			var y: float
			if absf(x) <= inner + 0.5 and absf(z) <= inner + 0.5:
				y = gen.height_at(x, z) - 0.6
			else:
				y = gen.coarse_h(x, z)
			index[j * cnt + i] = verts.size()
			verts.append(Vector3(x, y, z))
	for j in cnt - 1:
		for i in cnt - 1:
			var a := index[j * cnt + i]
			var b := index[j * cnt + i + 1]
			var c := index[(j + 1) * cnt + i]
			var d := index[(j + 1) * cnt + i + 1]
			if a < 0 or b < 0 or c < 0 or d < 0:
				continue
			var cx := org + (i + 0.5) * stp
			var cz := org + (j + 0.5) * stp
			if absf(cx) < gen.half and absf(cz) < gen.half:
				continue
			idx.append_array([a, b, c, b, d, c])
	# far rings: scaled copies of the coarse grid's perimeter (same vertex count, so the
	# strips stitch exactly to the grid edge), out to ~5 km under the fog.
	var perim := PackedInt32Array()
	for i in cnt - 1:
		perim.append(index[i])
	for j in cnt - 1:
		perim.append(index[j * cnt + cnt - 1])
	for i in range(cnt - 1, 0, -1):
		perim.append(index[(cnt - 1) * cnt + i])
	for j in range(cnt - 1, 0, -1):
		perim.append(index[j * cnt])
	var nz := FastNoiseLite.new()
	nz.seed = gen.seed + 77
	nz.frequency = 0.0012
	var prev := perim
	var scales := [1.35, 2.0, 3.8]
	for rr in scales.size():
		var cur := PackedInt32Array()
		for s in perim.size():
			var e: Vector3 = verts[perim[s]]
			var dir := Vector2(e.x, e.z)
			var q: Vector2 = dir * float(scales[rr])
			var y: float
			if e.y < gen.water_level + 1.0 and gen.water_level > -500.0:
				y = minf(e.y, gen.water_level - 6.0 - rr * 10.0)
			else:
				var hills := (nz.get_noise_2d(q.x, q.y) * 0.5 + 0.5) * (30.0 + rr * 50.0)
				y = lerpf(e.y, e.y * 0.7 + hills, clampf(0.45 + rr * 0.3, 0.0, 1.0))
			cur.append(verts.size())
			verts.append(Vector3(q.x, y, q.y))
		var pc := perim.size()
		for s in pc:
			var s1 := (s + 1) % pc
			idx.append_array([prev[s], cur[s], prev[s1], prev[s1], cur[s], cur[s1]])
		prev = cur
	norms.resize(verts.size())
	norms.fill(Vector3.ZERO)
	for f in range(0, idx.size(), 3):
		var a := verts[idx[f]]
		var b := verts[idx[f + 1]]
		var c := verts[idx[f + 2]]
		var fn := (c - a).cross(b - a)
		if fn.y < 0.0:
			fn = -fn
		norms[idx[f]] += fn
		norms[idx[f + 1]] += fn
		norms[idx[f + 2]] += fn
	for v in norms.size():
		norms[v] = norms[v].normalized() if norms[v].length_squared() > 0.0 else Vector3.UP
	# make all faces upward (clockwise when seen from above)
	for f in range(0, idx.size(), 3):
		var a := verts[idx[f]]
		var b := verts[idx[f + 1]]
		var c := verts[idx[f + 2]]
		if (b - a).cross(c - a).y > 0.0:
			var tmp := idx[f + 1]
			idx[f + 1] = idx[f + 2]
			idx[f + 2] = tmp
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = "OuterRing"
	mi.mesh = mesh
	mi.material_override = outer_mat
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# -----------------------------------------------------------------------------
# collision
# -----------------------------------------------------------------------------
func _make_collision() -> void:
	body = StaticBody3D.new()
	body.name = "GroundBody"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	for cj in nch:
		for ci in nch:
			var shape := HeightMapShape3D.new()
			shape.map_width = CH + 1
			shape.map_depth = CH + 1
			shape.map_data = _chunk_heights(ci, cj)
			var cs := CollisionShape3D.new()
			cs.shape = shape
			cs.position = Vector3(-gen.half + ci * CH + CH * 0.5, 0.0, -gen.half + cj * CH + CH * 0.5)
			body.add_child(cs)
			shapes.append(shape)


func _chunk_heights(ci: int, cj: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n: int = gen.n
	for j in CH + 1:
		var src: int = (cj * CH + j) * n + ci * CH
		out.append_array(gen.h.slice(src, src + CH + 1))
	return out


# -----------------------------------------------------------------------------
# edits (flatten / craters / burn)
# -----------------------------------------------------------------------------
func heights_changed(x0: int, z0: int, x1: int, z1: int) -> void:
	## Fine-grid index rectangle [x0..x1] x [z0..z1] changed in gen.h.
	_dirty_h = true
	for cj in range(maxi(0, (z0 - 1) / CH), mini(nch - 1, (z1 + 1) / CH) + 1):
		for ci in range(maxi(0, (x0 - 1) / CH), mini(nch - 1, (x1 + 1) / CH) + 1):
			_dirty_chunks[cj * nch + ci] = true
	# collision immediately (gameplay depends on it)
	_flush_collision()


func ctl_changed(which := 3) -> void:
	## which: 1 ctl_a, 2 ctl_b, 3 both (burns only touch ctl_a: skips half the re-upload)
	_dirty_ctl |= which


func _flush_collision() -> void:
	for key in _dirty_chunks:
		var cj: int = key / nch
		var ci: int = key % nch
		shapes[key].map_data = _chunk_heights(ci, cj)
		var mm := _recompute_minmax(ci, cj)
		for k in STEPS.size():
			var mi: MeshInstance3D = chunks[key][k]
			mi.custom_aabb = AABB(Vector3(0.0, mm.x - SKIRT[k] - 1.0, 0.0), Vector3(CH, mm.y - mm.x + SKIRT[k] + 2.0, CH))
	_dirty_chunks.clear()


func _recompute_minmax(ci: int, cj: int) -> Vector2:
	var lo := INF
	var hi := -INF
	var n: int = gen.n
	for j in CH + 1:
		var src: int = (cj * CH + j) * n + ci * CH
		var row: PackedFloat32Array = gen.h.slice(src, src + CH + 1)
		for v in row:
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var k := (cj * nch + ci) * 2
	gen.chunk_minmax[k] = lo
	gen.chunk_minmax[k + 1] = hi
	return Vector2(lo - 2.0, hi + 2.0)


func _process(delta: float) -> void:
	_upload_t -= delta
	_ctl_t -= delta
	# control maps (burns, scorch, aprons): batched to one upload per 0.25 s, the image and its
	# mipmaps (the terrain samples them mipmapped) built on a worker from a copy-on-write
	# snapshot, so the main thread only pays the texture upload
	if _ctl_task >= 0 and WorkerThreadPool.is_task_completed(_ctl_task):
		WorkerThreadPool.wait_for_task_completion(_ctl_task)
		_ctl_task = -1
		for e in _ctl_ready:
			(e[1] as ImageTexture).update(e[0])
		_ctl_ready.clear()
	if _dirty_ctl != 0 and _ctl_t <= 0.0 and _ctl_task < 0:
		_ctl_t = 0.25
		var a: PackedByteArray = gen.ctl_a if _dirty_ctl & 1 else PackedByteArray()
		var b: PackedByteArray = gen.ctl_b if _dirty_ctl & 2 else PackedByteArray()
		_dirty_ctl = 0
		_ctl_task = WorkerThreadPool.add_task(_build_ctl.bind(a, b), false, "terrain control maps")
	if _upload_t > 0.0 or not _dirty_h:
		return
	_upload_t = 0.12
	hm_img.set_data(gen.n, gen.n, false, Image.FORMAT_RF, gen.h.to_byte_array())
	hm_tex.update(hm_img)
	_dirty_h = false


var _ctl_t := 0.0
var _ctl_task := -1
var _ctl_ready: Array = []   ## [Image, ImageTexture] built by _build_ctl (read after the task completes)


func _build_ctl(a: PackedByteArray, b: PackedByteArray) -> void:
	## Worker: mipmapped control-map images from snapshots (empty = unchanged).
	for pair in [[a, ca_tex], [b, cb_tex]]:
		var data: PackedByteArray = pair[0]
		if data.is_empty():
			continue
		var img := Image.create_from_data(gen.m, gen.m, false, Image.FORMAT_RGBA8, data)
		img.generate_mipmaps()
		_ctl_ready.append([img, pair[1]])


func _exit_tree() -> void:
	if _ctl_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_ctl_task)
		_ctl_task = -1
