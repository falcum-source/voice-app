from trees import *

s = Grove(3.0, 82, needles=(0.06, 0.095, 0.05), far=(0.045, 0.075, 0.07))
R = np.random.default_rng(9)
FU, FD = 602, 52.0
FX = s.v.x(FU, FD)


def Z(x, d):
    side = np.abs(x / (s.v.k * d)) / 520
    g = 0.42 * fbm(x * 0.10, d * 0.06, 3, 5) + 0.10 * fbm(x * 0.5, d * 0.35, 5, 4)
    g = g * smooth(1.5, 9, np.hypot(x - FX, (d - FD) * 0.6))
    return g + 3.2 * smooth(0.4, 1.25, side) * smooth(54, 120, d) + 0.9 * smooth(80, 240, d)


ground = earth(
    "meadow", (0.10, 0.13, 0.05), (0.14, 0.15, 0.06), (0.09, 0.13, 0.045), (0.15, 0.16, 0.065), 0.4, 0.8, 0.5, 0.3, 1
)
s.lay(Z, np.concatenate([np.linspace(24, 130, 420), np.geomspace(131, 2500, 220)]), ground)
grass = diffuse("grass", (0.13, 0.18, 0.055), tone=0.55)
ts = tufts(grass, 6, 34, 0.55, 0.36)
for k in range(5200):
    u, d = R.uniform(-20, 1060), 37 + 60 * R.random() ** 1.5
    x = s.v.x(u, d)
    if np.hypot(x - FX, (d - FD) * 0.7) < 3.4 + R.random() * 1.6 or (0 < x - FX < 13.5 and 51 < d < 62):
        continue
    obj(ts[k % 6], s.at(u, d, -0.02), (0, 0, k), R.uniform(0.5, 1.15))
flowers = Parts([diffuse("petal", (0.75, 0.72, 0.85)), grass])
for k in range(5):
    a = k * 1.257
    e = np.array([np.cos(a), np.sin(a), 0.3])
    flowers.add(
        [
            [0, 0, 0.5],
            np.array([0, 0, 0.5]) + e * 0.05 + [e[1] * 0.03, -e[0] * 0.03, 0],
            np.array([0, 0, 0.5]) + e * 0.1,
            np.array([0, 0, 0.5]) + e * 0.05 - [e[1] * 0.03, -e[0] * 0.03, 0],
        ],
        [[0, 1, 2, 3]],
        0,
    )
flowers.tube((0, 0, 0), (0, 0, 0.5), 0.012, 1, k=4)
flowers = flowers.done("flower")
for k in range(260):
    u, d = R.uniform(-10, 1050), 39 + 24 * R.random()
    if abs(s.v.x(u, d) - FX - 4) > 11:
        obj(flowers, s.at(u, d), (0, 0, k), R.uniform(0.7, 1.4))
# The fire: stones round it, logs in it. The flames themselves move, in the app.
char = diffuse("char", (0.03, 0.022, 0.02), tone=0.3)
bark = diffuse("bark", (0.17, 0.095, 0.055), tone=0.4)
cut = diffuse("cut", (0.52, 0.34, 0.18), tone=0.15)
glow = diffuse("ember", (0.6, 0.12, 0.02), emit=(1, 0.24, 0.03), strength=5)
rs = [
    rock(
        60 + i,
        earth(
            f"st{i}",
            (0.10, 0.10, 0.12),
            (0.19, 0.18, 0.19),
            (0.14, 0.14, 0.16),
            (0.2, 0.19, 0.2),
            0.6,
            0.8,
            1.6,
            0.3,
            1,
        ),
        0.28,
        0.75,
    )
    for i in range(4)
]
for k in range(13):
    a = k / 13 * 6.283
    obj(rs[k % 4], (FX + 1.30 * np.cos(a), FD + 1.25 * np.sin(a), 0.08), (0, 0, k * 1.9), R.uniform(0.24, 0.34))
p = Parts([char, glow, bark, cut])
for k in range(7):
    a = k / 7 * 6.283 + 0.3
    p.tube(
        (0.92 * np.cos(a), 0.92 * np.sin(a), 0.08),
        (0.08 * np.cos(a + 0.5), 0.08 * np.sin(a + 0.5), 0.85),
        0.115,
        0,
        0.08,
        8,
    )
for k in range(26):
    p.ball((R.normal(0, 0.36), R.normal(0, 0.36), 0.08), (0.10, 0.10, 0.07), 1, 0.1, 1)
obj(p.done("logs"), (FX, FD, 0.02))


def log(l, r0, seed):
    q = Parts([bark, cut])
    r = np.random.default_rng(seed)
    n = 26
    a = np.linspace(0, 2 * np.pi, n, endpoint=False)
    xs = np.linspace(-l / 2, l / 2, 24)
    v = np.array(
        [
            [
                x,
                r0 * (1 + 0.07 * np.sin(b * 9 + x * 2) + 0.05 * r.normal()) * np.cos(b),
                r0 * (1 + 0.07 * np.sin(b * 9 + x * 2)) * np.sin(b),
            ]
            for x in xs
            for b in a
        ]
    )
    i = np.arange(24 * n).reshape(24, n)
    q.add(
        v,
        np.stack([i[:-1], np.roll(i[:-1], -1, 1), np.roll(i[1:], -1, 1), i[1:]], -1).reshape(-1, 4),
        0,
        r.uniform(-1, 1, len(v)),
    )
    for e in (-1, 1):
        for k in range(4):
            q.tube((e * l / 2, 0, 0), (e * (l / 2 + 0.012 + 0.004 * k), 0, 0), r0 * (0.98 - 0.23 * k), k % 2, k=24)
    return q.done(f"log{seed}")


obj(log(3.4, 0.36, 1), (FX - 4.1, FD + 1.0, 0.34), (0, 0, 0.30))
for k in range(7):
    x_, z_ = [(-0.6, 0), (0, 0), (0.6, 0), (-0.3, 0.42), (0.3, 0.42), (0, 0.84), (1.2, 0)][k]
    obj(log(1.7, 0.24, 5 + k), (FX - 8.4 + x_, FD + 3.0, 0.28 + z_), (0, 0, math.pi / 2 - 0.25))
# The tent, lit from the inside by a lamp and from the front by the fire.
cloth = diffuse("cloth", (0.62, 0.22, 0.085), tone=0.06)
inner = diffuse("inner", (0.95, 0.60, 0.28), tone=0.05, emit=(1, 0.52, 0.17), strength=0.75)
trim = diffuse("trim", (0.78, 0.60, 0.40))
p = Parts([cloth, inner, trim, s.dark, s.wood, diffuse("bed", (0.13, 0.22, 0.36), tone=0.1)])
TW, TL, TH = 2.55, 6.4, 3.75


def side(sx, m, k=0.0, n=(40, 26)):
    """One wall of the tent, sagging a little between its poles."""
    a, b = np.meshgrid(np.linspace(0, 1, n[0]), np.linspace(0, 1, n[1]))
    y = -TL / 2 + a * TL
    top = TH - 0.22 * np.sin(a * np.pi)
    sag = 0.28 * np.sin(b * np.pi) * (0.6 + 0.4 * np.sin(a * np.pi)) + 0.035 * np.sin(a * 24 + b * 5) * np.sin(
        b * np.pi
    )
    x = sx * ((TW - k) * (1 - b) - 0.75 * sag)
    z = b * (top - k) - 0.5 * sag
    i = np.arange(a.size).reshape(a.shape)
    p.add(
        np.stack([x, y, z], -1).reshape(-1, 3),
        np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4),
        m,
        np.sin(a * 24).ravel() * 0.6,
    )


for sx in (-1, 1):
    side(sx, 0)
    side(sx, 1, 0.06)
    # The flaps, tied back.
    n = 14
    t = np.linspace(0, 1, n)
    o = np.stack([sx * TW * (1 - t), np.full(n, -TL / 2), t * TH], 1)
    q = np.stack(
        [
            sx * (TW * (1 - t) * (0.46 + 0.30 * np.abs(t - 0.36) ** 0.8)),
            np.full(n, -TL / 2 - 0.12) - 0.18 * np.sin(t * np.pi),
            t * TH,
        ],
        1,
    )
    i = np.arange(n - 1)
    p.add(np.concatenate([o, q]), np.stack([i, i + 1, i + 1 + n, i + n], 1), 0)
    for u, v in zip(q[:-1], q[1:]):
        p.tube(u, v, 0.045, 2, k=6)
    p.tube((sx * TW, -TL / 2, 0), (0, -TL / 2, TH), 0.05, 2, k=6)
    for y in (-TL / 2, 0, TL / 2):
        p.tube(
            (sx * TW * 0.5, y, TH * 0.5),
            (sx * (TW + 1.5), y + (0.8 if y > 0 else -0.8 if y < 0 else 0), 0.02),
            0.018,
            2,
            k=5,
        )
        p.tube(
            (sx * (TW + 1.5), y + (0.8 if y > 0 else -0.8 if y < 0 else 0), -0.1),
            (sx * (TW + 1.62), y, 0.28),
            0.035,
            3,
            k=5,
        )
p.add([(-TW, TL / 2, 0), (TW, TL / 2, 0), (0, TL / 2, TH)], [[0, 1, 2]], 1)
p.tube((0, -TL / 2, 0), (0, -TL / 2, TH + 0.32), 0.06, 4)
p.tube((0, -TL / 2, TH + 0.2), (0, -TL / 2 - 3.0, 0.02), 0.018, 2, k=5)
p.ball((0, -0.6, 0.22), (1.5, 2.6, 0.24), 5, 0.02, 3)
p.ball((0.1, 1.6, 0.45), (0.8, 0.4, 0.25), 2, 0.02, 3)
TX, TY, TA = FX + 7.4, FD + 5.2, -0.62
obj(p.done("tent"), (TX, TY, 0.02), (0, 0, TA), 1.0)
lamp((1, 0.55, 0.2), 150, (TX, TY, 2.4), 0.3, "warm")
# Someone on the log, wrapped in a blanket, with a mug.
coat = diffuse("coat", (0.10, 0.17, 0.27), tone=0.12)
blanket = diffuse("blanket", (0.55, 0.13, 0.075), tone=0.2)
check = diffuse("check", (0.78, 0.55, 0.30), tone=0.1)
skin = diffuse("skin", (0.62, 0.36, 0.24))
hat = diffuse("hat", (0.72, 0.50, 0.16), tone=0.25)
p = Parts([coat, blanket, check, skin, hat, s.dark, trim])
n, m = 44, 30
a, b = np.meshgrid(np.linspace(0, 2 * np.pi, n), np.linspace(0, 1, m))
fold = 1 + (0.05 + 0.05 * (1 - b)) * np.sin(a * 7 + b * 2) + 0.03 * np.sin(a * 13)
w = np.interp(b, [0, 0.25, 0.55, 0.8, 0.93, 1], [0.66, 0.62, 0.55, 0.50, 0.30, 0.17])
x = 0.10 * b * 1.0 + w * fold * np.cos(a) * 0.92
y = w * fold * np.sin(a)
z = -0.18 + b * 1.42
i = np.arange(n * m).reshape(m, n)
f = np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4)
band = (np.sin(b * 40) > 0.75) | (np.sin(a * 9) > 0.86)
mi = np.where(band[:-1, :-1].ravel(), 2, 1)
v = np.stack([x, y, z], -1).reshape(-1, 3)
for k in (1, 2):
    p.add(v, f[mi == k], k)
for q in (-1, 1):
    p.tube((0.25, q * 0.22, 0.10), (0.98, q * 0.24, 0.16), 0.19, 0, 0.15)
    p.tube((0.98, q * 0.24, 0.16), (1.05, q * 0.24, -0.56), 0.15, 0, 0.12)
    p.ball((0.98, q * 0.24, 0.16), (0.16, 0.16, 0.16), 0)
    p.ball((1.17, q * 0.24, -0.60), (0.25, 0.13, 0.12), 5)
    p.tube((0.42, q * 0.34, 0.62), (0.80, q * 0.10, 0.66), 0.12, 1, 0.09)
    p.ball((0.84, q * 0.08, 0.66), (0.09, 0.08, 0.09), 3)
p.tube((0.92, 0, 0.58), (0.92, 0, 0.80), 0.085, 6, 0.09)
h = np.array([0.18, 0, 1.46])
p.tube((0.12, 0, 1.15), h, 0.13, 3)
p.ball(h, (0.25, 0.225, 0.27), 3, 0, 3)
p.ball(h + [0.245, 0, -0.03], (0.045, 0.035, 0.045), 3)
p.ball(h + [-0.03, 0, 0.08], (0.275, 0.262, 0.255), 4, 0.012, 3)
p.tube(h + [-0.03, 0, 0.0], h + [-0.02, 0, 0.09], 0.282, 4, 0.284, 26)
p.ball(h + [-0.05, 0, 0.36], (0.095, 0.095, 0.09), 6, 0.08, 2)
p.ball(h + [-0.12, 0, -0.16], (0.26, 0.25, 0.14), 5, 0.02, 3)
obj(p.done("camper"), (FX - 3.85, FD + 0.75, 0.86), (0, 0, -0.10), 1.28)
# A kettle on a stone, a pack against the log.
p = Parts([s.iron, diffuse("tin", (0.10, 0.22, 0.26), gloss=0.5), coat, s.wood, trim])
p.ball((0, 0, 0.24), (0.27, 0.27, 0.23), 1, 0, 3)
p.ball((0, 0, 0.48), (0.07, 0.07, 0.05), 0)
p.tube((0.2, 0, 0.26), (0.42, 0, 0.42), 0.055, 1, 0.035)
T = np.linspace(0, np.pi, 12)
for u, v_ in zip(T[:-1], T[1:]):
    p.tube(
        (0.23 * np.cos(u), 0, 0.36 + 0.3 * np.sin(u)), (0.23 * np.cos(v_), 0, 0.36 + 0.3 * np.sin(v_)), 0.018, 0, k=5
    )
obj(p.done("kettle"), (FX + 1.85, FD - 0.6, 0.0), (0, 0, 0.4), 1.15)
p = Parts([diffuse("pack", (0.16, 0.24, 0.12), tone=0.1), s.dark, trim])
p.ball((0, 0, 0.62), (0.44, 0.34, 0.62), 0, 0.012, 3)
p.ball((0, -0.28, 0.45), (0.28, 0.16, 0.26), 0, 0.012, 3)
p.ball((0, 0, 1.14), (0.46, 0.32, 0.17), 1, 0.012, 3)
p.tube((-0.55, 0, 1.36), (0.55, 0, 1.36), 0.16, 2, k=14)
obj(p.done("pack"), (FX - 6.1, FD + 1.6, 0.0), (0.1, 0.12, 0.3), 1.0)
for k, (i, u, d, h) in enumerate(
    [
        (4, 22, 46, 196),
        (0, 92, 52, 160),
        (2, 152, 47, 186),
        (1, 226, 56, 142),
        (3, 290, 51, 166),
        (0, 350, 62, 124),
        (4, 408, 70, 104),
        (2, 452, 80, 84),
        (1, 1022, 47, 190),
        (0, 958, 54, 160),
        (4, 900, 60, 134),
        (3, 842, 70, 112),
        (2, 796, 78, 92),
        (0, 484, 96, 62),
        (1, 754, 98, 62),
    ]
):
    s.tree(s.firs[i], u, d, h, k * 1.7)
s.shrubs(30, [(-10, 430), (800, 1050)], (54, 105), (14, 40))
s.wood_far(2500, 112, 420, (32, 62), lambda u, d: abs(u - 620) < 80 * (150 / d))
for k, (u, d, z) in enumerate(
    [(128, 41, 0.6), (262, 43, 0.45), (884, 43, 0.7), (922, 44, 0.4), (1000, 41, 0.5), (520, 60, 0.5)]
):
    obj(rs[k % 4], s.at(u, d), (0, 0, k * 1.3), z)
for x, y, w, dp, h, q in [
    (180, 3000, 1500, 1100, 220, 9),
    (-900, 3200, 1500, 1100, 185, 21),
    (1250, 3300, 1500, 1100, 200, 12),
    (-2100, 3600, 1700, 1100, 210, 4),
]:
    ridge(f"m{q}", x, y, w, dp, h, q, s.pk)
for a, b, z, e in ((0, -0.35, 1.5, 900), (-0.4, -0.9, 0.9, 420), (0.5, -0.6, 3.0, 1900)):
    lamp((1, 0.44, 0.12), e, (FX + a, FD + b, z), 0.5, "warm")
s.mark((FX, FD - 0.9, 0.12), 21)
sun((0.45, 0.62, 1), 3.8, -58, 30, 2, "sun")
world((0.05, 0.10, 0.34), (0.16, 0.22, 0.44), 0.62)
s.shoot("camp")
