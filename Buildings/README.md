# Buildings for The Last Crusade

> **The game now uses the procedural citadel set** in [Workflows/citadel](Workflows/citadel/README.md): bigger, true-scale
> models for both cultures plus the siege wall kit, one shared texture-array material, pre-fractured `_frac.glb` files and
> `_site.glb` construction kits, written straight into `Crusade/assets/buildings` and `Crusade/assets/props`. The Blender
> scenes, catalog and GLBs below are the earlier set, kept for reference only.

Open [the catalog](Catalog.html) locally to filter the 24 models by faction or unit. Each image opens a 1600 × 1360 render with the matching character for scale. The GLB link downloads a standalone building with its paving and props. Keep the catalog and its subfolders together.

[Crusaders.blend](Crusaders.blend) and [Sultanate.blend](Sultanate.blend) are editable Blender 5.3 scenes. Each includes 12 named building objects, packed textures, studio lighting, an overview camera and one camera per building. The scale figures are used only in the preview renders.

| Crusader unit | Building | Sultanate unit | Building |
| --- | --- | --- | --- |
| King | [Royal keep](Crusaders/RoyalKeep.glb) | Sultan | [Emerald palace](Sultanate/EmeraldPalace.glb) |
| Knight | [Chapter house](Crusaders/ChapterHouse.glb) | Faris | [Stables](Sultanate/FarisStables.glb) |
| Spearman | [Pike barracks](Crusaders/PikeBarracks.glb) | Spear guard | [Citadel barracks](Sultanate/CitadelBarracks.glb) |
| Axeman | [Axe smithy](Crusaders/AxeSmithy.glb) | Axe guard | [Palace arsenal](Sultanate/PalaceArsenal.glb) |
| Duke | [Ducal manor](Crusaders/DucalManor.glb) | Emir | [Emir’s fort](Sultanate/EmirsFort.glb) |
| Baron | [Baron’s tower](Crusaders/BaronsTower.glb) | Wali | [Governor’s diwan](Sultanate/GovernorsDiwan.glb) |
| Farmer | [Harvest farm](Crusaders/HarvestFarm.glb) | Farmer | [Waterwheel farm](Sultanate/WaterwheelFarm.glb) |
| Villager | [Village bakehouse](Crusaders/VillageBakehouse.glb) | Water carrier | [Fountain house](Sultanate/FountainHouse.glb) |
| Monk | [Monastery](Crusaders/Monastery.glb) | Scribe | [Manuscript library](Sultanate/ManuscriptLibrary.glb) |
| Bishop | [Cathedral](Crusaders/Cathedral.glb) | Qadi | [Mosque court](Sultanate/MosqueCourt.glb) |
| Archer | [Fletcher’s range](Crusaders/FletchersRange.glb) | Bowman | [Bowyer’s yard](Sultanate/BowyersYard.glb) |
| Standard-bearer | [Banner gate](Crusaders/BannerGate.glb) | Standard-bearer | [Signal tower](Sultanate/SignalTower.glb) |

## Placement

The [Crusader manifest](Crusaders.json) and [Sultanate manifest](Sultanate.json) use the exact character filenames without the extension as keys. Each entry contains the model path, preview path, footprint width and depth in metres, and total height including flags and finials. Paths are relative to this folder.

GLBs use +Y up and +Z toward the entrance. Each origin is at ground level in the center of the rectangular base. The paved surface is 0.17 m above the origin. Place a unit’s ground pivot at that height when standing on the paving. The buildings are static exterior models for a strategy game. Doors, flags and the waterwheel are fixed. Interiors, collision shapes, navigation and gameplay logic are outside the asset files.

## Rebuild

The 18 tileable material textures in [Textures](Textures/) were generated in ComfyUI using Z-Image Turbo and seamless tiling. The matching API graphs are in [Workflows](Workflows/). Blender builds the geometry, UVs and fixtures procedurally. The GLBs embed their color textures and material values. The packed Blender scenes also use shader bump for surface relief.

From the project root, the following commands rebuild and overwrite the exports and preview images. The renderer is configured for OptiX on this workstation.

```powershell
blender -b --factory-startup --python-exit-code 3 -P Buildings/Workflows/studio.py -- Crusaders final
blender -b --factory-startup --python-exit-code 3 -P Buildings/Workflows/studio.py -- Sultanate final
blender -b --factory-startup --python-exit-code 3 -P Buildings/Workflows/verify.py
python Buildings/Workflows/catalog.py
```

To regenerate a texture, run `python Buildings/Workflows/surfaces.py Slate` with the local ComfyUI instance running on port 8188. Use the desired material name in place of Slate. Copy the completed PNG from ComfyUI’s `output/TheLastCrusade/Architecture` folder to `Buildings/Textures/Slate.png` before rebuilding. Omitting the material name queues all 18.
