import numpy as np, numba as nb, cv2
from noise import fbm


def _tangent(L, sig):
    gx = cv2.Sobel(L, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(L, cv2.CV_32F, 0, 1, ksize=3)
    a = cv2.GaussianBlur(gx * gx, (0, 0), sig)
    b = cv2.GaussianBlur(gx * gy, (0, 0), sig)
    d = cv2.GaussianBlur(gy * gy, (0, 0), sig)
    th = 0.5 * np.arctan2(2 * b, a - d) + np.pi / 2
    coh = np.sqrt((a - d) ** 2 + 4 * b * b) / (a + d + 1e-6)
    return th, coh * np.clip((a + d) * 400, 0, 1)


@nb.njit(cache=True)
def _strokes(cv, ref, dec, th, px, py, R, L, seed, rough, jit, opac):
    H, W, C = cv.shape
    np.random.seed(seed)
    D = dec.shape[2]
    X = np.empty(24)
    Y = np.empty(24)
    col = np.empty(C)
    for k in range(px.size):
        x = px[k]
        y = py[k]
        n = 0
        ix = int(x)
        iy = int(y)
        c0 = dec[iy, ix].copy()
        for c in range(C):
            col[c] = ref[iy, ix, c]
        a = th[iy, ix]
        dx = np.cos(a)
        dy = np.sin(a)
        if np.random.random() < 0.5:
            dx = -dx
            dy = -dy
        X[0] = x - dx * R * 0.4
        Y[0] = y - dy * R * 0.4
        n = 1
        step = R * 0.8
        m = int(L * (0.6 + 0.8 * np.random.random())) + 1
        for s in range(min(m, 22)):
            x += dx * step
            y += dy * step
            ix = int(x)
            iy = int(y)
            if ix < 0 or iy < 0 or ix >= W or iy >= H:
                break
            e = 0.0
            for c in range(D):
                e += abs(dec[iy, ix, c] - c0[c])
            if s > 0 and e > 0.11:
                break
            X[n] = x
            Y[n] = y
            n += 1
            a = th[iy, ix]
            u = np.cos(a)
            v = np.sin(a)
            if u * dx + v * dy < 0:
                u = -u
                v = -v
            dx = 0.55 * dx + 0.45 * u
            dy = 0.55 * dy + 0.45 * v
            q = np.sqrt(dx * dx + dy * dy) + 1e-9
            dx /= q
            dy /= q
        if n < 2:
            X[1] = X[0] + dx * R * 1.2
            Y[1] = Y[0] + dy * R * 1.2
            n = 2
        j = (np.random.random() - 0.5) * 2 * jit
        w = (np.random.random() - 0.5) * jit * 0.6
        ph = np.random.random() * 1000
        x0 = max(0, int(X[:n].min() - R - 1))
        x1 = min(W - 1, int(X[:n].max() + R + 2))
        y0 = max(0, int(Y[:n].min() - R - 1))
        y1 = min(H - 1, int(Y[:n].max() + R + 2))
        tot = n - 1.0
        for yy in range(y0, y1 + 1):
            for xx in range(x0, x1 + 1):
                best = 1e9
                bs = 0.0
                bt = 0.0
                for i in range(n - 1):
                    ax = X[i]
                    ay = Y[i]
                    bx = X[i + 1] - ax
                    by = Y[i + 1] - ay
                    ll = bx * bx + by * by + 1e-9
                    t = ((xx - ax) * bx + (yy - ay) * by) / ll
                    t = min(1.0, max(0.0, t))
                    ex = xx - ax - bx * t
                    ey = yy - ay - by * t
                    dd = ex * ex + ey * ey
                    if dd < best:
                        best = dd
                        bs = (i + t) / tot
                        bt = (ex * -by + ey * bx) / np.sqrt(ll)
                d = np.sqrt(best) / R
                if d > 1.25:
                    continue
                q = bt / R
                # bristles: streaks along the stroke, breaking up at its end and sides
                b = (
                    np.sin(q * 9 + ph) * 0.5
                    + np.sin(q * 17.3 + ph * 1.7) * 0.3
                    + np.sin(q * 31 + ph * 2.3 + bs * 3) * 0.2
                )
                wear = 1 - rough * (0.25 * abs(b) + 0.55 * max(0.0, bs - 0.55) * (1 + b))
                lim = wear * (1 - 0.35 * max(0.0, bs - 0.7))
                al = (lim - d) * min(R, 4.0) * 1.1 + 0.5
                if al <= 0:
                    continue
                al = min(1.0, al) * opac
                l = j + b * 0.012 * rough
                for c in range(C):
                    v = col[c] * (1 + l * 1.6) + l * 0.25
                    cv[yy, xx, c] += (min(1.0, max(0.0, v)) - cv[yy, xx, c]) * al


def paint(
    img,
    radii=(15, 9, 5.5, 3.2, 1.9),
    length=(7, 7, 6, 5, 4),
    T=(0, 0.035, 0.035, 0.04, 0.05),
    flow=None,
    rough=1.0,
    jit=0.028,
    seed=1,
    detail=None,
    opac=0.96,
):
    """img: HxWx3k, painted by what its last three channels look like. flow: (angle, strength) where nothing decides the direction."""
    img = img.astype(np.float32)
    H, W, C = img.shape
    dec = img[..., -3:]
    rng = np.random.default_rng(seed)
    cv = cv2.GaussianBlur(img, (0, 0), radii[0] * 0.9).astype(np.float64)
    if cv.ndim == 2:
        cv = cv[..., None]
    for li, (R, Ln, t) in enumerate(zip(radii, length, T)):
        s = max(0.45, R * 0.42)
        ref = np.stack([cv2.GaussianBlur(img[..., c], (0, 0), s) for c in range(C)], -1)
        d = ref[..., -3:]
        lum = (d @ np.array([0.3, 0.59, 0.11], np.float32)).astype(np.float32)
        th, coh = _tangent(lum, max(1.2, R * 0.9))
        if flow is not None:
            fa, fs = flow
            k = fs * (1 - np.clip(coh * 1.5, 0, 1))
            vx = np.cos(2 * th) * (1 - k) + np.cos(2 * fa) * k
            vy = np.sin(2 * th) * (1 - k) + np.sin(2 * fa) * k
            th = 0.5 * np.arctan2(vy, vx)
        st = max(1.6, R * 0.85)
        gy, gx = np.mgrid[st / 2 : H : st, st / 2 : W : st]
        gx = (gx + rng.uniform(-0.5, 0.5, gx.shape) * st).clip(0, W - 1).ravel()
        gy = (gy + rng.uniform(-0.5, 0.5, gy.shape) * st).clip(0, H - 1).ravel()
        e = np.abs(cv[..., -3:] - d).sum(-1).astype(np.float32)
        e = cv2.GaussianBlur(e, (0, 0), max(0.6, R * 0.4))
        if detail is not None:
            e = e * detail
        ok = (e[gy.astype(int), gx.astype(int)] > t) if t > 0 else np.ones(gx.size, bool)
        gx = gx[ok]
        gy = gy[ok]
        o = rng.permutation(gx.size)
        _strokes(
            cv,
            ref.astype(np.float64),
            d.astype(np.float64),
            th.astype(np.float64),
            gx[o],
            gy[o],
            R,
            Ln,
            seed + li,
            rough,
            jit * (1 if R > 3 else 0.6),
            opac,
        )
    return cv.astype(np.float32)
