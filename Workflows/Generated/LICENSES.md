# Generated content: models, licences and provenance

Everything under `Crusade/assets/generated/` was produced locally on this workstation with ComfyUI
(desktop 0.50) and Blender 5.3. No cloud/API node was used. Every submitted graph is saved in
`graphs/<job>.json`; `jobs.jsonl` lists each job's prompt, seed, size and output file; `gpu_log.csv`
has the GPU seconds per job. The chosen candidate for each shipped asset is named in the `PICKS`/`PICK`
tables of `decals.py`, `ground.py`, `props.py` (references in `refs/`) and `ui.py`.

## Models used

| Model (file) | Role | Licence (as published) | Commercial use |
| --- | --- | --- | --- |
| Z-Image Turbo (`z_image_turbo_int8_convrot.safetensors`), Tongyi-MAI / Alibaba | text-to-image | Apache-2.0 (Hugging Face model card `Tongyi-MAI/Z-Image-Turbo`) | Yes |
| Qwen3-4B text encoder (`qwen_3_4b_fp8_mixed.safetensors`) | Z-Image prompt encoder | Apache-2.0 | Yes |
| `ae.safetensors` (FLUX-family autoencoder shipped with Z-Image) | image VAE | Apache-2.0 as redistributed in the Z-Image repo; the FLUX.1-*dev* copy of this VAE is non-commercial, so confirm which copy is installed before release | Yes (Z-Image/schnell copy) |
| Pixal3D (`pixal3d_int8_convrot.safetensors`), TencentARC | image-to-3D flow model | MIT according to the current README on Hugging Face (`TencentARC/Pixal3D`). An earlier "pixal3d-license" had custom terms and the model card is EU-gated (`extra_gated_eu_disallowed`) | Probably yes. Check the LICENSE/NOTICE at release time |
| TRELLIS.2 shape/texture VAEs (`trellis_2_*_vae_bf16`), Microsoft | 3D latent decode | MIT (model card `microsoft/TRELLIS.2-4B`) | Yes for the weights. The upstream *reference code* uses nvdiffrast/nvdiffrec (NVIDIA Source Code Licence, non-commercial). ComfyUI's native nodes are a reimplementation, but have counsel confirm |
| DINOv3 ViT-L (`dino_v3_L_naf_fp32`), Meta | image conditioning for Pixal3D | DINOv3 Licence (custom; permits commercial use under an acceptable-use policy) | Yes, subject to the AUP |
| MoGe-2 (`moge_2_vitl_normal_fp16`), Microsoft | camera FOV estimate | MIT | Yes |
| BiRefNet (`birefnet.safetensors`) | background removal in the 3D graph | MIT code. The general weights were trained partly on DIS5K, which is a research dataset | Probably yes. Low risk because it only produces masks |

### Procedural assets (no ML model involved)
ComfyUI was stalled for about an hour (VRAM thrashing), so several assets were built procedurally on the CPU. Their only inputs are the
project's own library textures (Buildings/Textures, Crusade/assets/ground), read only and embedded in the GLBs.
- Blender `proc_props.py`: RuinedColumn, Haystack, MudBrickHouse, LevantHouse_B, FarmCart,
  and P2 VillageWell, CrusaderGraves, MarketStall, Watermill. Extra textures come from `tex_extra.py` and `textures/`.
- `proc_tents.py`: CrusaderPavilion, AyyubidTent, using atlases from `tent_atlas.py`.
- `proc_palms.py`: DatePalm_A/B and Reeds_A, using atlases from `palm_atlas.py`.
- `make_veg.py`: OliveTree_A/B are a TRELLIS trunk plus alpha cards. Shrub_A (sage-like) and Shrub_B (spiny burnet) are
  cards only. All four atlases are built from Z-Image sprigs (`foliage.py`). `tint_atlas.py` is the old GPU-down fallback.
- DesertBoulder_A/B and DeadTree are TRELLIS meshes (`cand/`, finished by `finish_props.py`). The procedural versions
  are kept as `final/proc_*.glb`.
- 2D files: `crests.py` makes both crests (exact heraldry, chosen over the Z-Image crest candidates). The icons are Z-Image
  picks cut out with BiRefNet (`ui.py mask`/`finish`), and parchment.png is a Z-Image seamless tile. `icons.py` and
  `parchment.py` are CPU fallbacks for those.
- `ui_fallback.py` contains the superseded CPU crop versions of the loading screens. key_art and loading_1..3 are
  Z-Image picks (see `ui.py` PICK). key_art uses seed 81042 with the second prompt and the CROP box. loading_3 is the
  second prompt, seed 81331.

### Faction UI art (2026-12, `ui_art2.py`, `ui_ornament.py`)
- `ui_art2.py` (Z-Image Turbo, local ComfyUI, "grim/gothic" mood): `key_art.png` (1280x720 + 2x hires pass, seed 92101+11k),
  `loading_crusader_1/2.png` and `loading_sultanate_1/2.png` (1920x1080). Picks are in its `PICK` table (candidate s0 = base
  seed, s1 = base seed + 11). The previous key_art and crests are kept in `preview/old_ui/`; `loading_1..3` remain only
  as fallbacks.
- `eagle.png` is the Z-Image candidate `ui2_eagle_s1` (seed 92601+11), mirrored, cut out and recoloured gold by
  `ui_ornament.py`. The eagle of Saladin is always gold on lapis, never black on gold (which would read as imperial arms).
- `ui_ornament.py` is fully procedural (numpy/PIL, no model): the two 9-patch frames (illuminated border / inlaid brass and
  tile), `pattern_girih` (Kashan star-and-cross), `pattern_diaper`, `cross_jerusalem`, `cross_pattee`, `star8`, the
  minimap rings (rose window / astrolabe), divider centre pieces, wax seal / brass medallion, lancet and horseshoe niches,
  and the two crests (`crest_crusader`: gold cross potent between four crosslets on silver, the arms of Jerusalem;
  `crest_sultanate`: the gold eagle on lapis in a brass shield with a yellow band). Preview: `preview/ui_ornament_sheet.png`.

### Grand-campaign UI art (2026-12, `campaign_ui.py`, `campaign_heraldry.py`)
- `campaign_ui.py` (Z-Image Turbo, local ComfyUI, grim/gothic oil-painting mood) makes the settlement and encounter
  paintings in `Crusade/assets/generated/ui/campaign/`: `town_<crusader|sultanate>_<castle|city|village>.jpg`,
  `enc_field.jpg`, `enc_siege.jpg`, `enc_raid.jpg` and `enc_bandits.jpg` (1536x864 candidates, finished to 1280x720 jpg).
  Prompts and seeds are in its `TABLE`: candidate s0 = base seed, s1 = base seed + 11. Reviewed picks are in `PICK`;
  everything else uses s0. `enc_field` v1 (83701) and v2 (83711) were rejected because they showed crosses on the
  Ayyubid banners and plate armour. v3 (83721) shows distant armies without emblems.
- `campaign_heraldry.py` is procedural (numpy/PIL/scipy, no model). It makes the realm crests `crest_tripoli.png` (the Cross
  of Toulouse, voided and pommetty, gold on red), `crest_antioch.png` (a silver cross pattee on blue) and `crest_nizari.png`
  (a plain geometric eight-pointed star on ivory). They are drawn on the existing `crest_crusader` / `crest_sultanate`
  frames. Jerusalem and the Ayyubids keep `crest_crusader` / `crest_sultanate`.
- Arabic UI lines added in `Crusade/campaign/ui/kit.gd` are realm names only: "الدولة الأيوبية" (the Ayyubid state) and
  "الدعوة النزارية" (the Nizari mission). The Latin lines are realm names only: Regnum Hierosolymitanum, Comitatus
  Tripolitanus and Principatus Antiochenus.

### Fonts (`Crusade/ui/fonts/`, all SIL Open Font License 1.1, from the google/fonts repository)
Each font's licence ships beside it as `<Family>_OFL.txt`.
- Cinzel, EB Garamond, Noto Sans Symbols / Symbols 2 (already present).
- Uncial Antiqua (crusader display headings), UnifrakturMaguntia (Latin flavour lines in blackletter).
- Reem Kufi (Arabic Kufic display lines), Amiri Regular/Bold (Arabic Naskh lines).

The generated pixels and meshes are outputs, not model weights. Apache-2.0 and MIT place no restrictions on
outputs. This note is engineering due diligence, not legal advice. Re-check the model cards before the Steam release.

### Campaign map geography (2026-12, `Crusade/campaign/map/tools/`)
- **Elevation:** NOAA National Centers for Environmental Information (2022), *ETOPO 2022 15 Arc-Second Global
  Relief Model*, tiles `ETOPO_2022_v1_15s_N45E030_surface.tif` and `..._N30E030_surface.tif`
  (https://www.ncei.noaa.gov/products/etopo-global-relief-model, doi:10.25921/fd45-gt74). It is a US Government
  work in the **public domain**, so commercial use is allowed. Credit NOAA NCEI as above. The raw tiles are not
  shipped: `build_campaign_data.py` crops 29.6–37.4 N / 31.6–39.4 E, resamples to 0.5 km, and `bake_res.gd`
  writes the compact layers in `Crusade/assets/campaign/` (height, water, class, climate, cover, travel, reach,
  anchor, flora, geo.json). The same two tiles also give the 2 km backdrop of the surrounding lands, 25–42.5 N /
  30–45 E (`beyond.res`, `beyond_cov.res`, `beyond.json`). Its river lines and irrigated strips (Nile, Euphrates,
  Tigris) and rainfall proxy are hand-authored.
- **Everything else in that folder is hand-authored in `build_campaign_data.py`** from general historical and
  geographical knowledge. That covers 1187 lake levels (Hula, Antioch, Galilee, Dead Sea), river courses,
  marshes (Hula, Ghab, Amuq, Kabbara, Na'aman, Matkh, Utaybah, the Nile delta lagoons), fords, the road
  network, the rainfall model and forest regions. No third-party dataset was used.
- **Map buildings** (`assets/campaign/meshes/`) are re-baked (`bake_meshes.gd`) from the project's own building,
  wall and prop GLBs. Map figures reuse the project's unit and mount `_far.glb` models, baked at runtime into
  `user://campaign_cache/`. Trees, reeds and rocks are procedural meshes in `flora_view.gd`.

## Motion capture (unit animations)
The human unit animations in `Crusade/assets/units/*.glb` (Walk, Run, Idle, Work) are retargeted from the
CMU Graphics Lab Motion Capture Database (BVH conversion by cgspeed), stored as raw data in
`Workflows/Animation/mocap/cmu/` and processed by `Workflows/Animation/bvh.py`, `retarget.py` and `mclips.py`.
The attack, guard and block timing was studied from the CMU swordplay and chopping takes (02_07..09, 79_01, 80_71).
Licence: free for use in research and commercial projects worldwide. Only reselling the raw data is not allowed.
Required attribution:

> The data used in this project was obtained from mocap.cs.cmu.edu.
> The database was created with funding from NSF EIA-0196217.

Takes used: 07_01 (walk), 09_01 (run), 137_41 (idle), 80_71 (chopping work).

## Trailer (`Workflows/Trailer/`, `Crusade/cinema/`)
The trailer is filmed in the game itself (`Crusade/Cinema.tscn`, the shot list `cinema/shotlists/trailer.gd`), so its
pictures and in-game sounds carry the licences of the assets above.
- **Score:** ACE-Step 1.5 turbo, run locally in ComfyUI (`gen_score.py`; same model files and licences as
  `Workflows/Audio/LICENSES.md`: Apache-2.0 / MIT, no restriction on outputs). Seeds `1187*7 + 131*k`, cue tags and
  lyrics structure are in the script, every run is in `score/raw/gen_log.json`. `pick_score.py` ranks the candidates
  against the film's loudness arc (`score/ranking.json`). AI-generated music must be declared in the Steam AI disclosure.
- **Encoding tools** (Python venv `Workflows/Trailer/.venv`, Python 3.14.4): imageio-ffmpeg 0.8.2 (BSD-2-Clause wrapper),
  numpy 2.6.0 (BSD-3-Clause), Pillow 13.0.0 (MIT-CMU). The wrapper ships the ffmpeg binary
  `ffmpeg-win-x86_64-v9.0.2.exe`, a gyan.dev "essentials" build configured with `--enable-gpl --enable-version3`,
  so **the binary is GPL-3.0** (it includes libx264 and libx265, both GPL). We only *run* it as a separate tool to encode
  the video. It is not linked into or shipped with the game, so the GPL places no obligation on the game or on the
  encoded video. Do not redistribute the venv or the binary with the game.
- **Codecs in the delivered file:** H.264 (libx264) video and AAC (ffmpeg native encoder) audio. Distributing an H.264
  trailer for free on the internet falls under the AVC pool's (Via LA, formerly MPEG LA) royalty-free terms for
  free-to-viewer internet video. Re-check before any paid or broadcast use (engineering note, not legal advice).

## Unit roster, round 4 (`Workflows/Roster/`, `Crusade/assets/units/`, `Crusade/ui/roster.gd`)
- **New bodies: Crossbowman, Pilgrim, Javelineer.** Each starts as a Z-Image Turbo concept photo (`gen.py refs`, seeds
  `51870+101*k` and the next one, 2 per unit, graphs in `graphs/`). The mesh comes from local ComfyUI (`gen.py mesh`):
  Pixal3D with DINOv3 conditioning, MoGe-2 for the field of view, and the TRELLIS.2 shape/texture VAEs (seeds 56/42/42/43).
  All of these models are listed in the table above. No cloud or paid API nodes were used. `models.py` scales the mesh
  to height and finishes it (shoes flattened, poles cut from the shoe, Javelineer hat dyed brown). It hand-fits joints,
  skins with the Sultanate `skin.py`/Rigging `bind.py` and makes the props rigid. `animate.py` bakes the project's own
  clips, which come from the CMU mocap above and the animation library, then the LODs and head. Outputs are covered by
  the same licences as the model rows above.
- **Recoloured variants:** Hospitaller, FrankKnight, FrankKnightB, HospSergeant, Maronite, Turcopole, Rami,
  GhulamArcher, Kurd, Tawashi, Mutatawwi. `variants.py` shifts the albedo hue and value with masks, which keeps each
  pixel's luminance. The bases are the project's own Knight, Spearman, Archer, Bowman, Faris and Grower GLBs. Mesh, rig
  and clips are unchanged, so there is no new licence. Heraldry is plain colour only: Hospitaller black with a white
  cross, Templar white with a red cross, Frankish azure/gules with crosses or. Ayyubid variants carry plain dyed cloth
  with no text or script.
- Unit histories in `Crusade/core/defs.gd` are paraphrased from standard secondary scholarship on the 1187 campaigns
  (William of Tyre, Jacques de Vitry and Baha al-Din as cited there). They are original prose, not quotations of
  copyrighted text.

## Content rules followed
- No real persons' likenesses, logos, trademarks or legible text in any prompt or image.
- Both faiths are depicted respectfully: heraldry (red cross on white, gold eight-point star on green) and
  architecture only. No religious figures, scripture or mockery.
- Gore is realistic forensic-style blood on white backgrounds, keyed to alpha (decals only).
- UI text: Latin and Arabic decorative lines are short secular words and names only (the realm, the royal styles
  "Rex Latinorum Hierusalem" / al-Malik al-Nasir, victory / defeat, the years AD 1187 / 583 AH). No Qur'anic verses,
  no shahada, no names of God, and no sacred text on anything that is destroyed, trampled or bloodied. The crescent
  is not used as a faction emblem.

## Regenerating
```
cd Workflows/Generated
python decals.py                  # re-finish decals from raw/ candidates (see decal_prompts.py for prompts/seeds)
python ground.py gen Name         # re-generate a ground candidate (seeds in TABLE), then: python ground.py finish
python props.py ref Name          # reference images; python props.py mesh Name:<raw stem>; then Blender finish_props.py
python ui.py gen Name ; python ui.py finish
python ui_art2.py gen Name ; python ui_art2.py finish   # faction loading screens, key art, eagle
python ui_ornament.py                                   # procedural frames, patterns, emblems, crests
python campaign_ui.py gen Name ; python campaign_ui.py finish Name   # campaign settlement / encounter paintings
python campaign_heraldry.py                             # campaign realm crests (Tripoli, Antioch, Nizari)
python set_import.py ; bash ../../Crusade/tools/import.sh
../../Crusade/tools/godot.sh --headless --script d:/myGame/TheLastCrusade/Workflows/Generated/verify_godot.gd
```
Z-Image Turbo with a fixed seed, size and prompt is deterministic on the same GPU and driver. The 3D stage is
seeded too (structure seed `3`, shape/texture seeds 42/43), but CUDA kernels can make small differences between runs.

## Building texture array (`Crusade/assets/buildings/look/albedo.png`, `normal.png`)
Built by `Buildings/Workflows/citadel/pbr.py` (CPU: delighting, colour grading, height-from-luminance normals, cavity
AO, roughness). Sources per layer are named in `pbr.PICK`:
- Z-Image Turbo (local ComfyUI, same model files as above, ComfyUI `SeamlessTiling` nodes, no cloud/API node), made by
  `Buildings/Workflows/citadel/textures.py`: FrankAshlar, Bossage, FineAshlar, Basalt, Fieldstone (Levantine limestone
  rubble, replaces the library texture), LimeRender, MudRender, Flagstones, Earth, Lead, RubbleCore, Timber, OldTile,
  Shingle, Leaf, Clay, Straw. Two candidates each
  (`Buildings/Textures/src/<Name>_s0/_s1.png`); the prompt, seed and full graph of every candidate are saved next to it
  as `<Name>_s<k>.json`. Licence: Apache-2.0 model output, commercial use yes.
- The project's existing library textures in `Buildings/Textures/` (Boards, Thatch, Canvas, Marble, Mosaic, Brick,
  Cobbles, Slate, Glass), unchanged provenance.
- Procedural (numpy, no inputs): Iron, Brass, Void, Water.
All building geometry (`assets/buildings/*.glb`, village houses in `assets/buildings/village/`, wall kit in
`assets/props/{Kingdom,Sultanate}{Wall,Tower,Gate,Ruin}`) is
procedural Python (`Buildings/Workflows/citadel/`), no ML model or third-party mesh involved.

## Fire and smoke flipbooks (`Crusade/fx/textures/flipbooks/*.png`)
Simulated and rendered locally, nothing downloaded: Blender 5.3 (GPL; its output belongs to the user, commercial use
yes) Mantaflow gas simulations of procedural emitters (boxes, spheres; CLOUDS texture flicker), path-traced with Cycles
(Principled Volume, black-body emission, a sun from four sides for the smoke light maps). Scripts:
`Workflows/FX/fire_flipbooks.py` (bake + render, presets fire_big, grass, torch, smoke; fire_puff is an unused
experiment) and `Workflows/FX/pack_flipbooks.py` (loop crossfade, 8x8 atlases, `flipbooks.json` with the emission
scale per atlas). Shipped atlases are the full-quality bakes (no `--quick`).
```
"C:/Program Files/Blender Foundation/Blender 5.3/blender.exe" -b --factory-startup -P Workflows/FX/fire_flipbooks.py -- <preset> Workflows/FX/out/full
python Workflows/FX/pack_flipbooks.py Workflows/FX/out/full Workflows/FX/out/pack_full fire_big grass torch smoke
bash Workflows/FX/install_flipbooks.sh Workflows/FX/out/pack_full
bash Crusade/tools/import.sh
```
Then set `FLIP_HDR` in `Crusade/fx/fx.gd` to the `hdr` values of `flipbooks.json` (fire_big 5.23, grass 5.15, torch 3.08).
The simulations are deterministic on one machine (fixed seeds); GPU path tracing noise can differ slightly between runs.
