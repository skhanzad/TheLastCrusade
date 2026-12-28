# Audio licences and provenance — The Last Crusade

## Sound effects and ambience (assets/audio/sfx, assets/audio/loops)
All 348 files were synthesised from scratch by the project's own Python scripts in `Workflows/Audio/gen/`
(`dsp.py`, `sfx_lib.py`, `banks_combat.py`, `banks_world.py`, `make_banks.py`). They use numerical DSP only:
modal synthesis, filtered noise, formant-shaped additive voices and synthetic reverb.
**No third-party recordings, sample libraries or AI models were used.** The project owns the output with no
attribution or royalty duties. Each render is deterministic: the seed is crc32(bank) + 7919·variation.

## Music (assets/audio/music)
- Generator: **ACE-Step 1.5 turbo**, run locally in ComfyUI (no cloud/API nodes) with the official split workflow
  (`audio_ace_step_1_5_split.json`): 8 steps, cfg 1, euler/simple, shift 3, LM audio codes on.
- Model files come from the official Comfy-Org Hugging Face repo `Comfy-Org/ace_step_1.5_ComfyUI_files`, whose model card states
  `license: apache-2.0` and `base_model: ACE-Step/Ace-Step1.5`. The upstream model `ACE-Music/Ace-Step1.5` is
  `license: mit`. Both licences permit commercial use of the model, and neither restricts generated outputs.
  SHA-256 hashes were checked against the Hugging Face LFS oids:
  - `diffusion_models/acestep_v1.5_turbo.safetensors` 3f6e0797fad420a39bd33979eb6e840e30989e34a3794e843d23b60ec6e422d7
  - `text_encoders/qwen_0.6b_ace15.safetensors` fd4590c82153b8ddb67e15a2e7aaa8afa8b83a858c8a9b82a4831063156aa7a7
  - `text_encoders/qwen_1.7b_ace15.safetensors` ed63e9247d1f55f3ace04fa11e95b085fc82d459c82c5626f0b2e37b91ebd710
  - `vae/ace_1.5_vae.safetensors` 6de92e3a862acd287e08b024ac90f0783a8635451b728721a33ff03565bcb2bb
- The prompts are genre and instrument descriptions only, with no artist or work names (see `gen/gen_music.py`). The menu lyric is the
  public-domain liturgical text "Kyrie eleison". Seeds and per-candidate metrics are in `raw/music/gen_log.json`,
  `raw/music/metrics.json` and `raw/music/picked.json`.
- **Steam:** AI-generated content must be disclosed in the Steamworks "AI Generated Content Disclosure"
  (pre-generated content: the music). In some jurisdictions, pure AI output may not be protected by copyright.
  Replace the tracks with a composer's work if exclusivity matters.

## Tools (not shipped)
numpy, scipy (BSD-3), soundfile (BSD-3) with libsndfile (LGPL-2.1, used only offline), matplotlib (PSF-style, QA
plots), ComfyUI (GPL-3.0, local generation tool), Godot 4.8 (MIT).
