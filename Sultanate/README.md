# The Sultanate

Twelve original Muslim characters for The Last Crusade. The designs draw on the Ayyubid era and use a gold eight-pointed star on the shield and standard. The roles below match the opposing roster for gameplay. The costumes are artistic interpretations.

Open [Guard.blend](Rigged/Guard.blend) for the three melee units or [Sultanate.blend](Rigged/Sultanate.blend) for the other nine. Both Blender 5.3 scenes include textures and open in Pose Mode. The unrigged sources are [Guard.blend](Guard.blend), [Sultanate.blend](Sultanate.blend) and [Units](Units/).

## Guard

[![Spearguard, faris and axe guard](Previews/Guard.png)](Previews/Guard.png)

| Rigged GLB | Equipment | Opposing role |
| --- | --- | --- |
| [Spearguard](Rigged/Units/Spearguard.glb) | Long spear, lamellar armor and green tunic | Spearman |
| [Faris](Rigged/Units/Faris.glb) | Curved sword, round shield and mail | Knight |
| [Axe guard](Rigged/Units/AxeGuard.glb) | Double-headed poleaxe and red coat | Axeman |

[Rear view](Previews/GuardReverse.png) · [Pose test](Rigged/Guard_Pose.png)

## Court

[![Emir, sultan and wali](Previews/Court.png)](Previews/Court.png)

| Rigged GLB | Equipment | Opposing role |
| --- | --- | --- |
| [Emir](Rigged/Units/Emir.glb) | Fur-trimmed blue coat, mail and carried helmet | Duke |
| [Sultan](Rigged/Units/Sultan.glb) | Emerald turban ornament, green mantle and sheathed sword | King |
| [Wali](Rigged/Units/Wali.glb) | Saffron coat, red turban and ivory-colored cane | Baron |

## Village

[![Farmer, water carrier and scribe](Previews/Village.png)](Previews/Village.png)

| Rigged GLB | Equipment | Opposing role |
| --- | --- | --- |
| [Farmer](Rigged/Units/Grower.glb) | Long-handled pick and linen tunic | Farmer |
| [Water carrier](Rigged/Units/Weaver.glb) | Terracotta jug, red dress and cream scarf | Villager |
| [Scribe](Rigged/Units/Scribe.glb) | Leather-bound manuscript and brown robe | Monk |

## Judge and retainers

[![Standard-bearer, qadi and bowman](Previews/ScholarAndGuard.png)](Previews/ScholarAndGuard.png)

| Rigged GLB | Equipment | Opposing role |
| --- | --- | --- |
| [Standard-bearer](Rigged/Units/AlamBearer.glb) | Green and gold banner, mail and helmet | Standard-bearer |
| [Qadi](Rigged/Units/Qadi.glb) | Brass-topped staff, green book and black robe | Bishop |
| [Bowman](Rigged/Units/Bowman.glb) | Recurve bow, quiver and leather armor | Archer |

[Nine-unit lineup](Previews/Sultanate.png) · [Pose test](Rigged/Sultanate_Pose.png)

## Posing and retargeting

The rigs follow the [same control layout](../Rigged/README.md) as the Crusaders. Select the armature ending in “Rig” and enter Pose Mode. Move the hand and foot boxes with G and rotate them with R. The diamonds control elbow and knee direction. Use **Carry** for the sultan, water carrier and scribe to move both hands together. The four IK sliders under Object Properties → Custom Properties default to 1. Set a limb's slider to 0 for direct bone rotation.

The GLBs use metres, +Y up and +Z forward, with 23 shared joints and at most four weights per vertex. Stances and proportions differ, so calibrate the rest pose for each character when retargeting. Bake the control motion to the skeleton when exporting new clips from Blender.

The previews show temporary test poses. No animation clips are included. The hands have fixed grips and the faces have no expression controls. Parts of the equipment and fabric share geometry with the body. Large swings and long strides can stretch those areas. The bow, arrow and banner follow the grip and have no independent draw or cloth simulation.

## Rebuilding

The [ComfyUI API workflows](Workflows/) use Z-Image Turbo for references and Pixal3D with TRELLIS.2 VAEs for reconstruction. The [reference images](References/) and portrait crops are included. The raw guard job named MaceGuard produced a double-headed axe, so the finished character is named AxeGuard. Joint placements, portrait coordinates and geometry repairs apply to these specific outputs.

From the project root, the following optional commands submit new jobs to the local ComfyUI instance on port 8188. Wait for the reference batch to finish before submitting meshes. The mesh step copies the latest references into the project and the ComfyUI input folder.

```powershell
python Sultanate/Workflows/generate.py refs
python Sultanate/Workflows/generate.py mesh
python Sultanate/Workflows/portraits.py
```

The next commands overwrite the finished assets using the latest local ComfyUI exports in `output/TheLastCrusade/Sultanate`. The finishing scripts use NumPy and SciPy and share modules in the project's Workflows folder. The renders use Blender 5.3 and OptiX.

```powershell
Set-Location Sultanate
python Workflows/finish.py
python Workflows/skin.py
blender -b --factory-startup --python-exit-code 3 -P Workflows/studio.py -- guards
blender -b --factory-startup --python-exit-code 3 -P Workflows/studio.py -- final
foreach ($scene in 'Guard','Sultanate') {
    blender -b "$scene.blend" --python-exit-code 3 -P ../Workflows/Rigging/studio_rigs.py -- --roster Workflows/bind_pose.json
    blender -b "Rigged/$scene.blend" --python-exit-code 3 -P ../Workflows/Rigging/pose_test.py -- render
}
blender -b --factory-startup --python-exit-code 3 -P ../Workflows/Rigging/check_glb.py -- --roster Workflows/bind_pose.json
```
