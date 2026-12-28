extends Node
## Dev tool: summary of surfaces/materials of every unit GLB.

func _ready() -> void:
	var dir := "res://assets/units/"
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".glb"):
			continue
		var root: Node = (load(dir + f) as PackedScene).instantiate()
		var line := f + ":"
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			var m: Mesh = (mi as MeshInstance3D).mesh
			line += " [%s surf=%d]" % [mi.name, m.get_surface_count()]
			for s in m.get_surface_count():
				var mat := m.surface_get_material(s) as BaseMaterial3D
				var arr := m.surface_get_arrays(s)
				var nv: int = arr[Mesh.ARRAY_VERTEX].size()
				var desc := "%s v=%d" % [mat.resource_name if mat else "null", nv]
				if mat:
					desc += " tr=%d" % mat.transparency
					if mat.albedo_texture: desc += " A:" + mat.albedo_texture.resource_path.get_file()
					if mat.normal_enabled: desc += " N:" + (mat.normal_texture.resource_path.get_file() if mat.normal_texture else "?")
					if mat.roughness_texture: desc += " R:" + mat.roughness_texture.resource_path.get_file()
					if mat.ao_enabled: desc += " AO"
					if mat.vertex_color_use_as_albedo: desc += " VC"
					if mat.emission_enabled: desc += " EM"
					if mat.cull_mode != 2: desc += " cull=%d" % mat.cull_mode
					desc += " col=%s r=%.2f m=%.2f" % [mat.albedo_color.to_html(false), mat.roughness, mat.metallic]
					if arr[Mesh.ARRAY_TEX_UV] == null: desc += " noUV"
					if arr[Mesh.ARRAY_COLOR] != null: desc += " vcol"
				line += "\n    " + desc
		var aps := root.find_children("*", "AnimationPlayer", true, false)
		line += "\n    anims: " + (str((aps[0] as AnimationPlayer).get_animation_list()) if aps else "none")
		print(line)
		root.free()
	get_tree().quit()
