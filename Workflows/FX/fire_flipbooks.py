"""Fire and smoke flipbooks for The Last Crusade (fx/textures/flipbooks/).

Blender 5.3, headless:
  blender -b --factory-startup -P Workflows/FX/fire_flipbooks.py -- <preset> <out_dir> [--quick]

Each preset bakes a Mantaflow gas simulation, renders it with Cycles (GPU, volumes) from an
orthographic camera into OpenEXR frames, then writes raw float frames (<preset>_frames.npy) that
Workflows/FX/pack_flipbooks.py turns into the 8x8 atlas PNG the game uses (loops crossfaded).

Presets
  fire_big    tall timber / building fire, looping (frames 256x512)
  fire_puff   one licking flame burst from a short fuel pulse, not looping (256x256)
  grass       low, wide grass-fire front strip, looping (512x128)
  torch       small torch / arrow-head flame, looping (128x256)
  smoke       billowing smoke puff, 4 lighting passes (right, top, left, bottom) + density (256x256)

Flames: emission (premultiplied, scene-linear HDR) + alpha from soot. Smoke: scattering of a white
medium lit by a sun from four sides, no emission. Nothing here is downloaded; all procedural.
"""
import bpy
import sys
import os
import math
import time
import numpy as np

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
PRESET = argv[0] if argv else "torch"
OUT = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(__file__), "out")
QUICK = "--quick" in argv
os.makedirs(OUT, exist_ok=True)

N = 64          # frames in the atlas
K = 16          # crossfade frames for loops

PRESETS = {
    # domain (x, y, z) metres; res = cells on the longest axis; frame px (w, h); camera box (x0, x1, z0, z1)
    "fire_big": dict(dom=(2.6, 2.6, 5.2), res=128, noise=2, px=(256, 512), cam=(-1.3, 1.3, 0.0, 5.2),
                     loop=True, start=70, emit="logs", fuel=1.8, temp=2.2, dens=0.35, vort=0.2, fvort=0.6,
                     burn=0.25, fsmoke=0.35, ign=1.5, maxt=3.0, alpha_b=0.2, beta_b=1.5, dissolve=12,
                     kd=14.0, ke=9.0, smoke_col=0.03, tscale=0.85),
    "fire_puff": dict(dom=(2.0, 2.0, 3.6), res=96, noise=2, px=(256, 256), cam=(-1.2, 1.2, 0.0, 2.4),
                      loop=False, start=3, emit="ball", fuel=1.6, temp=2.5, dens=0.3, vort=0.3, fvort=0.8,
                      burn=0.35, fsmoke=0.5, ign=1.4, maxt=3.0, alpha_b=0.2, beta_b=1.5, dissolve=10,
                      kd=12.0, ke=8.0, smoke_col=0.03, pulse=10, tscale=0.8),
    "grass": dict(dom=(6.0, 1.6, 2.2), res=192, noise=2, px=(512, 128), cam=(-2.0, 2.0, 0.0, 1.0),
                  loop=True, start=50, emit="strip", fuel=1.1, temp=1.8, dens=0.25, vort=0.2, fvort=0.6,
                  burn=0.6, fsmoke=0.3, ign=1.3, maxt=2.6, alpha_b=0.2, beta_b=1.0, dissolve=6,
                  kd=10.0, ke=10.0, smoke_col=0.05, tscale=0.9),
    "torch": dict(dom=(0.6, 0.6, 1.4), res=96, noise=2, px=(128, 256), cam=(-0.25, 0.25, 0.0, 1.0),
                  loop=True, start=50, emit="torch", fuel=1.6, temp=2.0, dens=0.15, vort=0.25, fvort=0.6,
                  burn=0.55, fsmoke=0.2, ign=1.3, maxt=2.6, alpha_b=-0.0005, beta_b=0.12, dissolve=6,
                  kd=10.0, ke=11.0, smoke_col=0.04, tscale=1.0, beta_up=0.25),
    "smoke": dict(dom=(4.0, 4.0, 4.0), res=112, noise=2, px=(256, 256), cam=(-1.4, 1.4, 0.1, 2.9),
                  loop=False, start=3, emit="smoke", fuel=0.0, temp=1.0, dens=1.0, vort=1.0, fvort=0.0,
                  burn=0.0, fsmoke=0.0, ign=1.5, maxt=3.0, alpha_b=0.0, beta_b=0.3, dissolve=0,
                  kd=9.0, ke=0.0, smoke_col=0.9, pulse=8, tscale=0.7),
}
P = PRESETS[PRESET]
if QUICK:
    P["res"] = max(48, P["res"] // 2)
    P["noise"] = 0


def log(*a):
    print("[flipbook %s]" % PRESET, *a, flush=True)


def box_mesh(name, mn, mx):
    x0, y0, z0 = mn
    x1, y1, z1 = mx
    v = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    me = bpy.data.meshes.new(name)
    me.from_pydata(v, [], f)
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def boxes_mesh(name, boxes):
    verts, faces = [], []
    for (mn, mx) in boxes:
        b = len(verts)
        x0, y0, z0 = mn
        x1, y1, z1 = mx
        verts += [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        faces += [tuple(b + i for i in q) for q in [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]]
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def sphere(name, r, loc):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, location=loc, segments=16, ring_count=8)
    ob = bpy.context.active_object
    ob.name = name
    return ob


def emitter():
    rng = np.random.default_rng(1187)
    e = P["emit"]
    if e == "logs":
        bx = []
        for i in range(7):
            cx = rng.uniform(-0.75, 0.75)
            cy = rng.uniform(-0.45, 0.45)
            w = rng.uniform(0.25, 0.55)
            d = rng.uniform(0.12, 0.25)
            h = rng.uniform(0.08, 0.3)
            bx.append(((cx - w / 2, cy - d / 2, 0.08), (cx + w / 2, cy + d / 2, 0.08 + h)))
        return boxes_mesh("Fuel", bx)
    if e == "strip":
        # tufts of burning grass, broken up and staggered in depth (no continuous glowing bar)
        bx = []
        x = -2.9
        while x < 2.9:
            w = rng.uniform(0.08, 0.3)
            h = rng.uniform(0.02, 0.1)
            dy = rng.uniform(-0.35, 0.35)
            d = rng.uniform(0.05, 0.12)
            bx.append(((x, dy - d, 0.04), (min(x + w, 2.9), dy + d, 0.04 + h)))
            x += w * rng.uniform(0.3, 1.0) + rng.uniform(0.0, 0.25)
        return boxes_mesh("Fuel", bx)
    if e == "torch":
        return sphere("Fuel", 0.055, (0, 0, 0.12))
    if e == "ball":
        ob = sphere("Fuel", 0.2, (0, 0, 0.12))
        ob.scale = (1.0, 1.0, 0.4)
        return ob
    if e == "smoke":
        return sphere("Fuel", 0.5, (0, 0, 1.1))
    raise ValueError(e)


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.fps = 24
    dx, dy, dz = P["dom"]
    dom = box_mesh("Domain", (-dx / 2, -dy / 2, 0.0), (dx / 2, dy / 2, dz))
    m = dom.modifiers.new("Fluid", 'FLUID')
    m.fluid_type = 'DOMAIN'
    ds = m.domain_settings
    ds.domain_type = 'GAS'
    ds.resolution_max = P["res"]
    ds.use_adaptive_domain = False
    ds.cache_type = 'ALL'
    ds.cache_directory = os.path.join(OUT, "cache_" + PRESET)
    end = P["start"] + (N + K if P["loop"] else N) + 2
    ds.cache_frame_start = 1
    ds.cache_frame_end = end
    sc.frame_start = 1
    sc.frame_end = end
    ds.time_scale = P["tscale"]
    ds.vorticity = P["vort"]
    ds.alpha = P["alpha_b"]
    ds.beta = P.get("beta_up", P["beta_b"])
    ds.burning_rate = max(P["burn"], 0.01)
    ds.flame_smoke = P["fsmoke"]
    ds.flame_vorticity = P["fvort"]
    ds.flame_ignition = P["ign"]
    ds.flame_max_temp = P["maxt"]
    ds.flame_smoke_color = (0.7, 0.7, 0.7)
    if P["dissolve"] > 0:
        ds.use_dissolve_smoke = True
        ds.dissolve_speed = P["dissolve"]
        ds.use_dissolve_smoke_log = True
    if P["noise"] > 0:
        ds.use_noise = True
        ds.noise_scale = P["noise"]
        ds.noise_strength = 1.2
        ds.noise_pos_scale = 2.0
        ds.noise_time_anim = 0.12
    for side in ("front", "back", "left", "right", "top", "bottom"):
        setattr(ds, "use_collision_border_" + side, False)
    ds.use_collision_border_bottom = True

    fl = emitter()
    fm = fl.modifiers.new("Fluid", 'FLUID')
    fm.fluid_type = 'FLOW'
    fs = fm.flow_settings
    fs.flow_type = 'SMOKE' if PRESET == "smoke" else 'BOTH'
    fs.flow_behavior = 'INFLOW'
    fs.flow_source = 'MESH'
    fs.surface_distance = 0.6 if PRESET in ("fire_big", "fire_puff") else 1.2
    fs.use_plane_init = False
    fs.fuel_amount = P["fuel"] if P["fuel"] > 0 else 1.0
    fs.temperature = P["temp"]
    fs.density = P["dens"]
    fs.smoke_color = (0.8, 0.8, 0.8)
    fs.subframes = 1
    fs.use_initial_velocity = True
    if PRESET == "smoke":
        fs.velocity_normal = 2.4
        fs.velocity_random = 1.5
        fs.velocity_coord = (0.0, 0.0, 0.6)
    else:
        fs.velocity_coord = (0.0, 0.0, {"torch": 0.8, "fire_puff": 2.2, "fire_big": 1.2}.get(PRESET, 0.6))
        fs.velocity_random = 0.3
    # break the emission up in space and time (flicker)
    tex = bpy.data.textures.new("FlowNoise", 'CLOUDS')
    tex.noise_scale = 0.35 if PRESET != "torch" else 0.12
    tex.noise_depth = 2
    tex.contrast = 1.6
    fs.use_texture = True
    fs.noise_texture = tex
    fs.texture_map_type = 'AUTO'
    fs.texture_size = 1.0
    bpy.context.preferences.edit.keyframe_new_interpolation_type = 'LINEAR'
    fl.modifiers["Fluid"].flow_settings.texture_offset = 0.0
    fl.keyframe_insert(data_path='modifiers["Fluid"].flow_settings.texture_offset', frame=1)
    fl.modifiers["Fluid"].flow_settings.texture_offset = end * 0.06
    fl.keyframe_insert(data_path='modifiers["Fluid"].flow_settings.texture_offset', frame=end)
    if P.get("pulse"):
        bpy.context.preferences.edit.keyframe_new_interpolation_type = 'CONSTANT'
        fl.modifiers["Fluid"].flow_settings.use_inflow = True
        fl.keyframe_insert(data_path='modifiers["Fluid"].flow_settings.use_inflow', frame=1)
        fl.modifiers["Fluid"].flow_settings.use_inflow = False
        fl.keyframe_insert(data_path='modifiers["Fluid"].flow_settings.use_inflow', frame=P["pulse"])
    fl.hide_render = True
    return dom, fl


def material(dom):
    mat = bpy.data.materials.new("Volume")
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    pv = nt.nodes.new("ShaderNodeVolumePrincipled")
    nt.links.new(pv.outputs[0], out.inputs["Volume"])
    pv.inputs["Density"].default_value = P["kd"]
    pv.inputs["Density Attribute"].default_value = "density"
    c = P["smoke_col"]
    pv.inputs["Color"].default_value = (c, c, c, 1.0)
    pv.inputs["Absorption Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    pv.inputs["Blackbody Intensity"].default_value = 0.0
    if P["ke"] > 0:
        fa = nt.nodes.new("ShaderNodeAttribute")
        fa.attribute_name = "flame"
        # emission ~ flame^1.4, colour from black-body 900 K (dull red) .. 2100 K (yellow)
        pw = nt.nodes.new("ShaderNodeMath")
        pw.operation = 'POWER'
        pw.inputs[1].default_value = 1.4
        nt.links.new(fa.outputs["Fac"], pw.inputs[0])
        st = nt.nodes.new("ShaderNodeMath")
        st.operation = 'MULTIPLY'
        st.inputs[1].default_value = P["ke"]
        nt.links.new(pw.outputs[0], st.inputs[0])
        nt.links.new(st.outputs[0], pv.inputs["Emission Strength"])
        tk = nt.nodes.new("ShaderNodeMath")
        tk.operation = 'MULTIPLY_ADD'
        tk.inputs[1].default_value = 1250.0
        tk.inputs[2].default_value = 850.0
        nt.links.new(fa.outputs["Fac"], tk.inputs[0])
        bb = nt.nodes.new("ShaderNodeBlackbody")
        nt.links.new(tk.outputs[0], bb.inputs["Temperature"])
        nt.links.new(bb.outputs[0], pv.inputs["Emission Color"])
    dom.data.materials.append(mat)


def setup_render():
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    cp = bpy.context.preferences.addons["cycles"].preferences
    for dev in ("OPTIX", "CUDA"):
        try:
            cp.compute_device_type = dev
            cp.get_devices()
            if any(d.type == dev for d in cp.devices):
                for d in cp.devices:
                    d.use = d.type == dev
                break
        except Exception:
            pass
    sc.cycles.device = 'GPU'
    smoke = PRESET == "smoke"
    sc.cycles.samples = 64 if smoke else 40
    sc.cycles.use_denoising = False
    sc.cycles.use_adaptive_sampling = False
    sc.cycles.max_bounces = 4 if smoke else 0
    sc.cycles.volume_bounces = 2 if smoke else 0
    sc.cycles.transparent_max_bounces = 16
    sc.cycles.volume_step_rate = 1.0
    sc.render.film_transparent = True
    sc.render.resolution_x, sc.render.resolution_y = P["px"]
    sc.render.resolution_percentage = 100
    sc.view_settings.view_transform = 'Standard'
    sc.render.image_settings.file_format = 'OPEN_EXR'
    sc.render.image_settings.color_depth = '16'
    sc.render.image_settings.color_mode = 'RGBA'
    w = bpy.data.worlds.new("Black")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0, 0, 0, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.0
    sc.world = w
    x0, x1, z0, z1 = P["cam"]
    cd = bpy.data.cameras.new("Cam")
    cd.type = 'ORTHO'
    cd.ortho_scale = max(x1 - x0, z1 - z0)
    cd.clip_start = 0.1
    cd.clip_end = 100.0
    cam = bpy.data.objects.new("Cam", cd)
    sc.collection.objects.link(cam)
    cam.location = ((x0 + x1) / 2, -20.0, (z0 + z1) / 2)
    cam.rotation_euler = (math.radians(90.0), 0.0, 0.0)
    sc.camera = cam


def bake(dom):
    t0 = time.time()
    with bpy.context.temp_override(scene=bpy.context.scene, object=dom, active_object=dom, selected_objects=[dom]):
        r = bpy.ops.fluid.bake_all()
    log("bake", r, "%.0f s" % (time.time() - t0))


def read_exr(path):
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    a = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(a)
    bpy.data.images.remove(img)
    return a.reshape(h, w, 4)[::-1].copy()      # top row first


def render_frames(tag):
    sc = bpy.context.scene
    frames = list(range(P["start"], P["start"] + (N + K if P["loop"] else N)))
    out = []
    t0 = time.time()
    for f in frames:
        sc.frame_set(f)
        path = os.path.join(OUT, "tmp_%s_%s.exr" % (PRESET, tag))
        sc.render.filepath = path
        bpy.ops.render.render(write_still=True)
        out.append(read_exr(path))
    log("render", tag, len(frames), "frames %.0f s" % (time.time() - t0))
    return np.stack(out)


def main():
    dom, fl = build()
    material(dom)
    setup_render()
    bake(dom)
    if PRESET == "smoke":
        sun_d = bpy.data.lights.new("Sun", 'SUN')
        sun_d.energy = 3.0
        sun_d.angle = math.radians(8.0)
        sun = bpy.data.objects.new("Sun", sun_d)
        bpy.context.scene.collection.objects.link(sun)
        passes = []
        # light coming from: right (+x), top (+z), left (-x), bottom (-z); the sun shines along its -Z
        for name, rot in (("right", (0.0, math.radians(90.0), 0.0)), ("top", (0.0, 0.0, 0.0)),
                          ("left", (0.0, math.radians(-90.0), 0.0)), ("bottom", (math.radians(180.0), 0.0, 0.0))):
            sun.rotation_euler = rot
            passes.append(render_frames(name))
        # (frames, h, w, 4 lights) lit straight colour + density alpha (same for every pass)
        lit = np.stack([p[..., 0] for p in passes], axis=-1)
        alpha = passes[0][..., 3:4]
        data = np.concatenate([lit, alpha], axis=-1)
    else:
        data = render_frames("fire")
    np.save(os.path.join(OUT, PRESET + "_frames.npy"), data.astype(np.float16))
    for f in os.listdir(OUT):
        if f.startswith("tmp_" + PRESET):
            os.remove(os.path.join(OUT, f))
    log("done", data.shape, "max %.3f" % float(data[..., :3].max()))


main()
