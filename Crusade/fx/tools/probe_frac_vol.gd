extends SceneTree
## Dev probe: chunk volumes of a _frac.glb (is it a hollow shell or a solid?).
func _init() -> void:
	var path: String = OS.get_cmdline_user_args()[0]
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	doc.append_from_file(path, gs)
	var meshes: Array = gs.get_meshes()
	var total := 0.0
	var vols: Array = []
	var inner_only := 0
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for mi in meshes.size():
		var im: ImporterMesh = (meshes[mi] as GLTFMesh).mesh
		var vol := 0.0
		var has_outer := false
		for si in im.get_surface_count():
			var arr := im.get_surface_arrays(si)
			var mat := im.get_surface_material(si)
			if mat == null or not String(mat.resource_name).to_lower().begins_with("inner"):
				has_outer = true
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for q in v:
				lo = lo.min(q)
				hi = hi.max(q)
			var ia: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var t := 0
			while t + 2 < ia.size():
				vol += v[ia[t]].dot(v[ia[t + 1]].cross(v[ia[t + 2]]))
				t += 3
		vol = absf(vol) / 6.0
		total += vol
		vols.append(vol)
		if not has_outer:
			inner_only += 1
	vols.sort()
	print("chunks=%d total_vol=%.0f m3 inner_only=%d  min=%.1f med=%.1f max=%.1f  top10 sum=%.0f" % [vols.size(), total, inner_only, vols[0], vols[vols.size() / 2], vols[-1], vols.slice(vols.size() - 10).reduce(func(a, b): return a + b, 0.0)])
	print("mesh-local extent (chunk-local, not placed) lo=%s hi=%s" % [lo, hi])
	quit()
