import bpy
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_cube_add(size=2, location=(0,0,1))
dom = bpy.context.active_object
m = dom.modifiers.new("Fluid", 'FLUID')
m.fluid_type = 'DOMAIN'
ds = m.domain_settings
print("DS", [a for a in dir(ds) if not a.startswith('_') and not callable(getattr(ds,a))])
bpy.ops.mesh.primitive_uv_sphere_add(radius=0.2, location=(0,0,0.3))
fl = bpy.context.active_object
m2 = fl.modifiers.new("Fluid", 'FLUID')
m2.fluid_type = 'FLOW'
fs = m2.flow_settings
print("FS", [a for a in dir(fs) if not a.startswith('_') and not callable(getattr(fs,a))])
print("pv inputs", [i.name for i in bpy.data.materials.new("x").node_tree.nodes] if False else "")
mat = bpy.data.materials.new("vol"); mat.use_nodes = True
nt = mat.node_tree
pv = nt.nodes.new("ShaderNodeVolumePrincipled")
print("PV", [i.name for i in pv.inputs])
