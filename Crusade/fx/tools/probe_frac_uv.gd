extends SceneTree
## Dev probe: UV / UV2 / COLOR ranges of the Inner and outer surfaces of a _frac.glb.
func _init() -> void:
	var path: String = OS.get_cmdline_user_args()[0]
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	print("err ", doc.append_from_file(path, gs))
	var meshes: Array = gs.get_meshes()
	for mi in mini(4, meshes.size()):
		var im: ImporterMesh = (meshes[mi] as GLTFMesh).mesh
		for si in im.get_surface_count():
			var arr := im.get_surface_arrays(si)
			var mat := im.get_surface_material(si)
			var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
			var col: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] != null else PackedColorArray()
			var lo := Vector2(INF, INF)
			var hi := -lo
			for q in uv:
				lo = lo.min(q)
				hi = hi.max(q)
			var layers := {}
			for q in uv2:
				layers[Vector2i(int(q.x + 0.5), int(q.y + 0.5))] = true
			var c0: Variant = col[0] if col.size() > 0 else null
			print("mesh %d surf %d mat=%s nv=%d uv=%s..%s uv2=%s col0=%s tan=%s" % [mi, si, mat.resource_name if mat else "-", uv.size(), lo, hi, layers.keys(), c0, arr[Mesh.ARRAY_TANGENT] != null])
	quit()
