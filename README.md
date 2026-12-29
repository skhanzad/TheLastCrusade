# The Last Crusade

## Holy War 1187

Lead a warband across the Levant, build a stronghold, and command armies in real time. Select a regiment and press **B** to fight as one of its soldiers.

**[Download for Windows x64](https://github.com/skhanzad/TheLastCrusade/releases/download/v0.1.0/TheLastCrusade-v0.1.0-Windows-x64.zip)** · [Release notes and trailers](https://github.com/skhanzad/TheLastCrusade/releases/tag/v0.1.0) · [Controls](Crusade/README.md#controls)

Extract the entire ZIP and run `TheLastCrusade.exe`. Keep the `.pck` file next to it. The first battle takes longer while the game prepares the terrain and animations.

**[Sponsor me on PayPal](https://paypal.me/sourenak)** to support development of The Last Crusade.

### Running from source

The current RTS lives in [Crusade](Crusade/README.md). Open [Crusade/project.godot](Crusade/project.godot) in Godot 4.8, let the first asset import finish, then press **F5**. See [the architecture guide](Crusade/ARCHITECTURE.md) for the game modules.

### Getting the source

Install Git and [Git LFS](https://git-lfs.com/) before cloning.

```sh
git lfs install
git clone https://github.com/skhanzad/TheLastCrusade.git
cd TheLastCrusade
git lfs pull
```

The repository includes both Godot projects, game assets, Blender scenes and production workflows. Local builds, editor caches, downloaded Python packages and intermediate renders stay on the build machine. The game runs from the checked-in assets without regenerating them in Blender or ComfyUI.

To build the Windows version, install the matching Godot export templates and select **Project → Export → Windows Desktop** in the main game. Keep the resulting executable and PCK together. Use GitHub Releases for distributing builds.

## Hold the Pass

The earlier prototype lives in [Frontier/Game](Frontier/Game/project.godot). Press Space to start the siege, or use 6 and 7 between waves to inspect the animals and their gaits.

The [field guide](Frontier/README.md) covers the [Godot project](Frontier/Game/project.godot), [siege and defense kit](Frontier/Kit/FieldKit.blend), [rigged animals](Frontier/Kit/Animals.blend), and [reusable terrain](Frontier/Game/PassTerrain.scn).

![Hold the Pass](Frontier/Previews/Battle.png)

## Buildings

Browse the [24 buildings by unit](Buildings/Catalog.html) or open the [asset guide](Buildings/README.md). The [Crusader](Buildings/Crusaders.blend) and [Sultanate](Buildings/Sultanate.blend) scenes each have twelve buildings. Individual GLBs are in [Buildings/Crusaders](Buildings/Crusaders/) and [Buildings/Sultanate](Buildings/Sultanate/).

## The Sultanate

The [Muslim faction roster](Sultanate/README.md) includes twelve Ayyubid-inspired characters. Open the rigged [guard](Sultanate/Rigged/Guard.blend) or [court, village and retainers](Sultanate/Rigged/Sultanate.blend) in Blender, or use the [individual skinned GLBs](Sultanate/Rigged/Units/).

## Rigged units

Open [Crusaders](Rigged/Crusaders.blend) or [Realm](Rigged/Realm.blend) in Blender to pose the units. The [rigging guide](Rigged/README.md) links to all twelve [skinned GLBs](Rigged/Units/) and explains the controls. The original scenes and models linked below remain static.

## The realm

[Open the Blender scene](Realm.blend) or [view all nine units](Previews/Realm.png). The scene has a wide camera and three group cameras. See the [court](Previews/Court.png), [village](Previews/Village.png), and [church and guard](Previews/ChurchAndGuard.png).

| Unit | Equipment | Triangles | Height with equipment |
| --- | --- | ---: | ---: |
| [King](Units/King.glb) | Ermine mantle, jeweled crown and sword | 50,742 | 1.945 m |
| [Duke](Units/Duke.glb) | Lion surcoat, fur collar and great helm | 48,658 | 1.832 m |
| [Baron](Units/Baron.glb) | Feathered cap, green tunic and poleaxe | 48,506 | 1.921 m |
| [Farmer](Units/Farmer.glb) | Straw hat and pitchfork | 48,247 | 1.766 m |
| [Villager](Units/Villager.glb) | Linen headscarf and apple basket | 48,819 | 1.646 m |
| [Monk](Units/Monk.glb) | Franciscan habit and open manuscript | 48,044 | 1.760 m |
| [Bishop](Units/Bishop.glb) | Mitre, crozier and prayer book | 49,048 | 1.999 m |
| [Archer](Units/Archer.glb) | Hood, bow and quiver | 48,600 | 1.940 m |
| [StandardBearer](Units/StandardBearer.glb) | Cross banner and mail | 52,430 | 2.170 m |

These are static characters in fixed poses, including their clothing and equipment. Each GLB uses metres, +Y up and +Z forward. It includes the model and its materials. Keep alpha blending enabled on the portrait material to preserve the transition into the head. Fine hair, hands and fabric details can look uneven at close range.

## Crusaders

Open [Crusaders.blend](Crusaders.blend) for the lit lineup or import any GLB in Units on its own. See the [front](Previews/Crusaders.png) and [back](Previews/Reverse.png) renders.

| Unit | Equipment | Triangles | Full height |
| --- | --- | ---: | ---: |
| [Knight](Units/Knight.glb) | Sword, heater shield, brass-trimmed great helm | 55,148 | 1.842 m |
| [Spearman](Units/Spearman.glb) | Leaf-bladed spear, kettle helm | 54,758 | 2.032 m including spear |
| [Axeman](Units/Axeman.glb) | Double-bladed axe, dark conical helm | 54,120 | 1.877 m |

Each original GLB contains a static posed mesh with embedded 2K base color, packed occlusion/roughness/metallic and normal maps, plus a 1K steel texture. The origin is at ground level between the boots. The units face +Z with +Y up. Use the [rigged versions](Rigged/Units/) for animation.

## Rebuilding

Workflows contains ComfyUI API prompts. Z-Image Turbo generated the references. The final 3D prompts use BiRefNet, MoGe, Pixal3D and the TRELLIS.2 VAEs. To submit the knight prompt to a running local ComfyUI instance, run the following in PowerShell from the project root. The input folder already contains TLC_Knight.png on this machine. For a fresh installation, copy References/Knight.png to that input name first.

```powershell
$graph = Get-Content -Raw Workflows/Knight_3D.json | ConvertFrom-Json
$body = @{ prompt = $graph } | ConvertTo-Json -Depth 60
Invoke-RestMethod -Uri http://127.0.0.1:8188/api/prompt -Method Post -ContentType application/json -Body $body
```

ComfyUI saves raw GLBs under output/TheLastCrusade. The original runs used Knight_00003.glb, Spearman_00003.glb and Axeman_00003.glb. The final models include separately modeled helmets and adjustments for scale, stance and materials. To apply them again, run the following from the project root using Python with NumPy and SciPy. This overwrites the named unit. Change Knight to Spearman or Axeman for the other two.

```powershell
python Workflows/Finishing/build.py Knight "path/to/raw/Knight_00003.glb"
```

Fitting parameters are specific to these reconstructions. New generations can vary. Workflows/Finishing/studio.py builds the preview scene in Blender 5.3 with Cycles and OptiX. Running it with the argument final overwrites the scene and both previews.

### Rebuilding the nine additional units

Each unit has a text-to-image prompt and a matching 3D prompt in Workflows. For example, King_3D.json reads TLC_King.png from the ComfyUI input folder. The Portraits.json prompt extracts facial texture tiles for the eight unhelmeted units. The generated tiles are included in References/Portraits.

From the project root, the following commands rebuild the GLBs from this machine's latest raw ComfyUI exports and then recreate the packed scene and previews. They overwrite the outputs. Supply one or more names after realm.py to limit the rebuild. The portrait coordinates and equipment repairs are specific to this generation.

```powershell
python Workflows/Finishing/realm.py
blender --background --factory-startup --python Workflows/Finishing/realm_studio.py -- final
```
