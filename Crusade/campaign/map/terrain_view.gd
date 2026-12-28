extends Node3D
## Campaign terrain: 32 km chunks (64 cells) with 4 shared LOD grid meshes (0.5/1/2/4 km) and
## skirts, GPU-displaced from the height texture. LODs are picked on the CPU from the distance
## between the camera and each chunk's box (only when the camera has moved). Chunks stop at the
## window edge; beyond it a backdrop (8 meshes around the window, 2 km lines near the edge growing
## outwards) draws the real lands around the Levant from beyond.res with the same shader, and at
## strategic zoom the parchment margin and neatline frame.

const Data := preload("res://campaign/map/map_data.gd")
const SHADER := preload("res://campaign/map/shaders/cmap_terrain.gdshader")
const GROUND := "res://assets/generated/ground/"
const CHUNK := 64
const LOD_N := [64, 32, 16, 8]
const LOD_D := [26.0, 70.0, 170.0]
const RING := 0
const BEY_EXTENT := 2600.0          ## km the backdrop reaches past the window

var data: Data
var mat: ShaderMaterial
var tex_height: ImageTexture
var tex_climate: ImageTexture
var tex_cover: ImageTexture
var tex_water: ImageTexture
var tex_settle: ImageTexture
var settle_img: Image
var settle_cell := 1.0
var _meshes: Array[ArrayMesh] = []
var _chunks: Array = []          ## [{mi, aabb, lod}]
var bey_mat: ShaderMaterial      ## backdrop: the terrain shader with beyond_mesh = true
var _last_cam := Vector3(INF, INF, INF)


func build(d: Data) -> void:
	data = d
	tex_height = ImageTexture.create_from_image(d.img_height)
	tex_climate = ImageTexture.create_from_image(d.img_climate)
	tex_cover = ImageTexture.create_from_image(d.img_cover)
	tex_water = ImageTexture.create_from_image(d.img_water)
	var sw := int(ceil(d.size_km.x / settle_cell)) + 1
	var sh := int(ceil(d.size_km.y / settle_cell)) + 1
	settle_img = Image.create(sw, sh, false, Image.FORMAT_RGBA8)
	tex_settle = ImageTexture.create_from_image(settle_img)
	mat = ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("height_tex", tex_height)
	mat.set_shader_parameter("climate_tex", tex_climate)
	mat.set_shader_parameter("cover_tex", tex_cover)
	# marsh channel alone, mipmapped: the shader reads a km-scale blur of it for the wet-meadow
	# fringe around swamps (and to know where the warped marsh edge is worth computing)
	var mimg: Image = d.img_cover.duplicate()
	mimg.convert(Image.FORMAT_R8)
	mimg.generate_mipmaps()
	mat.set_shader_parameter("marsh_mip", ImageTexture.create_from_image(mimg))
	mat.set_shader_parameter("water_tex", tex_water)
	mat.set_shader_parameter("water_lin", tex_water)
	mat.set_shader_parameter("settle_tex", tex_settle)
	mat.set_shader_parameter("tex_size", Vector2(d.w, d.h))
	mat.set_shader_parameter("cell_km", d.cell)
	mat.set_shader_parameter("vscale", Data.VSCALE)
	mat.set_shader_parameter("map_size", d.size_km)
	mat.set_shader_parameter("settle_cell", settle_cell)
	mat.set_shader_parameter("settle_size", Vector2(sw, sh))
	for pair in [["tex_grass", "GreenMeadow_albedo"], ["tex_dry", "DryGrass_albedo"], ["tex_sand", "DesertSand_albedo"],
			["tex_rock", "RockyScree_albedo"], ["tex_farm", "Farmland_albedo"], ["tex_mud", "Mud_albedo"],
			["tex_soil", "OliveSoil_albedo"], ["nrm_rock", "RockyScree_normal"], ["nrm_grass", "GreenMeadow_normal"]]:
		var p: String = GROUND + pair[1] + ".png"
		if ResourceLoader.exists(p):
			mat.set_shader_parameter(pair[0], load(p))
	for n in LOD_N:
		_meshes.append(_grid_mesh(n))
	var cm: Dictionary = d.meta.chunks
	var nx := int(cm.nx)
	var ny := int(cm.ny)
	var span := CHUNK * d.cell
	for cy in range(-RING, ny + RING):
		for cx in range(-RING, nx + RING):
			var ix := clampi(cx, 0, nx - 1)
			var iy := clampi(cy, 0, ny - 1)
			var lo := maxf(float(cm.min[iy * nx + ix]), -600.0) * Data.VSCALE - 1.5
			var hi := float(cm.max[iy * nx + ix]) * Data.VSCALE + 0.2
			var mi := MeshInstance3D.new()
			mi.mesh = _meshes[3]
			mi.material_override = mat
			mi.position = Vector3(cx * span, 0.0, cy * span)
			var ab := AABB(Vector3(0, lo, 0), Vector3(span, hi - lo, span))
			mi.custom_aabb = ab
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			add_child(mi)
			var outer := cx < 0 or cy < 0 or cx >= nx or cy >= ny
			_chunks.append({"mi": mi, "aabb": AABB(mi.position + ab.position, ab.size), "lod": 3, "outer": outer})


## Shared LOD grid: n x n quads over one chunk, split along the (0,0)-(1,1) diagonal like
## map_data.elev(); skirt vertices carry y = -1.
func _grid_mesh(n: int) -> ArrayMesh:
	var span := CHUNK * data.cell
	var step := span / n
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for j in n + 1:
		for i in n + 1:
			v.append(Vector3(i * step, 0.0, j * step))
	for j in n:
		for i in n:
			var a := j * (n + 1) + i
			idx.append_array([a, a + 1, a + n + 2, a, a + n + 2, a + n + 1])
	# skirts along the four edges (double sided)
	var edges := []
	for i in n + 1:
		edges.append([i, 0])
	for j in range(1, n + 1):
		edges.append([n, j])
	for i in range(n - 1, -1, -1):
		edges.append([i, n])
	for j in range(n - 1, 0, -1):
		edges.append([0, j])
	edges.append([0, 0])
	var base := v.size()
	for e in edges:
		v.append(Vector3(e[0] * step, -1.0, e[1] * step))
	for k in range(edges.size() - 1):
		var t0: int = edges[k][1] * (n + 1) + edges[k][0]
		var t1: int = edges[k + 1][1] * (n + 1) + edges[k + 1][0]
		var s0 := base + k
		var s1 := base + k + 1
		idx.append_array([t0, t1, s1, t0, s1, s0, t0, s1, t1, t0, s0, s1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func update_lods(cam_pos: Vector3, cam_dist: float) -> void:
	if cam_pos.distance_to(_last_cam) < maxf(0.5, cam_dist * 0.04):
		return
	_last_cam = cam_pos
	for c in _chunks:
		var ab: AABB = c.aabb
		var q := cam_pos.clamp(ab.position, ab.end)
		var dd := q.distance_to(cam_pos)
		var lod := 3
		if not c.outer:
			lod = 0 if dd < LOD_D[0] else (1 if dd < LOD_D[1] else (2 if dd < LOD_D[2] else 3))
		if lod != c.lod:
			c.lod = lod
			(c.mi as MeshInstance3D).mesh = _meshes[lod]


func set_param(k: String, v: Variant) -> void:
	mat.set_shader_parameter(k, v)
	if bey_mat:
		bey_mat.set_shader_parameter(k, v)


# ------------------------------------------------------------------ backdrop beyond the window
func build_beyond(d: Data) -> void:
	if d.img_beyond == null:
		return
	var bh := d.img_beyond.duplicate() as Image
	bh.generate_mipmaps()
	var bc := d.img_beyond_cov.duplicate() as Image
	bc.generate_mipmaps()
	bey_mat = mat.duplicate() as ShaderMaterial
	bey_mat.set_shader_parameter("beyond_mesh", true)
	bey_mat.set_shader_parameter("bey_h", ImageTexture.create_from_image(bh))
	bey_mat.set_shader_parameter("bey_cov", ImageTexture.create_from_image(bc))
	bey_mat.set_shader_parameter("bey_origin", d.beyond_rect.position)
	bey_mat.set_shader_parameter("bey_size", d.beyond_rect.size)
	var sz := d.size_km
	var xs := _lines(sz.x)
	var ys := _lines(sz.y)
	# 8 sectors (3x3 around the window, centre skipped) so each can be frustum-culled
	for sy in 3:
		for sx in 3:
			if sx == 1 and sy == 1:
				continue
			var m := _sector(xs, ys, sx, sy, sz)
			if m == null:
				continue
			var mi := MeshInstance3D.new()
			mi.mesh = m
			mi.material_override = bey_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var ab := m.get_aabb()
			mi.custom_aabb = AABB(Vector3(ab.position.x, -15.0, ab.position.z), Vector3(ab.size.x, 35.0, ab.size.z))
			add_child(mi)


## Grid lines along one axis: every 2 km across the window, then growing steps outwards.
func _lines(size: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var inner := int(ceil(size / 2.0))
	var neg := PackedFloat32Array()
	var x := 0.0
	var step := 2.0
	while x < BEY_EXTENT:
		x += step
		step *= 1.07
		neg.append(-x)
	neg.reverse()
	out.append_array(neg)
	for i in inner:
		out.append(size * float(i) / inner)
	out.append(size)
	x = size
	step = 2.0
	while x < size + BEY_EXTENT:
		x += step
		step *= 1.07
		out.append(x)
	return out


func _sector(xs: PackedFloat32Array, ys: PackedFloat32Array, sx: int, sy: int, sz: Vector2) -> ArrayMesh:
	var xr := _range(xs, sx, sz.x)
	var yr := _range(ys, sy, sz.y)
	if xr.size() < 2 or yr.size() < 2:
		return null
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	var nx := xr.size()
	for y in yr:
		for x in xr:
			v.append(Vector3(x, 0.0, y))
	for j in yr.size() - 1:
		for i in nx - 1:
			var a := j * nx + i
			idx.append_array([a, a + 1, a + nx + 1, a, a + nx + 1, a + nx])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## The lines of one third of the axis (0: before the window, 1: across it, 2: after), shared ends.
func _range(ls: PackedFloat32Array, part: int, size: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for x in ls:
		if (part == 0 and x <= 0.0) or (part == 1 and x >= 0.0 and x <= size) or (part == 2 and x >= size):
			out.append(x)
	return out


func upload_settle() -> void:
	tex_settle.update(settle_img)
