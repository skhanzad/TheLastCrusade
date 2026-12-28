extends Node
## Dev tool: dumps structure of unit/mount GLBs (nodes, skeleton, skin, surfaces, materials, clips).

func _ready() -> void:
	var paths := ["res://assets/units/Knight.glb", "res://assets/animals/Destrier.glb", "res://assets/animals/Camel.glb"]
	var extra := OS.get_cmdline_user_args()
	if extra.size() > 0:
		paths = extra
	for p in paths:
		var t0 := Time.get_ticks_msec()
		var ps: PackedScene = load(p)
		var root := ps.instantiate()
		print("=== ", p, " load ms ", Time.get_ticks_msec() - t0)
		_dump(root, 0)
		root.free()
	get_tree().quit()


func _dump(n: Node, depth: int) -> void:
	var pad := "  ".repeat(depth)
	var line := pad + n.name + " <" + n.get_class() + ">"
	if n is Node3D:
		line += " xf=" + str((n as Node3D).transform)
	print(line)
	if n is Skeleton3D:
		var sk := n as Skeleton3D
		for b in sk.get_bone_count():
			print(pad, "  bone ", b, " ", sk.get_bone_name(b), " parent=", sk.get_bone_parent(b), " rest=", sk.get_bone_rest(b).origin, " global_rest=", sk.get_bone_global_rest(b).origin)
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		var m := mi.mesh
		print(pad, "  mesh ", m, " surfaces ", m.get_surface_count(), " skin ", mi.skin, " skeleton path ", mi.skeleton)
		if mi.skin:
			var sk := mi.skin
			print(pad, "  skin binds ", sk.get_bind_count())
			for i in mini(sk.get_bind_count(), 30):
				print(pad, "    bind ", i, " name=", sk.get_bind_name(i), " bone=", sk.get_bind_bone(i), " pose.o=", sk.get_bind_pose(i).origin)
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			var fmt := (m as ArrayMesh).surface_get_format(s) if m is ArrayMesh else -1
			var nv: int = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			var ni: int = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if arr[Mesh.ARRAY_INDEX] != null else 0
			var bones = arr[Mesh.ARRAY_BONES]
			var w = arr[Mesh.ARRAY_WEIGHTS]
			print(pad, "  surf ", s, " verts ", nv, " idx ", ni, " fmt ", fmt, " bones ", (bones.size() if bones != null else 0), " weights ", (w.size() if w != null else 0), " tangents ", (arr[Mesh.ARRAY_TANGENT].size() if arr[Mesh.ARRAY_TANGENT] != null else 0), " uv2 ", arr[Mesh.ARRAY_TEX_UV2] != null, " color ", arr[Mesh.ARRAY_COLOR] != null)
			if m is ArrayMesh:
				var rd := RenderingServer.mesh_get_surface(m.get_rid(), s)
				var lods = rd.get("lods", [])
				print(pad, "    lods ", lods.size(), " keys ", rd.keys())
				for l in lods:
					print(pad, "      lod edge ", l.get("edge_length"), " idx bytes ", (l.get("index_data") as PackedByteArray).size())
			var mat := m.surface_get_material(s)
			if mi.get_surface_override_material(s):
				mat = mi.get_surface_override_material(s)
			print(pad, "  mat ", mat)
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				print(pad, "    albedo ", bm.albedo_color, " tex ", bm.albedo_texture.resource_path if bm.albedo_texture else "none", " transp ", bm.transparency, " cull ", bm.cull_mode, " normal ", bm.normal_enabled, " ", bm.normal_texture, " orm? ", bm.get_class(), " rough ", bm.roughness, " metal ", bm.metallic, " shading ", bm.shading_mode, " alpha_scissor ", bm.alpha_scissor_threshold, " depth_draw ", bm.depth_draw_mode)
				if bm is ORMMaterial3D:
					print(pad, "    orm tex ", (bm as ORMMaterial3D).orm_texture)
				else:
					print(pad, "    rough tex ", bm.roughness_texture, " ch ", bm.roughness_texture_channel, " metal tex ", bm.metallic_texture, " ch ", bm.metallic_texture_channel, " ao ", bm.ao_enabled, " ", bm.ao_texture, " uv1 scale ", bm.uv1_scale)
				if bm.albedo_texture:
					print(pad, "    albedo size ", bm.albedo_texture.get_size(), " fmt ", bm.albedo_texture.get_image().get_format() if bm.albedo_texture.get_image() else -1)
	if n is AnimationPlayer:
		var ap := n as AnimationPlayer
		for a in ap.get_animation_list():
			var an := ap.get_animation(a)
			print(pad, "  anim ", a, " len ", an.length, " tracks ", an.get_track_count(), " loop ", an.loop_mode)
			for t in mini(an.get_track_count(), 4):
				print(pad, "    track ", an.track_get_path(t), " type ", an.track_get_type(t), " keys ", an.track_get_key_count(t))
	for c in n.get_children():
		_dump(c, depth + 1)
