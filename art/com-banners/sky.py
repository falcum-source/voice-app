import numpy as np, cv2, numba as nb
from noise import fbm, smooth, perlin


def hexs(*h):
    return np.array([[int(x[i : i + 2], 16) / 255 for i in (0, 2, 4)] for x in h], np.float32)


def ramp(t, cols, stops=None):
    cols = np.asarray(cols, np.float32)
    stops = np.linspace(0, 1, len(cols)) if stops is None else np.asarray(stops)
    return np.stack([np.interp(t, stops, cols[:, i]) for i in range(3)], -1).astype(np.float32)


@nb.njit(cache=True)
def _puffs(z, cx, cy, cz, cr):
    H, W = z.shape
    for k in range(cx.size):
        r = cr[k]
        for y in range(max(0, int(cy[k] - r)), min(H, int(cy[k] + r) + 2)):
            for x in range(max(0, int(cx[k] - r)), min(W, int(cx[k] + r) + 2)):
                q = r * r - (x - cx[k]) ** 2 - (y - cy[k]) ** 2
                if q > 0:
                    v = cz[k] + np.sqrt(q)
                    if v > z[y, x]:
                        z[y, x] = v


def cumulus(shape, px, clouds, light=(-0.6, -0.55, 0.6), seed=1, wob=2.2, steps=5):
    """clouds: (x, y of its foot, width, height) in units. Gives (lit 0..1, alpha)."""
    H, W = shape
    r = np.random.default_rng(seed)
    z = np.full((H, W), -1e6)
    P = []
    for x, y, w, h in clouds:
        n = int(16 + w / 5)
        for _ in range(n):
            u = r.normal(0, 0.27)
            u = np.clip(u, -0.55, 0.55)
            top = h * (1 - (abs(u) * 1.7) ** 1.7) * (0.72 + 0.28 * np.sin(u * 19 + x))
            rad = h * r.uniform(0.12, 0.3) * (1 - 0.5 * abs(u) * 1.6) + 2
            v = r.uniform(0.0, 1) ** 0.75 * max(top - rad, 0)
            P.append((x + u * w, y - v, r.uniform(-0.3, 0.3) * h - abs(u) * h * 0.2, rad, 0))
    out = list(P)
    for lev, (n, s) in enumerate([(9, 0.5), (7, 0.5), (5, 0.52)]):
        Q = []
        for x, y, c, rad, _ in P:
            for _ in range(n):
                a = r.uniform(-np.pi * 1.08, 0.08 * np.pi)
                e = r.uniform(-0.2, 1.1)
                d = rad * 0.86
                Q.append(
                    (
                        x + d * np.cos(a) * np.cos(e),
                        y + d * np.sin(a) * np.cos(e) * (1 if np.sin(a) < 0 else 0.5),
                        c + d * np.sin(e),
                        rad * s * r.uniform(0.6, 1.25),
                        lev,
                    )
                )
        P = Q
        out += Q
        if len(out) > 60000:
            break
    a = np.array(out) * [px, px, px, px, 1]
    a = a[a[:, 3] > 1.2]
    _puffs(z, a[:, 0], a[:, 1], a[:, 2], a[:, 3])
    al = (z > -1e5).astype(np.float32)
    f = np.where(z < -1e5, np.nan, z)
    zz = np.where(np.isnan(f), 0, f).astype(np.float32)
    m = cv2.GaussianBlur(al, (0, 0), 1.1 * px) + 1e-5

    def norm(sig):
        b = cv2.GaussianBlur(zz * al, (0, 0), sig) / (cv2.GaussianBlur(al, (0, 0), sig) + 1e-5) if sig > 0.3 else zz
        gx = cv2.Sobel(b, cv2.CV_32F, 1, 0, ksize=3) / 8
        gy = cv2.Sobel(b, cv2.CV_32F, 0, 1, ksize=3) / 8
        q = np.sqrt(gx * gx + gy * gy + 1)
        return -gx / q, -gy / q, 1 / q

    L = np.array(light) / np.linalg.norm(light)
    lit = 0
    for sig, wt in ((0.5 * px, 0.35), (2.2 * px, 0.35), (6 * px, 0.3)):
        nx, ny, nz = norm(sig)
        lit = lit + wt * (nx * L[0] + ny * L[1] + nz * L[2])
    yy, xx = np.mgrid[0:H, 0:W] / px
    lit = lit * 0.5 + 0.5 + 0.05 * fbm(xx / 9, yy / 9, seed + 3, 4)
    # rough, wind-torn edges
    ax = fbm(xx / 5, yy / 5, seed + 9, 4) * wob * px * 1.6
    ay = fbm(xx / 5 + 40, yy / 5, seed + 11, 4) * wob * px * 1.6
    mp = ((xx * px + ax).astype(np.float32), (yy * px + ay).astype(np.float32))
    lit = cv2.remap(lit.astype(np.float32), *mp, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT)
    al = cv2.remap(cv2.GaussianBlur(al, (0, 0), 0.5 * px), *mp, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT)
    return lit, al


def posterize(t, n, soft=0.25):
    s = t * n
    k = np.floor(s)
    f = s - k
    return (k + smooth(0.5 - soft, 0.5 + soft, f)) / n


def over(bg, col, a):
    a = a[..., None] if a.ndim == 2 else a
    return bg * (1 - a) + col * a


def streaks(shape, px, n, seed, x=(0, 1040), y=(0, 80), length=(40, 160), tilt=-0.32, width=(1, 5)):
    """Soft slanted brush marks of thin cloud: how much of one is where."""
    H, W = shape
    r = np.random.default_rng(seed)
    o = np.zeros((H, W), np.float32)
    for _ in range(n):
        u = r.uniform(*x)
        v = r.uniform(*y)
        l = r.uniform(*length)
        w = r.uniform(*width)
        a = tilt + r.uniform(-0.06, 0.06)
        m = np.zeros((H, W), np.float32)
        p = np.array(
            [[u + l * t * np.cos(a), v + l * t * np.sin(a) + 3 * np.sin(t * 3 + u) * 0.5] for t in np.linspace(0, 1, 9)]
        )
        for i in range(8):
            cv2.line(
                m,
                tuple(int(q * px * 8) for q in p[i]),
                tuple(int(q * px * 8) for q in p[i + 1]),
                1.0,
                max(1, int(w * px * np.sin((i + 1) / 9 * np.pi))),
                cv2.LINE_AA,
                3,
            )
        o = np.maximum(o, m * r.uniform(0.35, 1))
    yy, xx = np.mgrid[0:H, 0:W] / px
    c, s = np.cos(tilt), np.sin(tilt)
    k = fbm((xx * c + yy * s) / 26, (-xx * s + yy * c) / 1.7, seed, 4)
    return cv2.GaussianBlur(o, (0, 0), 0.5 * px) * smooth(-0.35, 0.25, k)


def stars(shape, px, n, seed, floor=100):
    H, W = shape
    r = np.random.default_rng(seed)
    o = np.zeros((H, W), np.float32)
    for _ in range(n):
        cv2.circle(
            o,
            (int(r.uniform(0, W) * 16), int(r.uniform(0, floor * px) * 16)),
            int(r.uniform(0.15, 0.5) * px * 16 * (1 + (r.random() < 0.08))),
            float(r.uniform(0.25, 1)),
            -1,
            cv2.LINE_AA,
            4,
        )
    return o


def srgb(x):
    x = np.clip(x, 0, None)
    return np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055).astype(np.float32)


def filmic(x, k=1.0):
    x = x * k
    return srgb(x / (1 + x * 0.35) * 1.12)


def save(p, i):
    cv2.imwrite(p, (np.clip(i[..., :3], 0, 1) * 255 + 0.5).astype(np.uint8)[..., ::-1])
