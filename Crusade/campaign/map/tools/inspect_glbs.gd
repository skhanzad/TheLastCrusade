extends SceneTree
## Dev: print AABB size, mesh/skeleton/animation info of GLBs used by the campaign map.
## tools/godot.sh --headless --script res://campaign/map/tools/inspect_glbs.gd

func _init() -> void:
	var paths := []
	for d in ["res://assets/buildings/", "res://assets/props/", "res://assets/generated/props/"]:
		for f in DirAccess.get_files_at(d):
			if f.ends_with(".glb"):
				paths.append(d + f)
	for m in ["Knight", "King", "Sultan", "Emir", "Faris", "Spearman", "Spearguard", "Baron", "Duke", "Farmer", "Grower", "StandardBearer", "AlamBearer"]:
		paths.append("res://assets/units/%s_far.glb" % m)
	for a in ["Destrier", "Courser", "Camel", "Ox", "Sheep", "Goat"]:
		paths.append("res://assets/animals/%s_far.glb" % a)
	for p in paths:
		var ps := load(p) as PackedScene
		if ps == null:
			print("FAIL ", p)
			continue
		var n := ps.instantiate()
		var ab := AABB()
		var first := true
		var meshes := 0
		var tris := 0
		var surf := 0
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			if m.mesh == null:
				continue
			meshes += 1
			surf += m.mesh.get_surface_count()
			var t := _gx(m)
			var a := t * m.mesh.get_aabb()
			ab = a if first else ab.merge(a)
			first = false
			for s in m.mesh.get_surface_count():
				var arr := m.mesh.surface_get_arrays(s)
				var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				tris += idx.size() / 3 if idx.size() > 0 else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
		var anims := ""
		var ap := n.find_children("*", "AnimationPlayer", true, false)
		if ap.size() > 0:
			anims = str((ap[0] as AnimationPlayer).get_animation_list())
		var sk := n.find_children("*", "Skeleton3D", true, false).size()
		print("%s size=%s min=%s meshes=%d surf=%d tris=%d skel=%d %s" % [p.get_file(), str(ab.size.snapped(Vector3.ONE * 0.01)), str(ab.position.snapped(Vector3.ONE * 0.01)), meshes, surf, tris, sk, anims])
		n.free()
	quit()


func _gx(n: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t
