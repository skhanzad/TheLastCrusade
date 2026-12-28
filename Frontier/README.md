# The Last Crusade · Hold the Pass

[Launch the Windows game](Release/TheLastCrusade.exe) · [Portable ZIP](TheLastCrusade-Windows.zip) · [Open in Godot 4.8](Game/project.godot)

Keep the executable and its PCK in the same folder. If using the ZIP, extract it before launching. The project runs from the existing Windows folder without Blender or ComfyUI. In Godot, open project.godot and press F5. The script builds the battlefield when the game starts.

![The gate under attack](Previews/Battle.png)

## Play the defense

Survive three assaults with the gate still standing. The archers and guard fight automatically. Aim at the ground just ahead of approaching troops. Each weapon reloads independently, so rotate between shots. Concentrate on the covered rams and siege towers before they reach the gate. The green markers belong to the guard. Red markers belong to attackers.

| Input | Order |
| --- | --- |
| Space or Enter | Begin the next wave, center the battle during a wave, resume or replay |
| 1, 2, 3 | Select ballista, mangonel or trebuchet |
| Left click, right click | Fire at the ground, cycle weapons |
| 4 | Deploy an axeman for 35 supplies, up to ten guards |
| 5 | Repair up to 139 of the gate’s 500 health for 45 supplies |
| 6, 7 | Between waves, inspect the next animal or cycle its animation |
| WASD, arrow keys or middle drag | Pan the camera |
| Mouse wheel, F | Zoom at the pointer, return to the gate |
| H, P or Esc | Pause and show controls |
| M | Toggle sound effects |
| R, Q | Restart or quit while paused or after a battle |

Each defeated soldier earns four supplies. A defeated siege engine earns fifteen. Clearing an assault restores the surviving guards and adds 55 supplies.

## Asset library

![Six pieces of siege equipment](Previews/Siege.png)

Open [FieldKit.blend](Kit/FieldKit.blend) for the assembled objects. The 44 individual GLBs include their materials and use metre scale. [Parts.json](Kit/Parts.json) lists each prop’s moving parts, including Blender’s numeric suffixes. The game uses a smaller selection of the existing [unit](../Rigged/README.md), [Sultanate](../Sultanate/README.md) and [building](../Buildings/README.md) libraries.

| Folder | Contents |
| --- | --- |
| [Siege](Kit/Siege/) | Ballista with swivelling carriage, mangonel, counterweight trebuchet, ram with sliding log, tower with drawbridge, ladder |
| [Defenses](Kit/Defenses/) | Kingdom and Sultanate wall sections, towers, hinged gates, stairs and ruins, plus timber palisade and stakes |
| [Supplies](Kit/Supplies/) | Timber, ore, hay, crates, barrels, jars, ammunition, tools, spear rack, wagon, trough and training target |
| [Field](Kit/Field/) | Camp, caravan tent, bridge, rock, palm, cypress, well and fountain |
| [Ground](Game/Assets/Ground/) | Grass, scrub, road, sand, gravel, cliff and bark textures |
| [Animals](Kit/Animals/) | Destrier, courser, pack camel, ox, sheep and goat |

Use six-metre wall spacing along local X. Rotate 90 degrees to turn a corner. Siege mechanisms have separate pivot objects. Their game motion comes from [game.gd](Game/game.gd). The ladder, palisade, ruins and several supply pieces are available for other maps.

[PassTerrain.scn](Game/PassTerrain.scn) can be placed in another scene inside this project. It includes the 156.8 m square valley, ground collision, water and bridge. [world.gd](Game/world.gd) builds the live version, places the fort and camps, and sets the lighting. [terrain.gdshader](Game/terrain.gdshader) blends six ground surfaces. See the [valley overview](Previews/Valley.png) and [gate](Previews/Gate.png).

## Animals and future cavalry

![The six animal rigs in Blender](Previews/Animals.png)

Open [Animals.blend](Kit/Animals.blend) or import one of the skinned GLBs. Every animal has Idle and Walk clips. Both [Destrier](Kit/Animals/Destrier.glb) and [Courser](Kit/Animals/Courser.glb) also have Trot. These are looping in-place animations. The game previews them without translating the animal. The non-horse rigs have 24 joints. Each horse has 27.

The glTF horses face +Z with +Y up. Each has a RiderSocket bone under Back, plus Stirrup_L and Stirrup_R. The default saddle heights are 1.693 m for the destrier and 1.647 m for the courser. Godot adds a BoneAttachment3D named RiderMount on each horse and stores it in world.mounts in the same order as world.horses. A future seated soldier can be parented to that attachment with the pelvis aligned to its origin. Use the stirrup bones as foot targets. See the [horses in the courtyard](Previews/Stable.png).

This is one playable defensive mission. Combat uses scripted movement and distance checks. The terrain has collision, while the prop library consists of render meshes and articulated parts. Mounted soldiers, rider poses, free-form construction, harvesting and a campaign remain future work.

## Rebuild and verify

The [workflow folder](Workflows/) includes the ComfyUI API graphs and Python scripts. The [six animal references](References/) are included. Run the scripts from the repository root. Regenerating the raw animal meshes requires the local ComfyUI models, matching input names and the Comfy Desktop output layout in measure.py. Newly generated shapes may need different rig landmarks.

1. Use generate.py with the animals, mesh or ground argument for the local ComfyUI queues. Let the reference queue finish before starting mesh generation. Ground tiles reside in Game/Assets/Ground.
2. Run animals.py with NumPy and SciPy for weighted skinning and gait clips. Run kit.py in Blender 5.3 for the prop library. These scripts use the repository’s finishing and architecture helpers.
3. Run beasts.py and armory.py with Blender for the packed animal library and previews. check_rigs.py reopens the saved library and samples mesh deformation for all 14 clips.
4. Run stage.py with Python to stage the game assets. Import Game/project.godot with Godot 4.8. To refresh the terrain snapshot, run Godot with `--headless --path Frontier/Game --script ../Workflows/terrain.gd`.
5. Export with the Windows preset. For automated checks, launch the game with `--headless --fixed-fps 60 --quit-after 500 -- --verify --realtime-step`. Substitute `--lose` for the unattended defense or `--controls` for the input test.

The 44 GLBs passed Khronos glTF validation with zero errors and warnings. Tests on the packaged Windows build at a 1/60 s simulation step cleared all 48 attackers with automated fire and lost in the second wave without player intervention.

