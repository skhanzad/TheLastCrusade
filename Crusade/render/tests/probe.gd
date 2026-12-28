extends Node3D
## Dev probe: BONE_INDICES availability in a MultiMesh shader + raw instance data layout.

func _ready() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(Vector3(0, 2.5, 6), Vector3(0, 1, 0))
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.5, 0)
	add_child(sun)
	var root: Node = (load("res://assets/animals/Destrier.glb") as PackedScene).instantiate()
	var mi: MeshInstance3D = root.find_children("*", "MeshInstance3D", true, false)[0]
	var arr := mi.mesh.surface_get_arrays(0)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode skip_vertex_transform;
varying vec3 dbg;
void vertex() {
	vec4 r0 = MODEL_MATRIX[0];
	// raw instance rows: T0..T3 -> column? we test by reading row 0
	float px = MODEL_MATRIX[0][0];
	float py = MODEL_MATRIX[1][0];
	float pz = MODEL_MATRIX[2][0];
	float yaw = MODEL_MATRIX[3][0];
	vec3 w = VERTEX;
	float c = cos(yaw), s = sin(yaw);
	w = vec3(c * w.x + s * w.z, w.y, -s * w.x + c * w.z) + vec3(px, py, pz);
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = normalize(mat3(VIEW_MATRIX) * NORMAL);
	uint b = BONE_INDICES.x;
	dbg = vec3(float(b % 3u) * 0.5, float((b / 3u) % 3u) * 0.5, float(b / 9u) * 0.33) * BONE_WEIGHTS.x;
	dbg = mix(dbg, INSTANCE_CUSTOM.rgb, INSTANCE_CUSTOM.a) * COLOR.rgb;
}
void fragment() { ALBEDO = dbg; }
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	am.surface_set_material(0, mat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = am
	mm.instance_count = 3
	mm.custom_aabb = AABB(Vector3(-100, -10, -100), Vector3(200, 20, 200))
	var buf := PackedFloat32Array()
	buf.resize(3 * 20)
	for i in 3:
		var o := i * 20
		buf[o + 0] = (i - 1) * 2.2  # px
		buf[o + 1] = 0.0
		buf[o + 2] = 0.0
		buf[o + 3] = 1.57 if i == 1 else 0.0  # yaw
		for k in range(4, 12):
			buf[o + k] = 123.0
		buf[o + 12] = 1.0; buf[o + 13] = 1.0 if i != 2 else 0.3; buf[o + 14] = 1.0; buf[o + 15] = 1.0
		buf[o + 16] = 1.0; buf[o + 17] = 0.0; buf[o + 18] = 0.0; buf[o + 19] = 1.0 if i == 0 else 0.0
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	root.free()
	await get_tree().create_timer(1.0).timeout
	var img := get_viewport().get_texture().get_image()
	img.save_png("D:/myGame/TheLastCrusade/Crusade/tools/out/render/probe.png")
	print("PROBE saved")
	get_tree().quit()
