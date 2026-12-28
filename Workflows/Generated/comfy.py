"""Minimal local ComfyUI client for the generated-content pipeline (stdlib only).

Every graph that is submitted is saved to Workflows/Generated/graphs/<name>.json, every
job is logged (name, prompt id, seconds, seed, prompt text) to gpu_log.csv and jobs.jsonl,
and outputs are copied into Workflows/Generated/raw/. Jobs run strictly one at a time:
submit() first waits until the shared ComfyUI queue is idle, so other agents' jobs are not
starved and the single GPU is never double-booked by this pipeline.
"""
import json, os, shutil, time, urllib.request, csv
from pathlib import Path

API = 'http://127.0.0.1:8188'
WS = Path(__file__).resolve().parent
GRAPHS = WS / 'graphs'
RAW = WS / 'raw'
SHARED = Path(os.environ.get('LOCALAPPDATA', Path.home() / 'AppData/Local')) / 'Comfy-Desktop' / 'ComfyUI-Shared'
OUT = SHARED / 'output'
INP = SHARED / 'input'
PREFIX = 'TheLastCrusade/Generated/'


def _get(path):
    with urllib.request.urlopen(API + path, timeout=60) as r:
        return json.loads(r.read())


def _post(path, obj):
    data = json.dumps(obj).encode()
    req = urllib.request.Request(API + path, data=data, headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def queue_busy():
    q = _get('/api/queue')
    return len(q.get('queue_running', [])) + len(q.get('queue_pending', []))


def wait_idle(poll=3.0, max_wait=3600):
    t0 = time.time()
    while queue_busy() and time.time() - t0 < max_wait:
        time.sleep(poll)


def submit(graph, name):
    GRAPHS.mkdir(exist_ok=True)
    (GRAPHS / (name + '.json')).write_text(json.dumps(graph, indent=2))
    wait_idle()
    r = _post('/api/prompt', {'prompt': graph})
    return r['prompt_id']


def wait(pid, poll=1.5, timeout=3600):
    t0 = time.time()
    while time.time() - t0 < timeout:
        h = _get('/history/' + pid)
        if pid in h:
            e = h[pid]
            st = e.get('status', {})
            if st.get('completed') or st.get('status_str') in ('success', 'error'):
                return e
        time.sleep(poll)
    raise TimeoutError(pid)


def _exec_seconds(entry, fallback):
    try:
        msgs = entry['status']['messages']
        ts = {m[0]: m[1].get('timestamp') for m in msgs}
        a, b = ts.get('execution_start'), ts.get('execution_success') or ts.get('execution_error')
        if a and b:
            return (b - a) / 1000.0
    except Exception:
        pass
    return fallback


def run(graph, name, meta=None):
    """Submit, wait, copy outputs to raw/. Returns list of copied Paths."""
    t0 = time.time()
    pid = submit(graph, name)
    e = wait(pid)
    secs = _exec_seconds(e, time.time() - t0)
    st = e.get('status', {})
    if st.get('status_str') == 'error':
        msgs = [m for m in st.get('messages', []) if m[0] == 'execution_error']
        raise RuntimeError(f'{name} failed: {json.dumps(msgs)[:2000]}')
    files = []
    for node, out in e.get('outputs', {}).items():
        for key, items in out.items():
            if not isinstance(items, list):
                continue
            for it in items:
                if not isinstance(it, dict) or 'filename' not in it:
                    continue
                if it.get('type', 'output') != 'output':
                    continue
                src = OUT / it.get('subfolder', '') / it['filename']
                if src.exists():
                    RAW.mkdir(exist_ok=True)
                    dst = RAW / it['filename']
                    shutil.copyfile(src, dst)
                    files.append(dst)
    log(name, pid, secs, meta or {}, files)
    return files


def log(name, pid, secs, meta, files):
    first = not (WS / 'gpu_log.csv').exists()
    with open(WS / 'gpu_log.csv', 'a', newline='') as f:
        w = csv.writer(f)
        if first:
            w.writerow(['time', 'name', 'prompt_id', 'seconds'])
        w.writerow([time.strftime('%Y-%m-%d %H:%M:%S'), name, pid, round(secs, 2)])
    with open(WS / 'jobs.jsonl', 'a') as f:
        f.write(json.dumps({'name': name, 'prompt_id': pid, 'seconds': round(secs, 2),
                            'files': [p.name for p in files], **meta}) + '\n')
    print(f'[comfy] {name} {secs:.1f}s -> {[p.name for p in files]}', flush=True)


# ---------------------------------------------------------------- graph builders

def zimage(text, seed, w=1024, h=1024, prefix='img', tile=False, steps=9, shift=3.0):
    """Z-Image Turbo text-to-image, same node layout as Frontier/Workflows/Camel.json and Grass.json."""
    g = {
        '1': {'class_type': 'UNETLoader', 'inputs': {'unet_name': 'z_image_turbo_int8_convrot.safetensors', 'weight_dtype': 'default'}},
        '2': {'class_type': 'CLIPLoader', 'inputs': {'clip_name': 'qwen_3_4b_fp8_mixed.safetensors', 'type': 'lumina2', 'device': 'default'}},
        '3': {'class_type': 'VAELoader', 'inputs': {'vae_name': 'ae.safetensors'}},
        '4': {'class_type': 'CLIPTextEncode', 'inputs': {'clip': ['2', 0], 'text': text}},
        '5': {'class_type': 'ConditioningZeroOut', 'inputs': {'conditioning': ['4', 0]}},
        '6': {'class_type': 'ModelSamplingAuraFlow', 'inputs': {'model': ['1', 0], 'shift': shift}},
        '7': {'class_type': 'EmptySD3LatentImage', 'inputs': {'width': w, 'height': h, 'batch_size': 1}},
        '8': {'class_type': 'KSampler', 'inputs': {'model': ['6', 0], 'positive': ['4', 0], 'negative': ['5', 0],
                                                    'latent_image': ['7', 0], 'seed': seed, 'steps': steps, 'cfg': 1,
                                                    'sampler_name': 'res_multistep', 'scheduler': 'simple', 'denoise': 1}},
        '9': {'class_type': 'VAEDecode', 'inputs': {'samples': ['8', 0], 'vae': ['3', 0]}},
        '10': {'class_type': 'SaveImage', 'inputs': {'images': ['9', 0], 'filename_prefix': PREFIX + prefix}},
    }
    if tile:
        g['11'] = {'class_type': 'SeamlessTiling', 'inputs': {'model': ['6', 0], 'tile_x': True, 'tile_y': True}}
        g['12'] = {'class_type': 'SeamlessTilingVAE', 'inputs': {'vae': ['3', 0], 'tile_x': True, 'tile_y': True}}
        g['8']['inputs']['model'] = ['11', 0]
        g['9']['inputs']['vae'] = ['12', 0]
    return g


def gen_image(name, text, seed, w=1024, h=1024, tile=False, sub='', steps=9):
    g = zimage(text, seed, w, h, prefix=(sub + '/' if sub else '') + name, tile=tile, steps=steps)
    files = run(g, name, {'kind': 'zimage', 'seed': seed, 'w': w, 'h': h, 'tile': tile, 'prompt': text})
    return [f for f in files if f.suffix.lower() == '.png']
