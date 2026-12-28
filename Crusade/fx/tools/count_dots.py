"""Count bright dots in an emit_test screenshot: python fx/tools/count_dots.py img.png"""
import sys
import numpy as np
from PIL import Image
from scipy import ndimage
a = np.asarray(Image.open(sys.argv[1]).convert("L")).astype(np.float32)
lab, n = ndimage.label(a > 128)
print("DOTS", n)
