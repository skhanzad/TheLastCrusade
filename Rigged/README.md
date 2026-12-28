# Posing the twelve units

Use the Blender 5.3 scenes for the full controls. The individual GLBs contain the skinned characters and their shared 23-joint hierarchy. Both formats include textures. The original static models remain in [the source folder](../Units/).

| Blender scene | Posed preview | Individual GLBs |
| --- | --- | --- |
| [Crusaders](Crusaders.blend) | [Trio](Crusaders_Pose.png) | [Knight](Units/Knight.glb), [Spearman](Units/Spearman.glb), [Axeman](Units/Axeman.glb) |
| [Realm](Realm.blend) | [Full roster](Realm_Pose.png) | [Farmer](Units/Farmer.glb), [Villager](Units/Villager.glb), [Monk](Units/Monk.glb), [Duke](Units/Duke.glb), [King](Units/King.glb), [Baron](Units/Baron.glb), [Standard bearer](Units/StandardBearer.glb), [Bishop](Units/Bishop.glb), [Archer](Units/Archer.glb) |

## Blender controls

The scenes open in Pose Mode with the knight or king selected. To switch characters, enter Object Mode, select the desired armature ending in “Rig” in the Outliner and return to Pose Mode. Left and right refer to the character's own sides.

| Control | How to use it |
| --- | --- |
| Root | Move or rotate the floor ring to place the whole unit. |
| Hips, Spine, Chest, UpperChest | Lower the hips or turn the torso. The foot targets stay with the root. |
| Neck, Head | Rotate to direct the gaze. |
| IK_Hand.L and IK_Hand.R | Move a box with G or rotate it with R to pose a wrist. |
| Carry | Move this larger box to pose both hands together on the king, axeman, monk and villager. Keep both wrist targets within reach. |
| IK_Foot.L and IK_Foot.R | Move or rotate a foot. Rotate the Toes bone separately for toe bends. |
| Pole_Elbow and Pole_Knee | Move the diamond on the relevant side to guide the bend. |

Each armature has four sliders in **Object Properties → Custom Properties**. A value of 1 enables inverse kinematics for that limb. Set it to 0 for direct rotation of the limb bones. Switching does not automatically match poses. To reset a pose, select all bones in Pose Mode, clear location, rotation and scale with Alt+G, Alt+R and Alt+S, and return the sliders to 1.

## Animation and export

The GLBs use metres, +Y up, +Z forward and up to four weights per vertex. The bind poses follow the original stances, so account for the rest rotations when retargeting. The Blender targets, pole controls and drivers stay in the Blender scenes. Bake evaluated motion onto the skeletal joints when exporting a new animation. The previews show test poses. No animation clips are included.

Hands have fixed grips. There are no finger or facial controls. Parts of the clothing and equipment share geometry with the body. Use moderate movements and check the shield, sword, sleeves, long robes and two-handed props from several angles. Wide gestures or strides can stretch those surfaces. Cloth and equipment have no separate physics.

## Rebuilding and testing

Run from the project root with NumPy, SciPy and Blender 5.3 available. The first two steps regenerate the rigged copies from the static files. The final steps test the imported GLBs and render temporary poses without saving them to the scenes.

```powershell
python Workflows/Rigging/bind.py
foreach ($scene in 'Crusaders','Realm') {
    blender -b "$scene.blend" --python-exit-code 3 -P Workflows/Rigging/studio_rigs.py
}
blender -b --factory-startup --python-exit-code 3 -P Workflows/Rigging/check_glb.py
foreach ($scene in 'Crusaders','Realm') {
    blender -b "Rigged/$scene.blend" --python-exit-code 3 -P Workflows/Rigging/pose_test.py -- render
}
```

Use `-- check` in place of `-- render` to skip rendering. The render option uses the local OptiX setup.
