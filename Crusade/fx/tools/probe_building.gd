extends SceneTree
## Dev probe: prints mesh/material structure of building GLBs (fx destruction planning).
## tools/godot.sh --headless -s res://fx/tools/probe_building.gd -- RoyalKeep Cathedral
func _init() -> void:
	var names := OS.get_cmdline_user_args()
	for nm in names:
		var p := "res://assets/buildings/%s.glb" % nm
		if not ResourceLoader.exists(p):
			print("missing ", p)
			continue
		var t0 := Time.get_ticks_usec()
		var n: Node3D = (load(p) as PackedScene).instantiate()
		print("== %s load %.1f ms" % [nm, (Time.get_ticks_usec() - t0) / 1000.0])
		var stack: Array[Node] = [n]
		var tris := 0
		while stack:
			var c: Node = stack.pop_back()
			if c is MeshInstance3D:
				var mi := c as MeshInstance3D
				var m := mi.mesh
				var line := "  MI %s surfaces=%d" % [mi.name, m.get_surface_count()]
				for si in m.get_surface_count():
					var arr := m.surface_get_arrays(si)
					var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
					var nv := (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
					tris += idx.size() / 3 if idx.size() > 0 else nv / 3
					var mat := mi.get_active_material(si)
					var desc := "null"
					if mat is BaseMaterial3D:
						var bm := mat as BaseMaterial3D
						desc = "%s alb=%s nrm=%s rough=%.2f tex=%s uv=%s" % [mat.resource_name, bm.albedo_color, bm.normal_enabled, bm.roughness,
							bm.albedo_texture.resource_path.get_file() if bm.albedo_texture else "-", bm.uv1_scale]
					elif mat:
						desc = "%s %s" % [mat.get_class(), mat.resource_name if mat.resource_name != "" else mat.resource_path.get_file()]
					line += "\n     s%d v=%d i=%d fmt=%d %s" % [si, nv, idx.size(), m.surface_get_format(si), desc]
				if names.size() < 3 or tris < 4000:
					print(line, " xf=", mi.transform, " aabb=", m.get_aabb())
			for ch in c.get_children():
				stack.append(ch)
		print("  total tris=%d children=%d aabb=%s" % [tris, n.get_child_count(), _aabb(n)])
		n.free()
	quit()


func _aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var a := mi.transform * mi.mesh.get_aabb()
		out = a if first else out.merge(a)
		first = false
	return out
