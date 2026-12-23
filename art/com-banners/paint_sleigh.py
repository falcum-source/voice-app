import glob
from finish import *


def one(f, w, h):
    d = load(f)
    k = [k for k in d if d[k].ndim == 3][0]
    c = d[k]
    a = c[..., 3:4]
    r = filmic(c[..., :3] / np.maximum(a, 1e-3), 1.05)
    g = r @ np.array([0.3, 0.59, 0.11], np.float32)
    sh = (1 - smooth(0, 0.35, g))[..., None] * 0.35
    r = r * (1 - sh) + hexs("16205a")[0] * sh
    m = (
        cv2.inpaint((np.clip(r, 0, 1) * 255).astype(np.uint8), (a[..., 0] < 0.5).astype(np.uint8), 4, cv2.INPAINT_TELEA)
        / 255.0
    )
    o = paint(m.astype(np.float32), (6, 3.4, 2.2, 1.4), (5, 5, 4, 4), (0, 0.06, 0.08, 0.10), jit=0.03, rough=1.1)
    al = cv2.GaussianBlur(a[..., 0], (0, 0), 0.8)
    al = smooth(0.25, 0.75, al)
    out = np.concatenate([o, al[..., None].astype(np.float32)], -1)
    out[..., :3] *= out[..., 3:]
    q = cv2.resize(out, (w, h), interpolation=cv2.INTER_AREA)
    q[..., :3] /= np.maximum(q[..., 3:], 1e-3)
    return np.clip(q, 0, 1)


fs = sorted(glob.glob("deer[0-9]*.exr"))
sh = np.concatenate([one(f, 126, 114) for f in fs], 1)
sl = one("sleigh.exr", 150, 126)


def png(p, i):
    cv2.imwrite(p, (i[..., [2, 1, 0, 3]] * 255 + 0.5).astype(np.uint8))


png("deer.png", sh)
png("sleigh.png", sl)
