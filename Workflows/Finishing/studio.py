import bpy as B,sys,math
from mathutils import Vector
from pathlib import Path
args=sys.argv[sys.argv.index('--')+1:]
mode=args.pop(0)
B.ops.wm.read_factory_settings(use_empty=True)
s=B.context.scene
s.render.engine='CYCLES'
s.cycles.samples=5 if mode=='test' else 36
s.cycles.use_denoising=True
pref=B.context.preferences.addons['cycles'].preferences
pref.compute_device_type='OPTIX'
pref.refresh_devices()
for d in pref.devices:d.use=d.type=='OPTIX'
s.cycles.device='GPU'
s.cycles.max_bounces=4
s.render.resolution_percentage=100
s.render.image_settings.file_format='PNG'
s.view_settings.view_transform='AgX'
s.view_settings.look='AgX - Medium High Contrast'
s.world=B.data.worlds.new('Softbox')
s.world.use_nodes=True
s.world.node_tree.nodes.get('Background').inputs[0].default_value=(.135,.16,.21,1)
def target(o,t):o.rotation_euler=(Vector(t)-o.location).to_track_quat('-Z','Y').to_euler()
def light(x,y,z,w,size,rgb):
 B.ops.object.light_add(type='AREA',location=(x,y,z))
 o=B.context.object
 o.data.energy=w
 o.data.shape='DISK'
 o.data.size=size
 o.data.color=rgb
 target(o,(0,0,1))
light(-2.8,-3,3.6,285,2.4,(1,.86,.69))
light(2.8,-2,2.5,150,2.8,(.71,.83,1))
light(1.7,1.6,3,380,1.6,(1,.85,.67))
light(-2,1.3,2.1,140,1.2,(.62,.78,1))
B.ops.mesh.primitive_plane_add(size=200,location=(0,0,-.002))
floor=B.context.object
m=B.data.materials.new('Basalt')
m.use_nodes=True
m.node_tree.nodes.get('Principled BSDF').inputs['Base Color'].default_value=(.037,.043,.055,1)
m.roughness=.88
floor.data.materials.append(m)
B.ops.object.camera_add(location=(0,-8,1.65))
cam=B.context.object
cam.data.type='ORTHO'
s.camera=cam
def load(name,x,a):
 B.ops.object.select_all(action='DESELECT')
 B.ops.import_scene.gltf(filepath=str(Path('Units/'+name+'.glb').resolve()))
 for o in B.context.selected_objects:
  if not o.parent:
   o.location.x+=x
   o.rotation_mode='XYZ'
   o.rotation_euler.z+=math.radians(a)
def render(name,width,height,scale,h=.975):
 target(cam,(0,0,h))
 cam.data.ortho_scale=scale
 s.render.resolution_x=width
 s.render.resolution_y=height
 s.render.filepath=str(Path(('Work/' if mode=='test' else 'Previews/')+name+'.png').resolve())
 if name=='Crusaders':
  B.ops.object.select_all(action='DESELECT')
  B.context.preferences.filepaths.save_version=0
  B.ops.file.pack_all()
  for area in B.context.screen.areas:
   if area.type=='VIEW_3D':
    space=area.spaces.active
    space.overlay.show_overlays=False
    space.region_3d.view_perspective='CAMERA'
    space.region_3d.view_camera_zoom=11
    space.shading.type='MATERIAL'
  s.render.filepath='//Previews/Crusaders.png'
  B.ops.wm.save_as_mainfile(filepath=str(Path('Crusaders.blend').resolve()))
 B.ops.render.render(write_still=True)
if mode=='draft':
 for name,x,a in zip(['Knight','Spearman','Axeman'],[-1.00,.078,1.13],[-5,7,-12]):load(name,x,a)
 s.cycles.samples=6
 render('Draft',1600,1000,3.66)
elif mode in ['test','detail']:
 for a,x in zip([0,88,165],[-1.08,0,1.08]):load(args[0],x,a)
 render(args[0],*([1200,750] if mode=='test' else [2400,1500]),3.48)
else:
 for name,x,a in zip(['Knight','Spearman','Axeman'],[-1.00,.078,1.13],[-5,7,-12]):load(name,x,a)
 render('Crusaders',2560,1600,3.66)
 cam.location=(0,8,1.7)
 render('Reverse',1920,1200,3.66)




