"""Generate the trailer score with ACE-Step 1.5 (turbo) through the local ComfyUI API.

Same local pipeline and model files as Workflows/Audio/gen/gen_music.py (licences in
Workflows/Audio/LICENSES.md); only the cue differs: a 2-minute trailer arc.

Usage: .venv/Scripts/python.exe gen_score.py [--candidates N] [--start K]
Writes score/raw/trailer_<k>.flac and score/raw/gen_log.json. pick_score.py ranks them.
"""
import json
import os
import shutil
import sys
import time
import urllib.request
import uuid

HOST = "http://127.0.0.1:8188"
HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "score", "raw")
COMFY_OUT = os.environ.get("COMFY_OUT") or os.path.join(
    os.environ.get("LOCALAPPDATA", os.path.expanduser("~/AppData/Local")),
    "Comfy-Desktop", "ComfyUI-Shared", "output")

# Genre and instrument words only (no artist or work names). Sections follow the film:
# dawn (quiet) -> muster (build) -> battle (full) -> dusk (break) -> siege (climax) -> aftermath (outro).
CUE = dict(
    tags="epic cinematic trailer score, orchestral and choir, slow quiet intro with solo ney flute and oud over a low drone, "
         "gradual build, deep taiko war drums, frame drums, darbuka, low brass horns, fast string ostinato, "
         "huge male choir, middle eastern and medieval european fusion, dark, heroic, tragic, massive crescendo, "
         "powerful hits, instrumental",
    lyrics="[Intro]\n[Instrumental]\n\n[Verse]\n[Instrumental]\n\n[Chorus]\n[Instrumental]\n\n[Break]\n[Instrumental]\n\n"
           "[Chorus]\n[Instrumental]\n\n[Outro]\n[Instrumental]",
    language="en", bpm=92, key="D minor", sig="4", dur=126.0)


def graph(seed, prefix):
    c = CUE
    return {
        "1": {"class_type": "UNETLoader", "inputs": {"unet_name": "acestep_v1.5_turbo.safetensors", "weight_dtype": "default"}},
        "2": {"class_type": "DualCLIPLoader", "inputs": {"clip_name1": "qwen_0.6b_ace15.safetensors",
                                                        "clip_name2": "qwen_1.7b_ace15.safetensors", "type": "ace", "device": "default"}},
        "3": {"class_type": "VAELoader", "inputs": {"vae_name": "ace_1.5_vae.safetensors"}},
        "4": {"class_type": "ModelSamplingAuraFlow", "inputs": {"model": ["1", 0], "shift": 3.0}},
        "5": {"class_type": "TextEncodeAceStepAudio1.5", "inputs": {
            "clip": ["2", 0], "tags": c["tags"], "lyrics": c["lyrics"], "seed": seed, "bpm": c["bpm"],
            "duration": c["dur"], "timesignature": c["sig"], "language": c["language"], "keyscale": c["key"],
            "generate_audio_codes": True, "cfg_scale": 2.0, "temperature": 0.85, "top_p": 0.9, "top_k": 0, "min_p": 0.0}},
        "6": {"class_type": "ConditioningZeroOut", "inputs": {"conditioning": ["5", 0]}},
        "7": {"class_type": "EmptyAceStep1.5LatentAudio", "inputs": {"seconds": c["dur"], "batch_size": 1}},
        "8": {"class_type": "KSampler", "inputs": {"model": ["4", 0], "seed": seed, "steps": 8, "cfg": 1.0,
                                                  "sampler_name": "euler", "scheduler": "simple", "positive": ["5", 0],
                                                  "negative": ["6", 0], "latent_image": ["7", 0], "denoise": 1.0}},
        "9": {"class_type": "VAEDecodeAudio", "inputs": {"samples": ["8", 0], "vae": ["3", 0]}},
        "10": {"class_type": "SaveAudio", "inputs": {"audio": ["9", 0], "filename_prefix": prefix}},
    }


def post(path, data):
    req = urllib.request.Request(HOST + path, data=json.dumps(data).encode(), headers={"Content-Type": "application/json"})
    return json.loads(urllib.request.urlopen(req, timeout=60).read())


def get(path):
    return json.loads(urllib.request.urlopen(HOST + path, timeout=60).read())


def run(k, seed):
    client = str(uuid.uuid4())
    prefix = f"tlc_trailer/trailer_{k}"
    r = post("/prompt", {"prompt": graph(seed, prefix), "client_id": client})
    pid = r["prompt_id"]
    t0 = time.time()
    while True:
        time.sleep(3)
        h = get(f"/history/{pid}")
        if pid in h:
            st = h[pid].get("status", {})
            if st.get("status_str") == "error":
                print("ERROR", k, json.dumps(st)[:2000], flush=True)
                return None
            for node in h[pid].get("outputs", {}).values():
                for a in node.get("audio", []):
                    src = os.path.join(COMFY_OUT, a.get("subfolder", ""), a["filename"])
                    dst = os.path.join(RAW, f"trailer_{k}.flac")
                    shutil.copyfile(src, dst)
                    print(f"DONE trailer_{k} seed={seed} {time.time() - t0:.0f}s -> {dst}", flush=True)
                    return dst
            if st.get("completed"):
                print("NO OUTPUT", k, flush=True)
                return None
        if time.time() - t0 > 1800:
            print("TIMEOUT", k, flush=True)
            return None


def main():
    os.makedirs(RAW, exist_ok=True)
    n = int(sys.argv[sys.argv.index("--candidates") + 1]) if "--candidates" in sys.argv else 6
    start = int(sys.argv[sys.argv.index("--start") + 1]) if "--start" in sys.argv else 0
    log = {}
    for k in range(start, start + n):
        if os.path.exists(os.path.join(RAW, f"trailer_{k}.flac")):
            print("SKIP existing", k)
            continue
        seed = 1187 * 7 + 131 * k
        log[f"trailer_{k}"] = {"seed": seed, "file": run(k, seed), "tags": CUE["tags"], "bpm": CUE["bpm"], "dur": CUE["dur"]}
    with open(os.path.join(RAW, "gen_log.json"), "a") as f:
        f.write(json.dumps(log) + "\n")


if __name__ == "__main__":
    main()
