"""Small numpy image ops (Pillow's GaussianBlur/MaxFilter do not accept float images)."""
import numpy as np
from numpy.lib.stride_tricks import sliding_window_view


def _box1d(a, r, axis, wrap):
    if r < 1:
        return a
    n = a.shape[axis]
    if wrap:
        pad = [(0, 0)] * a.ndim
        pad[axis] = (r + 1, r)
        p = np.pad(a, pad, mode='wrap')
    else:
        pad = [(0, 0)] * a.ndim
        pad[axis] = (r + 1, r)
        p = np.pad(a, pad, mode='edge')
    c = np.cumsum(p, axis=axis, dtype=np.float64)
    hi = np.take(c, np.arange(2 * r + 1, 2 * r + 1 + n), axis=axis)
    lo = np.take(c, np.arange(0, n), axis=axis)
    return ((hi - lo) / (2 * r + 1)).astype(np.float32)


def blur(a, sigma, wrap=False):
    """Gaussian approximated by three box passes per axis. Works on HxW or HxWxC."""
    a = np.asarray(a, np.float32)
    if sigma <= 0:
        return a
    # box radius giving the requested sigma after 3 passes: var = 3 * ((2r+1)^2-1)/12
    r = max(1, int(round((np.sqrt(4 * sigma * sigma + 1) - 1) / 2)))
    for axis in (0, 1):
        for _ in range(3):
            a = _box1d(a, r, axis, wrap)
    return a


def _rank(a, size, fn):
    r = size // 2
    p = np.pad(a, r, mode='edge')
    return fn(sliding_window_view(p, (size, size)), axis=(-1, -2)).astype(np.float32)


def maxf(a, size):
    return _rank(np.asarray(a, np.float32), size, np.max)


def minf(a, size):
    return _rank(np.asarray(a, np.float32), size, np.min)


def resize(a, w, h, resample=None):
    from PIL import Image
    resample = Image.BILINEAR if resample is None else resample
    a = np.asarray(a, np.float32)
    if a.ndim == 2:
        return np.asarray(Image.fromarray(a, 'F').resize((w, h), resample), np.float32)
    return np.stack([resize(a[..., c], w, h, resample) for c in range(a.shape[2])], -1)
