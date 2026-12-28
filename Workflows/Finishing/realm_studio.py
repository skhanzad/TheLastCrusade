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
s.cycles.device='CPU' if mode=='test' else 'GPU'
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
 s.render.filepath=str(Path(('.intermediates/realm/' if mode in ('test','heads','proof') else 'Previews/')+name+'.png').resolve())
 if name=='Realm':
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
  s.render.filepath='//Previews/Realm.png'
  B.ops.wm.save_as_mainfile(filepath=str(Path('Realm.blend').resolve()))
 B.ops.render.render(write_still=True)

if mode=='test':
 for a,x in zip([0,78,166],[-1.15,0,1.15]):load(args[0],x,a)
 render(args[0],1500,900,3.85 if args[0]=='StandardBearer' else 3.74,1.07 if args[0]=='StandardBearer' else .98)
elif mode=='heads':
 from pathlib import Path
 for name in args:
  unit,hh=name.split('=')
  for a,x in zip([0,52,92],[-.51,0,.51]):load(unit,x,a)
  h=float(hh)
  s.cycles.samples=7
  s.cycles.device='CPU'
  cam.location=(0,-8,h+.05)
  render(unit+'Face',1320,504,1.57,h)
  for o in list(s.objects):
   if o.type=='MESH' and o!=floor:B.data.objects.remove(o,do_unlink=True)

else:
 groups=[
  ('Village',-3.72,[('Farmer',-1.03,10),('Villager',0,-6),('Monk',1.04,-15)],3.62,.929),
  ('Court',0,[('Duke',-1.176,13),('King',0,0),('Baron',1.205,-12)],3.82,.975),
  ('ChurchAndGuard',3.86,[('StandardBearer',-1.04,9),('Bishop',.135,0),('Archer',1.22,-12)],3.92,1.069)]
 s.cycles.samples=5 if mode=='proof' else 22
 s.cycles.device='CPU' if mode=='proof' else 'GPU'
 rig=B.data.collections.new('Studio')
 s.collection.children.link(rig)
 def relocate(o,coll):
  for prev in list(o.users_collection):prev.objects.unlink(o)
  coll.objects.link(o)
 for o in list(s.objects):
  if o.type=='LIGHT':B.data.objects.remove(o,do_unlink=True)
  else:relocate(o,rig)
 for x in (-4,0,4):
  for dx,dy,z,power,radius,tint in [(-2.4,-3.1,3.7,249,2.75,(1,.83,.67)),(2.6,-2.7,2.6,93,2.35,(.72,.84,1)),(1.65,1.74,3.3,286,1.45,(1,.82,.67)),(-2.1,1.9,2.3,108,1.6,(.64,.77,1))]:
   light(dx,dy,z,power,radius,tint)
   lamp=B.context.object
   lamp.location.x+=x
   relocate(lamp,rig)
 s.view_settings.exposure=-.24
 main=cam
 cameras=[]
 for title,x0,members,width,h in groups:
  coll=B.data.collections.new(title)
  s.collection.children.link(coll)
  for name,x,yaw in members:
   load(name,x+x0,yaw)
   for unit in list(B.context.selected_objects):relocate(unit,coll)
  cam=main.copy()
  cam.data=main.data.copy()
  rig.objects.link(cam)
  cam.name=title+'  |  Portrait'
  cam.location=(x0,-9,h+.57)
  target(cam,(x0,0,h))
  cam.data.ortho_scale=width
  cameras.append((title,cam))
 B.context.preferences.filepaths.save_version=0
 s.render.resolution_x=1536 if mode=='proof' else 2400
 s.render.resolution_y=960 if mode=='proof' else 1500
 for title,cam in cameras:
  s.camera=cam
  s.render.filepath=str(Path(('.intermediates/realm/' if mode=='proof' else 'Previews/')+title+'.png').resolve())
  B.ops.render.render(write_still=True)
 cam=main
 cam.name='Realm  |  Roster'
 s.camera=cam
 cam.location=(0,-9,1.68)
 if mode=='proof':render('Proof',2580,570,11.52,1.059)
 else:
  s.cycles.samples=16
  render('Realm',5160,1140,11.52,1.059)

