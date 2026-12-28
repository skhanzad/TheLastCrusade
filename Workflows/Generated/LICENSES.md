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

The generated pixels and meshes are outputs, not model weights. Apache-2.0 and MIT place no restrictions on
outputs. This note is engineering due diligence, not legal advice. Re-check the model cards before the Steam release.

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

## Content rules followed
- No real persons' likenesses, logos, trademarks or legible text in any prompt or image.
- Both faiths are depicted respectfully: heraldry (red cross on white, gold eight-point star on green) and
  architecture only. No religious figures, scripture or mockery.
- Gore is realistic forensic-style blood on white backgrounds, keyed to alpha (decals only).

## Regenerating
```
cd Workflows/Generated
python decals.py                  # re-finish decals from raw/ candidates (see decal_prompts.py for prompts/seeds)
python ground.py gen Name         # re-generate a ground candidate (seeds in TABLE), then: python ground.py finish
python props.py ref Name          # reference images; python props.py mesh Name:<raw stem>; then Blender finish_props.py
python ui.py gen Name ; python ui.py finish
python set_import.py ; bash ../../Crusade/tools/import.sh
../../Crusade/tools/godot.sh --headless --script d:/myGame/TheLastCrusade/Workflows/Generated/verify_godot.gd
```
Z-Image Turbo with a fixed seed, size and prompt is deterministic on the same GPU and driver. The 3D stage is
seeded too (structure seed `3`, shape/texture seeds 42/43), but CUDA kernels can make small differences between runs.
