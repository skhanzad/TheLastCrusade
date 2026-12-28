cd d:/myGame/TheLastCrusade/Workflows/Generated
python - <<'PY'
import props, comfy
for n in ['RuinedColumn','DeadTree','OliveTree_A','OliveTree_B']:
    text, *_m, seed, (w, h) = props.TABLE[n]
    for j in range(2):
        comfy.gen_image(f'prop2_{n}_s{j}', text + props.STUDIO, seed + 500 + j * 7, w=w, h=h, sub='props')
PY
