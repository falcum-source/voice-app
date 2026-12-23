from trees import *

s = Grove(1.5, 62, needles=(0.135, 0.185, 0.055), far=(0.10, 0.15, 0.075))
R = np.random.default_rng(12)
rockm = earth(
    "cliff",
    (0.085, 0.095, 0.10),
    (0.30, 0.25, 0.185),
    (0.10, 0.17, 0.035),
    (0.22, 0.26, 0.06),
    0.62,
    0.8,
    1.6,
    0.3,
    0.3,
)
# The edges of the two cliffs, from the side of the picture to the bridge and on into the gorge.
LEFT = [
    (-160, 34),
    (-20, 35),
    (80, 33.5),
    (190, 36),
    (290, 34.5),
    (380, 37),
    (440, 38),
    (470, 41),
    (474, 46),
    (462, 54),
    (480, 66),
    (470, 90),
    (492, 120),
    (430, 190),
]
RIGHT = [
    (1200, 34),
    (1060, 35),
    (960, 33.8),
    (880, 36),
    (815, 35),
    (775, 38),
    (752, 41),
    (748, 46),
    (764, 55),
    (744, 70),
    (752, 92),
    (726, 122),
    (800, 190),
]


def smoothed(p, n=3):
    p = np.array(p, float)
    for _ in range(n):
        q = np.stack([p[:-1] * 0.75 + p[1:] * 0.25, p[:-1] * 0.25 + p[1:] * 0.75], 1).reshape(-1, 2)
        p = np.concatenate([p[:1], q, p[-1:]])
    return p


def cliff(path, side, seed):
    p = smoothed(path)
    p = np.stack([s.v.x(p[:, 0], p[:, 1]), p[:, 1]], 1)
    l = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))])
    a = np.arange(0, l[-1], 0.045 if s.PX > 2 else 0.07)
    P = np.stack([np.interp(a, l, p[:, 0]), np.interp(a, l, p[:, 1])], 1)
    t = np.gradient(cv(P), axis=0)
    t /= np.linalg.norm(t, axis=1)[:, None]
    N = np.stack([t[:, 1], -t[:, 0]], 1) * side
    z = np.concatenate([np.linspace(-15, -4.6, 24), np.linspace(-4.5, 0, 100 if s.PX > 2 else 64)])
    A, Z = np.meshgrid(a, z, indexing="ij")
    k = fbm(A * 0.5 + seed, Z * 0.22, seed, 4)
    col = np.floor(fbm(A * 1.1 + seed * 2 + 0.15 * Z, Z * 0.2 + 3, seed + 1, 3) * 7) / 7
    ledge = np.floor(fbm(A * 0.4, Z * 1.4 + 5, seed + 2, 4) * 5) / 5
    out = 1.0 * k + 0.85 * col + 0.45 * ledge + 0.13 * fbm(A * 4, Z * 3, seed + 3, 4) - Z * 0.07
    lip = 0.10 * fbm(A * 0.9, A * 0, seed + 5, 4)
    z1 = Z + lip * smooth(-1, 0, Z)
    out *= 1 - 0.35 * smooth(-0.5, 0, Z)
    X = P[:, None, :] + N[:, None, :] * out[..., None]
    V = np.concatenate([X, z1[..., None]], -1)
    e = V[:, -1]
    more = []
    for q, h in ((0.12, 0.09), (0.35, 0.14), (0.8, 0.13), (1.5, 0.08), (2.4, -0.02)):
        w = e.copy()
        w[:, :2] -= N * q
        w[:, 2] += h + 0.05 * fbm(a * 3, a * 0 + q * 3, seed + 6, 3)
        more.append(w)
    V = np.concatenate([V, np.stack(more, 1)], 1)
    n, m = V.shape[:2]
    i = np.arange(n * m).reshape(n, m)
    f = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
    f = f if side > 0 else f[:, ::-1]
    obj(mesh(f"cliff{seed}", V.reshape(-1, 3), f, [rockm]))
    return e, N


def cv(P, n=9):
    k = np.ones(n) / n
    q = np.pad(P, ((n // 2, n // 2), (0, 0)), mode="edge")
    return np.stack([np.convolve(q[:, i], k, "valid") for i in (0, 1)], 1)


eL, nL = cliff(LEFT, 1, 3)
eR, nR = cliff(RIGHT, -1, 8)


def inside(u, d):
    """On top of a cliff."""
    o = np.zeros(np.shape(u), bool)
    for p, far in ((LEFT, -400), (RIGHT, 1440)):
        q = smoothed(p)
        q = np.concatenate([q + [0 if far < 0 else 0, 0], [[far, 190], [far, 34]]])
        c = np.zeros(np.shape(u), bool)
        for (x1, y1), (x2, y2) in zip(q, np.roll(q, -1, 0)):
            if y1 != y2:
                c ^= ((y1 > d) != (y2 > d)) & (u < (x2 - x1) * (d - y1) / (y2 - y1) + x1)
        o |= c
    return o


def Z(x, d):
    u = x / (s.v.k * d) + W / 2
    top = (
        0.05
        + 0.10 * fbm(x * 0.35, d * 0.2, 3, 4)
        + 0.6 * smooth(48, 110, d)
        + 0.5 * smooth(300, 0, u) * smooth(38, 60, d)
    )
    return np.where(inside(u + np.where(u < 600, 7, -7), d - 0.9), top, -16)


grass = diffuse("grass", (0.17, 0.22, 0.05), tone=0.5)
s.lay(Z, np.concatenate([np.arange(34, 62, 0.1), np.linspace(62.5, 188, 160)]), rockm)
ts = tufts(grass, 6, 30, 0.32, 0.2)
for e, n in ((eL, nL), (eR, nR)):
    for k in range(0, len(e), 5 if s.PX > 2 else 3):
        if e[k, 1] < 70:
            q = R.uniform(-0.05, 1.0)
            obj(
                ts[k % 6],
                (e[k, 0] - n[k, 0] * q, e[k, 1] - n[k, 1] * q, e[k, 2] + 0.08),
                (0, 0, k),
                R.uniform(0.6, 1.5),
            )
for k in range(2600):
    u, d = R.uniform(-20, 1060), 37 + 34 * R.random() ** 1.4
    if inside(np.array(u), np.array(d - 1)):
        obj(ts[k % 6], s.at(u, d), (0, 0, k), R.uniform(0.6, 1.5))


def ok(u, d, e=8):
    return bool(inside(np.array(u + (e if u < 600 else -e)), np.array(d - 1.2)))


for k, (i, u, d, h) in enumerate(
    [
        (4, 18, 41, 150),
        (0, 78, 45, 132),
        (2, 128, 40, 158),
        (1, 196, 46, 122),
        (3, 252, 41, 140),
        (0, 312, 45, 112),
        (2, 362, 42, 122),
        (4, 412, 47, 84),
        (0, 448, 52, 62),
        (1, 1018, 41, 154),
        (2, 964, 45, 136),
        (4, 906, 40, 142),
        (0, 862, 47, 104),
        (3, 812, 44, 98),
        (1, 776, 52, 60),
        (2, 1046, 47, 130),
    ]
):
    s.tree(s.firs[i], u, d, h, k * 1.7)
for k in range(46):
    u, d = R.uniform(-10, 1050), R.uniform(39, 60)
    if ok(u, d) and not 440 < u < 785:
        s.tree(s.small[k % 3], u, d, R.uniform(12, 40) * 48 / d, k)
for k in range(620):
    u, d = R.uniform(-20, 1060), 60 + 116 * R.random()
    if ok(u, d, 14):
        s.tree(s.farm[k % 4], u, d, R.uniform(30, 74) * 100 / (d + 38), k)
# The valley under it, far below, and a river in it.
vg = diffuse("valley", (0.10, 0.17, 0.07))


def low(x, d):
    return -15 + 11 * smooth(170, 900, d) + 1.6 * fbm(x * 0.02, d * 0.02, 6, 4)


def lowat(u, d):
    return float(low(np.array([[s.v.x(u, d)]]), np.array([[float(d)]]))[0, 0])


ground_by_view(
    "valley",
    s.v,
    lambda u, d: s.v.hz + (s.v.h - low(s.v.x(u, d), d)) / (s.v.k * d),
    vg,
    np.linspace(95, 1300, 260),
    np.linspace(330, 880, 300),
)
river = lambda d: 604 + 26 * np.sin(d * 0.021 + 1.2) * np.interp(d, [100, 400, 1000], [1, 0.8, 0.3])
for k in range(5200):
    d = 105 + 1000 * R.random() ** 1.7
    u = R.uniform(400, 830)
    if abs(u - river(d)) < 9 * 160 / d + 2:
        continue
    s.put(s.farm[k % 4], u, d, lowat(u, d) - 0.1, R.uniform(4.2, 6.5) / 10, k)
ds = np.linspace(100, 900, 200)
wv = np.concatenate(
    [[[s.v.x(river(d) + e * 8 * 160 / d, d), d, lowat(river(d), d) + 0.35] for d in ds] for e in (-1, 1)]
)
i = np.arange(199)
obj(
    mesh(
        "river",
        wv,
        np.stack([i, i + 200, i + 201, i + 1], 1),
        [diffuse("water", (0.5, 0.75, 0.8), emit=(0.6, 0.85, 0.85), strength=0.35)],
    )
)
for x, y, w, dp, h, q in [
    (-250, 3000, 1500, 1100, 118, 4),
    (560, 3300, 1500, 1100, 165, 9),
    (-1500, 3300, 1700, 1100, 150, 6),
    (1800, 3400, 1700, 1100, 150, 12),
    (150, 4600, 2600, 1100, 120, 15),
]:
    ridge(f"m{q}", x, y, w, dp, h, q, s.pk)
hill = earth(
    "hill", (0.09, 0.15, 0.08), (0.12, 0.19, 0.09), (0.10, 0.17, 0.08), (0.14, 0.20, 0.09), 0.5, 0.8, 0.05, 0.3, 1
)
for x, y, w, dp, h, q in [
    (-420, 1700, 900, 500, 62, 31),
    (380, 1800, 1000, 500, 70, 33),
    (60, 2100, 1300, 500, 60, 35),
]:
    ridge(f"h{q}", x, y, w, dp, h, q, hill, 200, 0.8, 1.1).location.z = -14
# The bridge.
rope = diffuse("rope", (0.24, 0.15, 0.08), tone=0.2)
plank = diffuse("plank", (0.30, 0.165, 0.085), tone=0.45)
p = Parts([plank, rope, s.dark])
D0 = 43.0
xa, xb = s.v.x(468, D0), s.v.x(754, D0)
sag = lambda t, a, b: a - b * (1 - (2 * t - 1) ** 2)
at = lambda t: xa + (xb - xa) * t
WIDE = 1.15
for y in (D0 - WIDE / 2, D0 + WIDE / 2):
    for x, q in ((xa - 0.1, 1), (xb + 0.1, -1)):
        p.tube((x, y, -0.7), (x - q * 0.07, y, 1.12), 0.095, 2, 0.08)
        p.ball((x - q * 0.07, y, 1.12), (0.1, 0.1, 0.05), 2)
        for z in (0.95, 0.90, 0.12):
            p.ball((x - q * 0.05, y, z), (0.12, 0.12, 0.035), 1)
        p.tube((x - q * 0.05, y, 0.92), (x - q * 1.7, y - 0.1, 0.05), 0.026, 1)
    T = np.linspace(0, 1, 60)
    for u, v in zip(T[:-1], T[1:]):
        p.tube((at(u), y, sag(u, 0.92, 1.05)), (at(v), y, sag(v, 0.92, 1.05)), 0.028, 1, k=6)
        p.tube((at(u), y, sag(u, 0.06, 1.18)), (at(v), y, sag(v, 0.06, 1.18)), 0.036, 1, k=6)
        p.tube((at(u), y, sag(u, 0.50, 1.12)), (at(v), y, sag(v, 0.50, 1.12)), 0.013, 1, k=5)
    for k in range(1, 27):
        t = k / 27
        p.tube((at(t), y, sag(t, 0.92, 1.05)), (at(t) + R.normal(0, 0.03), y, sag(t, 0.06, 1.18)), 0.016, 1, k=5)
for k in range(58):
    t = (k + 0.5) / 58
    if k in (17, 41):
        continue
    p.box(
        (at(t), D0 + R.normal(0, 0.03), sag(t, 0.11, 1.18)),
        (0.185, WIDE + 0.16 + R.normal(0, 0.05), 0.055),
        0,
        rz=R.normal(0, 0.05),
        ry=-4 * 1.18 * (2 * t - 1) / (xb - xa) + R.normal(0, 0.04),
    )
obj(p.done("bridge"))
# A stream comes over the right cliff.
fall = diffuse("fall", (0.80, 0.90, 0.93), tone=0.14, emit=(0.75, 0.9, 0.95), strength=0.12)
u0, dF = 822, 33.9
n, m = 26, 90
a, b = np.meshgrid(np.linspace(-1, 1, n), np.linspace(0, 1, m))
x = s.v.x(u0, dF) + a * (0.44 + 0.22 * b) + 0.05 * fbm(a * 5, b * 3, 3, 3)
y = dF - 0.45 * np.sqrt(b) - 0.10 * (1 - a**2) + 0.05 * fbm(a * 9, b * 2, 7, 4)
z = 0.10 - 4.8 * b**1.25
i = np.arange(n * m).reshape(m, n)
obj(
    mesh(
        "fall",
        np.stack([x, y, z], -1).reshape(-1, 3),
        np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4),
        [fall],
        attrs={"tone": (2.2 * fbm(a * 8, b * 1.6, 9, 4)).ravel()},
    )
)
q = Parts([fall])
for k in range(30):
    d = dF + k * 0.32
    q.box((s.v.x(u0, dF) + 0.35 * np.sin(k * 0.5) * k / 30, d, 0.13 + 0.012 * k), (0.85, 0.4, 0.02), 0)
obj(q.done("stream"))
s.mark((s.v.x(u0, dF), dF - 0.4, 0.1), 20)
sun((1, 0.66, 0.36), 6.4, 66, 24, 2, "sun")
world((0.16, 0.34, 0.50), (0.62, 0.56, 0.42), 0.62)
s.shoot("bridge")
