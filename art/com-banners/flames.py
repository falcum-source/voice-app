from sky import *
from brush import paint

N = 24
w, h = 46, 44
px = 3
H, W = h * px, w * px
yy, xx = np.mgrid[0:H, 0:W] / px
out = []
for f in range(N):
    t = f / N
    X = (xx - w / 2) / (w / 2)
    Y = (h - yy) / h  # 0 at the logs, 1 at the top

    def n(sx, sy, sp, seed):
        a = fbm(X * sx + 3, Y * sy - t * sp, seed, 4)
        b = fbm(X * sx + 3, Y * sy - (t - 1) * sp, seed, 4)
        k = smooth(0, 1, np.full_like(X, t))
        return (a * (1 - k) + b * k) / np.sqrt((1 - k) ** 2 + k**2 + 1e-6) * 0.95

    sway = 0.30 * n(1.1, 1.3, 1.6, 2) * Y + 0.10 * np.sin(2 * np.pi * t + Y * 5) * Y
    x = X + sway
    tongues = 0.62 + 0.30 * np.cos(x * 9.5 + 0.6) * np.exp(-x * x * 1.2) + 0.34 * n(2.6, 0.9, 1.5, 5)
    top = np.clip((1 - np.abs(x) ** 2.2) * tongues * 1.12, 0, None)
    q = (top - Y) / np.maximum(top, 0.05) + 0.16 * n(3.4, 3.2, 3.2, 9)
    edge = smooth(1.02, 0.86, np.abs(X))
    body = np.clip(q, 0, 1) * edge
    col = ramp(
        body,
        hexs("b8200c", "e83c12", "ff6a18", "ff9a28", "ffc848", "ffe98a", "fff8d0"),
        [0, 0.12, 0.28, 0.45, 0.62, 0.8, 1],
    )
    al = smooth(0.02, 0.12, body)
    lf = np.clip(1 - Y * 1.15, 0, 1)
    m = over(np.full((H, W, 3), hexs("c02a0e")[0], np.float32), col, al).astype(np.float32)
    o = paint(
        m,
        (5, 3.2, 2, 1.3),
        (6, 6, 5, 4),
        (0, 0.05, 0.07, 0.09),
        (np.full((H, W), np.pi / 2, np.float32), np.full((H, W), 0.7, np.float32)),
        jit=0.03,
        rough=1.3,
        seed=f % 4 + 1,
    )
    al = smooth(0.2, 0.8, cv2.GaussianBlur(al.astype(np.float32), (0, 0), 0.9))
    out.append(np.concatenate([o, al[..., None]], -1))
cv2.imwrite("fire.png", (np.clip(np.concatenate(out, 1), 0, 1)[..., [2, 1, 0, 3]] * 255 + 0.5).astype(np.uint8))
