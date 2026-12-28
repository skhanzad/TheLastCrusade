# Run with Godot --headless --path Frontier/Game --script ../Workflows/terrain.gd
extends SceneTree
func _init():
    var valley=load("res://world.gd").new()
    root.add_child(valley)
    valley.name="PassTerrain"
    valley.terrain()
    for child in valley.get_children():
        child.owner=valley
        if child.name=="Valley":
            for obj in child.find_children("*","Node",true,false):obj.owner=valley
    valley.set_script(null)
    var packed=PackedScene.new()
    var err=packed.pack(valley)
    if err==OK:err=ResourceSaver.save(packed,"res://PassTerrain.scn",ResourceSaver.FLAG_COMPRESS)
    if err==OK:
        var check=load("res://PassTerrain.scn").instantiate()
        print("Terrain triangles ",check.get_node("Valley").mesh.get_faces().size()/3," collisions ",check.find_children("*","CollisionShape3D",true,false).size())
        check.free()
    quit(err)

