"""Generate the game's music cues with ACE-Step 1.5 (turbo) through the local ComfyUI API.

Usage: python gen_music.py [cue ...] [--candidates N]
Writes raw FLAC candidates to Workflows/Audio/raw/music/<cue>_<k>.flac and a metrics
json; pick_music.py chooses the best candidate per cue and writes the game OGGs.

Graph = the official Comfy-Org template audio_ace_step_1_5_split.json, rebuilt in API form:
UNETLoader -> ModelSamplingAuraFlow(shift 3) -> KSampler(8 steps, cfg 1, euler/simple)
DualCLIPLoader(qwen 0.6b + 1.7b, type ace) -> TextEncodeAceStepAudio1.5 (LM audio codes on)
EmptyAceStep1.5LatentAudio -> VAEDecodeAudio(ace_1.5_vae) -> SaveAudio (flac)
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
RAW = os.path.normpath(os.path.join(HERE, "..", "raw", "music"))
COMFY_OUT = os.environ.get("COMFY_OUT") or os.path.join(
    os.environ.get("LOCALAPPDATA", os.path.expanduser("~/AppData/Local")),
    "Comfy-Desktop", "ComfyUI-Shared", "output")

INSTR = "[Instrumental]"

CUES = {
    "menu": dict(
        tags="cinematic medieval epic, somber male choir, gregorian chant, oud, frame drum, low strings, "
             "middle eastern and european early music fusion, sorrowful, majestic, slow, reverb, cathedral",
        lyrics="[Intro]\n[Instrumental]\n\n[Verse]\nKyrie eleison\nChriste eleison\nKyrie eleison\n\n"
               "[Bridge]\n[Instrumental]\n\n[Outro]\nKyrie eleison",
        language="la", bpm=68, key="D minor", sig="4", dur=150.0),
    "peace": dict(
        tags="calm medieval levantine folk, continuous flowing oud melody, ney flute, lute, qanun, steady soft frame drum, "
             "hurdy-gurdy drone, pastoral, peaceful, warm acoustic, instrumental, gentle, constant groove",
        lyrics=INSTR, language="en", bpm=84, key="D minor", sig="4", dur=180.0),
    "tension": dict(
        tags="dark cinematic suspense, ominous low strings drone, slow pulsing war drums, distant horns, "
             "ney flute, middle eastern, foreboding, tension building, instrumental",
        lyrics=INSTR, language="en", bpm=96, key="C minor", sig="4", dur=120.0),
    "battle": dict(
        tags="epic battle music, thunderous war drums, taiko, brass horns, male choir chanting, fast strings "
             "ostinato, darbuka, middle eastern percussion, intense, aggressive, cinematic orchestral, instrumental",
        lyrics=INSTR, language="en", bpm=140, key="D minor", sig="4", dur=150.0),
    "victory": dict(
        tags="triumphant medieval fanfare, brass, choir, timpani, majestic, uplifting, glorious, "
             "cinematic orchestral, instrumental",
        lyrics=INSTR, language="en", bpm=100, key="D major", sig="4", dur=110.0),
    "defeat": dict(
        tags="mournful lament, solo duduk, ney flute, low male choir humming, sparse frame drum, sorrowful, "
             "tragic, slow, cinematic, instrumental",
        lyrics=INSTR, language="en", bpm=60, key="E minor", sig="4", dur=110.0),
}


def graph(cue, seed, prefix):
    c = CUES[cue]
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


def run(cue, k, seed):
    client = str(uuid.uuid4())
    prefix = f"tlc_music/{cue}_{k}"
    r = post("/prompt", {"prompt": graph(cue, seed, prefix), "client_id": client})
    pid = r["prompt_id"]
    t0 = time.time()
    while True:
        time.sleep(3)
        h = get(f"/history/{pid}")
        if pid in h:
            st = h[pid].get("status", {})
            if st.get("status_str") == "error":
                print("ERROR", cue, k, json.dumps(st)[:2000])
                return None
            outs = h[pid].get("outputs", {})
            for node in outs.values():
                for a in node.get("audio", []):
                    src = os.path.join(COMFY_OUT, a.get("subfolder", ""), a["filename"])
                    dst = os.path.join(RAW, f"{cue}_{k}.flac")
                    shutil.copyfile(src, dst)
                    print(f"DONE {cue}_{k} seed={seed} {time.time() - t0:.0f}s -> {dst}", flush=True)
                    return dst
            if st.get("completed"):
                print("NO OUTPUT", cue, k)
                return None
        if time.time() - t0 > 1800:
            print("TIMEOUT", cue, k)
            return None


def main():
    os.makedirs(RAW, exist_ok=True)
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    n = 3
    start = 0
    if "--candidates" in sys.argv:
        n = int(sys.argv[sys.argv.index("--candidates") + 1])
        args = [a for a in args if a != str(n)]
    if "--start" in sys.argv:
        start = int(sys.argv[sys.argv.index("--start") + 1])
        args = [a for a in args if a != str(start)]
    cues = args or list(CUES)
    log = {}
    for cue in cues:
        for k in range(start, start + n):
            if os.path.exists(os.path.join(RAW, f"{cue}_{k}.flac")):
                print("SKIP existing", cue, k)
                continue
            seed = 1187 + 101 * k + 7 * list(CUES).index(cue)
            out = run(cue, k, seed)
            log[f"{cue}_{k}"] = {"seed": seed, "file": out}
    with open(os.path.join(RAW, "gen_log.json"), "a") as f:
        f.write(json.dumps(log) + "\n")


if __name__ == "__main__":
    main()
