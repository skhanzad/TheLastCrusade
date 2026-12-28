"""Build building-only GLBs and packed scenes, then render each with the matching unit."""
import sys,json,math
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import buildings as models
from stonework import *
args=sys.argv[sys.argv.index('--')+1:]
faction,mode=args[:2]
east=faction=='Sultanate'
rows=models.sultanate if east else models.crusaders
ctx=B.context
B.ops.wm.read_factory_settings(use_empty=True)
scene=ctx.scene
scene.render.engine='CYCLES'
scene.cycles.samples=6 if mode=='draft' else 18
scene.cycles.use_denoising=True
pref=ctx.preferences.addons['cycles'].preferences
pref.compute_device_type='OPTIX'
pref.refresh_devices()
for device in pref.devices:device.use=device.type=='OPTIX'
scene.cycles.device='GPU'
scene.cycles.max_bounces=4
scene.render.resolution_percentage=100
scene.render.resolution_x=960 if mode=='draft' else 1600
scene.render.resolution_y=816 if mode=='draft' else 1360
scene.render.image_settings.file_format='PNG'
scene.view_settings.view_transform='AgX'
scene.view_settings.look='AgX - Medium High Contrast'
scene.world=B.data.worlds.new('Daylight')
scene.world.use_nodes=True
scene.world.node_tree.nodes.get('Background').inputs[0].default_value=(.52,.615,.784,1)
def sun(x,y,z,energy,angle,tint):
    B.ops.object.light_add(type='SUN',location=(x,y,z))
    lamp=ctx.object
    lamp.rotation_euler=V((-x,-y,-z)).to_track_quat('-Z','Y').to_euler()
    lamp.data.energy=energy;lamp.data.angle=angle;lamp.data.color=tint
sun(-6,-8,10,4.28,.125,(1,.826,.637))
sun(4.8,2.2,4.4,1.33,.42,(.806,.889,1))
B.ops.mesh.primitive_plane_add(size=260,location=(0,0,-.008))
plane=ctx.object;plane.name='Studio floor'
ground=B.data.materials.new('Basalt');ground.use_nodes=True
ground.node_tree.nodes.get('Principled BSDF').inputs['Base Color'].default_value=(.031,.044,.056,1)
ground.node_tree.nodes.get('Principled BSDF').inputs['Roughness'].default_value=.86
plane.data.materials.append(ground)
B.ops.object.camera_add(location=(0,0,64))
camera=ctx.object
camera.name='Asset camera'
camera.data.type='ORTHO'
camera.data.clip_end=380
scene.camera=camera
data={};items=[]
for j,(unit,name,w,d,y0,fn) in enumerate(rows):
    if args[2:] and name not in args[2:]:continue
    begin(name,east)
    platform(w,d,0,0)
    with at(0,-y0,.17):
        fn()
    obj=finish(name)
    ctx.view_layer.update()
    dest=root/faction/(name+'.glb')
    B.ops.export_scene.gltf(filepath=str(dest),export_format='GLB',use_selection=True,export_apply=True,export_yup=True,export_animations=False,export_cameras=False,export_lights=False,export_extras=True)
    obj['Associated unit']=unit
    obj['Faction']=faction
    obj.location=V(((j%4-1.5)*39,(1-j//4)*53,0))
    items.append((unit,name,obj,w,d))
    data[unit]=dict(name=name,file=faction+'/'+dest.name,footprint=[w,d],height=round(obj.dimensions.z,3),preview='Previews/'+name+'.png')
    print('BUILT',name,len(obj.data.polygons),flush=True)
relief()
ctx.view_layer.update()
def frame(obj):
    center=obj.location+V((0,0,obj.dimensions.z*.386))
    camera.location=center+V((16.2,-35.4,18.46))
    camera.rotation_euler=(center-camera.location).to_track_quat('-Z','Y').to_euler()
    ctx.view_layer.update()
    inv=camera.matrix_world.inverted()
    points=[inv@obj.matrix_world@v.co for v in obj.data.vertices]
    low,high=[V([fn(p[i] for p in points) for i in range(3)]) for fn in (min,max)]
    camera.location+=camera.rotation_euler.to_matrix()@V(((low.x+high.x)/2,(low.y+high.y)/2,0))
    camera.data.ortho_scale=max((high.y-low.y)*1600/1360,high.x-low.x)*1.128
    ctx.view_layer.update()
if len(items)==12:
    (root/(faction+'.json')).write_text(json.dumps(data,indent=2))
    for unit,name,obj,w,d in items:
        frame(obj)
        cam=camera.copy()
        cam.data=camera.data.copy()
        cam.name=unit+' | '+name
        ctx.collection.objects.link(cam)
    B.ops.object.select_all(action='DESELECT')
    camera.location=(0,-48,86)
    camera.rotation_euler=(V((0,0,2))-camera.location).to_track_quat('-Z','Y').to_euler()
    camera.data.ortho_scale=151
    camera.name=faction+' | All buildings'
    ctx.preferences.filepaths.save_version=0
    B.ops.file.pack_all()
    for area in ctx.screen.areas:
        if area.type=='VIEW_3D':
            space=area.spaces.active
            space.overlay.show_overlays=False
            space.region_3d.view_perspective='CAMERA'
            space.region_3d.view_camera_zoom=10
            space.shading.type='MATERIAL'
    scene.render.filepath='//Previews/'+faction+'Overview.png'
    B.ops.wm.save_as_mainfile(filepath=str(root/(faction+'.blend')))
for unit,name,obj,w,d in items:
    for _,_,other,_,_ in items:other.hide_render=other!=obj
    frame(obj)
    B.ops.object.select_all(action='DESELECT')
    src=root.parent/('Sultanate' if east else '')/'Units'/(unit+'.glb')
    B.ops.import_scene.gltf(filepath=str(src))
    actor=ctx.selected_objects[0]
    actor.location=obj.location+V((w*.184,-d*.5+.591,.174))
    actor.rotation_euler.z=.27
    scene.render.filepath=str(root/'Previews'/(name+'.png'))
    B.ops.render.render(write_still=True)
    B.data.objects.remove(actor,do_unlink=True)

