#!/usr/bin/env bash
# Download ACE-Step 1.5 (turbo, split files) from the official Comfy-Org repackage
# on Hugging Face and verify SHA-256 against the LFS oids published by the HF API.
M="${COMFY_MODELS:-${LOCALAPPDATA:-$HOME/AppData/Local}/Comfy-Desktop/ComfyUI-Shared/models}"
BASE='https://huggingface.co/Comfy-Org/ace_step_1.5_ComfyUI_files/resolve/main/split_files'
files=(
 "diffusion_models/acestep_v1.5_turbo.safetensors 3f6e0797fad420a39bd33979eb6e840e30989e34a3794e843d23b60ec6e422d7"
 "text_encoders/qwen_0.6b_ace15.safetensors fd4590c82153b8ddb67e15a2e7aaa8afa8b83a858c8a9b82a4831063156aa7a7"
 "text_encoders/qwen_1.7b_ace15.safetensors ed63e9247d1f55f3ace04fa11e95b085fc82d459c82c5626f0b2e37b91ebd710"
 "vae/ace_1.5_vae.safetensors 6de92e3a862acd287e08b024ac90f0783a8635451b728721a33ff03565bcb2bb"
)
for e in "${files[@]}"; do
  set -- $e
  rel=$1; sha=$2
  dst="$M/$rel"
  if [ -f "$dst" ]; then echo "EXISTS $rel"; continue; fi
  echo "GET $rel $(date +%T)"
  curl -sSL --retry 5 -C - -o "$dst.part" "$BASE/$rel" || { echo "FAIL $rel"; continue; }
  got=$(sha256sum "$dst.part" | cut -d' ' -f1)
  if [ "$got" == "$sha" ]; then mv "$dst.part" "$dst"; echo "OK $rel $sha"; else echo "HASH MISMATCH $rel $got"; fi
done
echo "ALL DONE $(date +%T)"
