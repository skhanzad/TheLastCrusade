extends SceneTree
## Dev helper: prints mesh/material info of assets. tools/godot.sh --headless -s res://world/tools/inspect.gd


func _init() -> void:
	var paths := ["res://assets/generated/props/Watermill.glb", "res://assets/generated/props/MarketStall.glb", "res://assets/generated/props/VillageWell.glb", "res://assets/generated/props/LevantHouse_B.glb", "res://assets/generated/props/MudBrickHouse.glb", "res://assets/generated/props/DesertBoulder_A.glb", "res://assets/generated/props/DesertBoulder_B.glb", "res://assets/generated/props/DatePalm_A.glb", "res://assets/generated/props/Shrub_A.glb", "res://assets/generated/props/Shrub_B.glb", "res://assets/generated/props/Reeds_A.glb", "res://assets/generated/props/OliveTree_A.glb", "res://assets/props/Cypress.glb", "res://assets/props/Palm.glb", "res://assets/props/Rock.glb",
		"res://assets/props/Ore.glb", "res://assets/props/Hay.glb", "res://assets/props/Well.glb", "res://assets/props/Bridge.glb",
		"res://assets/props/Wagon.glb", "res://assets/props/Jars.glb", "res://assets/props/Trough.glb", "res://assets/props/CaravanTent.glb",
		"res://assets/animals/Sheep.glb", "res://assets/animals/Goat.glb", "res://assets/animals/Ox.glb",
		"res://assets/buildings/VillageBakehouse.glb", "res://assets/buildings/FountainHouse.glb"]
	for p in paths:
		var t0 := Time.get_ticks_msec()
		var ps: PackedScene = load(p)
		var n := ps.instantiate()
		print("== ", p, "  load ", Time.get_ticks_msec() - t0, " ms")
		_dump(n, 0)
		n.free()
	quit()


func _dump(n: Node, depth: int) -> void:
	var s := "  ".repeat(depth) + n.name + " <" + n.get_class() + ">"
	if n is MeshInstance3D:
		var m: Mesh = n.mesh
		var tris := 0
		for i in m.get_surface_count():
			var arr := m.surface_get_arrays(i)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			tris += idx.size() / 3
			var mat := m.surface_get_material(i)
			var ms := ""
			if mat is StandardMaterial3D:
				ms = "alb=%s tex=%s transp=%d alpha_scissor=%s cull=%d" % [mat.albedo_color, mat.albedo_texture.resource_path if mat.albedo_texture else "-", mat.transparency, mat.alpha_scissor_threshold, mat.cull_mode]
				if mat.albedo_texture:
					ms += " size=%s" % mat.albedo_texture.get_size()
			s += "\n" + "  ".repeat(depth + 1) + "surf%d tris=%d lods=%d %s" % [i, idx.size() / 3, -1, ms]
		s += " aabb=" + str(m.get_aabb()) + " xform=" + str((n as Node3D).transform)
	elif n is AnimationPlayer:
		s += " anims=" + str((n as AnimationPlayer).get_animation_list())
	elif n is Skeleton3D:
		s += " bones=%d" % (n as Skeleton3D).get_bone_count()
	print(s)
	for c in n.get_children():
		_dump(c, depth + 1)
