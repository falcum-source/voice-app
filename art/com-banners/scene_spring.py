from trees import *

s = Grove(3.2, 74, needles=(0.055, 0.085, 0.07), far=(0.05, 0.07, 0.09), snowy=0.62)
R = np.random.default_rng(5)
CX, CY, RX, RY = s.v.x(602, 54), 55.0, 9.2, 10.4


def ring(x, y):
    """1 on the edge of the pool."""
    a = np.arctan2((y - CY) / RY, (x - CX) / RX)
    return np.hypot((x - CX) / RX, (y - CY) / RY) / (1 + 0.05 * np.sin(a * 3 + 1) + 0.04 * np.sin(a * 5))


def Z(x, d):
    g = (
        0.55 * fbm(x * 0.09, d * 0.05, 3, 5)
        + 0.12 * fbm(x * 0.5, d * 0.35, 5, 4)
        + 0.18 * np.abs(fbm(x * 0.16 + 4, d * 0.10, 8, 4))
    )
    side = np.abs(x / (s.v.k * d)) / 520
    g = (
        g
        + 3.6 * smooth(0.45, 1.25, side) * smooth(52, 110, d)
        + 1.2 * smooth(80, 240, d)
        - 0.55 * smooth(0.5, 1.1, side) * smooth(60, 40, d)
    )
    e = ring(x, d)
    g = g * smooth(1.0, 1.9, e) + 0.12 * smooth(0.95, 1.25, e)
    return g - 1.5 * smooth(1.04, 0.86, e)


s.lay(Z, np.concatenate([np.linspace(24, 130, 560), np.geomspace(131, 2500, 220)]))
m, nt = node_mat("pool")
b, o = nt.nodes.new("ShaderNodeBsdfPrincipled"), nt.nodes.new("ShaderNodeOutputMaterial")
b.inputs["Base Color"].default_value = (0.03, 0.36, 0.38, 1)
b.inputs["Roughness"].default_value = 0.07
b.inputs["Specular IOR Level"].default_value = 0.65
b.inputs["Emission Color"].default_value = (0.06, 0.62, 0.62, 1)
b.inputs["Emission Strength"].default_value = 0.22
nt.links.new(b.outputs[0], o.inputs[0])
x, y = np.linspace(CX - 10.5, CX + 10.5, 300), np.linspace(CY - 12, CY + 12, 300)
WZ = -0.10
AN = [(-2.7, 53.5), (2.55, 55.5)]


def water(X, Y):
    h = 0.010 * fbm(X * 1.2, Y * 0.8, 4, 3)
    for ax, ay in AN:
        q = np.hypot((X - CX - ax) / 1.35, (Y - ay) / 1.35)
        h = h + 0.022 * np.sin(q * 9) * np.exp(-q * 0.9)
    return WZ + h


grid("pool", x, y, water, m)
# Stones all round it, big and small, with snow on them.
dark = earth(
    "stone2",
    (0.055, 0.055, 0.075),
    (0.15, 0.14, 0.17),
    (0.80, 0.85, 0.95),
    (0.80, 0.85, 0.95),
    0.62,
    0.78,
    1.6,
    0.35,
    1,
)
wet = earth(
    "stone3", (0.05, 0.05, 0.07), (0.13, 0.12, 0.15), (0.10, 0.10, 0.13), (0.15, 0.14, 0.17), 0.62, 0.78, 1.6, 0.35, 1
)
rk = [rock(20 + i, dark, 0.3, 0.72) for i in range(7)]
rw = [rock(40 + i, wet, 0.3, 0.7) for i in range(4)]
n = 54
for k in range(n):
    a = k / n * 2 * np.pi + R.uniform(-0.05, 0.05)
    e = R.uniform(1.02, 1.10)
    f = R.uniform(0.5, 0.98) * (0.82 if np.sin(a) < -0.3 else 1.1)
    X, Y = CX + RX * e * np.cos(a), CY + RY * e * np.sin(a)
    obj(rk[k % 7], (X, Y, -0.12), (R.uniform(-0.2, 0.2), R.uniform(-0.2, 0.2), k * 1.7), f)
for k in range(46):
    a = R.uniform(0, 6.28)
    e = R.uniform(0.94, 1.0)
    obj(rw[k % 4], (CX + RX * e * np.cos(a), CY + RY * e * np.sin(a), -0.14), (0, 0, k), R.uniform(0.16, 0.34))
s.rocks(
    [
        (180, 47, 0.8),
        (214, 46, 0.45),
        (352, 50, 0.6),
        (905, 46, 0.8),
        (946, 48, 0.5),
        (420, 62, 0.5),
        (60, 46, 0.6),
        (1000, 52, 0.7),
    ]
)
# Two capybaras having a soak, each with a yuzu on its head.
fur = diffuse("fur", (0.27, 0.135, 0.06), tone=0.42)
shade = diffuse("furshade", (0.13, 0.06, 0.035), tone=0.3)
yuzu = diffuse("yuzu", (0.95, 0.42, 0.03), tone=0.12)
leaf = diffuse("leaf", (0.07, 0.22, 0.05), tone=0.3)


def capy(seed):
    """Facing +x, in the water up to its shoulders."""
    p = Parts([fur, shade, yuzu, leaf, diffuse("lash", (0.02, 0.012, 0.01))])
    r = np.random.default_rng(seed)

    def coat(c, d, n, l, flow, low=-0.2):
        """A body of [d] round [c], in hair lying along [flow]."""
        p.ball(c, d, 0, 0.012, 3)
        q = r.normal(size=(n, 3))
        q /= np.linalg.norm(q, axis=1)[:, None]
        q = q[(q[:, 2] > low) & (q[:, 1] < 0.6)]
        for v in q:
            o = np.array(c) + v * np.array(d) * 0.985
            nm = v / np.array(d)
            nm /= np.linalg.norm(nm)
            t = np.array(flow) + nm * 0.32 + r.normal(0, 0.13, 3)
            t -= nm * np.dot(t, nm) * 0.75
            t /= np.linalg.norm(t)
            w = np.cross(nm, t)
            L = l * r.uniform(0.7, 1.3)
            p.add([o - w * L * 0.14, o + w * L * 0.14, o + t * L + nm * 0.008], [[0, 1, 2, 2]], 0)

    coat((-0.80, 0, 0.0), (1.30, 0.74, 0.80), 3400, 0.20, (-1, 0, -0.35), -0.05)
    coat((-0.02, 0, 0.20), (0.86, 0.62, 0.68), 2400, 0.17, (-0.9, 0, -0.4))
    coat((0.40, 0, 0.58), (0.50, 0.43, 0.48), 1500, 0.13, (-0.8, 0, -0.5), -0.6)
    h = np.array([0.72, 0, 0.92])
    coat(h, (0.54, 0.37, 0.36), 1700, 0.11, (-1, 0, -0.1), -1)
    # The long blunt muzzle.
    coat(h + [0.42, 0, -0.07], (0.34, 0.29, 0.285), 1100, 0.07, (-1, 0, 0.05), -1)
    p.ball(h + [0.66, 0, -0.06], (0.115, 0.225, 0.215), 0, 0.01, 3)
    p.ball(h + [0.72, 0, 0.04], (0.075, 0.17, 0.11), 1, 0.01, 2)
    for a in (-1, 1):
        p.ball(h + [0.775, a * 0.075, 0.06], (0.026, 0.038, 0.034), 4)
        p.tube(h + [0.735, a * 0.02, -0.10], h + [0.56, a * 0.245, -0.155], 0.022, 4, 0.018, 6)
        # Eyes shut, content.
        T = np.linspace(-1, 1, 8)
        q = [h + [0.20 + 0.085 * t, a * (0.335 - 0.02 * t), 0.135 - 0.035 * (1 - t * t)] for t in T]
        for u, v in zip(q[:-1], q[1:]):
            p.tube(u, v, 0.034, 4, k=6)
        p.ball(h + [-0.30, a * 0.255, 0.31], (0.095, 0.05, 0.115), 0, 0.02, 2)
        p.ball(h + [-0.275, a * 0.285, 0.30], (0.055, 0.03, 0.07), 1, 0, 2)
    p.ball(h + [-0.06, 0, 0.505], (0.185, 0.185, 0.155), 2, 0.012, 3)
    p.tube(h + [-0.06, 0, 0.64], h + [-0.05, 0, 0.70], 0.014, 1, k=6)
    for t in (0.4, -1.3):
        d = np.array([np.cos(t), np.sin(t), 0.25])
        w = np.array([-np.sin(t), np.cos(t), 0]) * 0.05
        c = h + [-0.05, 0, 0.665]
        p.add([c, c + d * 0.11 + w, c + d * 0.23, c + d * 0.11 - w], [[0, 1, 2, 3]], 3)
    return p.done(f"capy{seed}")


obj(capy(1), (CX + AN[0][0], AN[0][1], WZ - 0.02), (0, 0, -0.36), 1.36)
obj(capy(2), (CX + AN[1][0], AN[1][1], WZ - 0.04), (0, 0, math.pi + 0.42), 1.28)
# A wooden pail and a folded towel by the pool.
p = Parts([s.wood, s.dark, s.sn])
for k in range(14):
    a = k / 14 * 6.283
    p.box((0.42 * np.cos(a), 0.42 * np.sin(a), 0.34), (0.05, 0.19, 0.68), 0, rz=a)
for z in (0.14, 0.52):
    for k in range(16):
        a, c = k / 16 * 6.283, (k + 1) / 16 * 6.283
        p.tube((0.46 * np.cos(a), 0.46 * np.sin(a), z), (0.46 * np.cos(c), 0.46 * np.sin(c), z), 0.022, 1, k=5)
p.box((0, 0, 0.12), (0.7, 0.7, 0.05), 0)
for k in range(3):
    p.box((1.1, 0.1, 0.06 + 0.1 * k), (0.72, 0.5, 0.09), 2, rz=0.2 + 0.05 * k, jit=0.012)
obj(p.done("pail"), s.at(778, 53, 0.02), (0, 0, 0.3), 0.9)


# The bath house.
def paper(seed):
    return diffuse("paper", (0.95, 0.72, 0.45), emit=(1, 0.56, 0.20), strength=1.5)


p = Parts([diffuse("plaster", (0.42, 0.33, 0.27), tone=0.1), s.dark, s.sn, paper(0), s.wood, s.stone])
w, d, hh = 9.2, 5.0, 2.7
p.box((0, 0, 0.32), (w + 2.6, d + 2.6, 0.22), 4)
for x in np.linspace(-w / 2 - 1, w / 2 + 1, 9):
    p.box((x, -d / 2 - 1.05, 0.0), (0.24, 0.24, 0.62), 5)
p.box((0, 0, 0.4 + hh / 2), (w, d, hh), 0)
y0 = -d / 2
for x in np.linspace(-w / 2, w / 2, 6):
    p.box((x, y0 - 0.04, 0.4 + hh / 2), (0.22, 0.2, hh), 1)
    p.box((x, y0 - 1.1, 0.4 + hh / 2), (0.17, 0.17, hh), 1)
for z in (0.5, 2.35, 3.05):
    p.box((0, y0 - 0.05, z), (w + 0.2, 0.18, 0.16), 1)
p.box((0, y0 - 1.1, 3.02), (w + 2.2, 0.16, 0.2), 1)
for k in range(5):
    x = -w / 2 + (k + 0.5) * w / 5
    p.box((x, y0 - 0.03, 1.45), (w / 5 - 0.2, 0.05, 1.75), 3)
    for q in np.linspace(-1, 1, 5):
        p.box((x + q * (w / 10 - 0.12), y0 - 0.08, 1.45), (0.045, 0.05, 1.75), 1)
    for z in np.linspace(0.62, 2.28, 6):
        p.box((x, y0 - 0.08, z), (w / 5 - 0.2, 0.05, 0.045), 1)
for x in np.linspace(-w / 2 - 1.1, w / 2 + 1.1, 12):
    p.box((x, y0 - 1.15, 0.86), (0.07, 0.07, 0.8), 1)
p.box((0, y0 - 1.15, 1.24), (w + 2.3, 0.1, 0.09), 1)
# A hipped roof with a gable on top, under a thick quilt of snow.
ew, ed, z0, z1 = w / 2 + 1.75, d / 2 + 1.75, 3.05, 5.35
rw_, rz = w * 0.31, 5.35
V = [(-ew, -ed, z0), (ew, -ed, z0), (ew, ed, z0), (-ew, ed, z0), (-rw_, 0, rz), (rw_, 0, rz)]
p.add(V, [[0, 1, 5, 4], [2, 3, 4, 5], [1, 2, 5, 5], [3, 0, 4, 4]], 1)
p.add([(a, b, c - 0.2) for a, b, c in V[:4]], [[0, 3, 2, 1]], 1)
for q in (0, 1):
    p.box((0, (-1) ** (q + 1) * ed, z0 - 0.08), (2 * ew, 0.16, 0.24), 4)
    p.box(((-1) ** q * ew, 0, z0 - 0.08), (0.16, 2 * ed, 0.24), 4)


def quilt(corners, thick, seed, n=(70, 34)):
    """Snow over the slope between four corners, rounded off at its foot, bending up to the eaves."""
    A, B, C, D = (np.array(c, float) for c in corners)
    a, b = np.meshgrid(np.linspace(0, 1, n[0]), np.linspace(0, 1, n[1]))
    P = (A + (B - A) * a[..., None]) * (1 - b[..., None]) + (D + (C - D) * a[..., None]) * b[..., None]
    wide = np.linalg.norm(B - A) * (1 - b) + np.linalg.norm(C - D) * b
    e = np.clip(b * np.linalg.norm(D - A) / thick * 1.5, 0, 1) ** 0.5
    N = np.cross(B - A, D - A)
    N /= np.linalg.norm(N)
    N = N if N[2] > 0 else -N
    h = thick * e * (1 + 0.32 * fbm(a * wide * 0.5 + seed, b * 4, seed, 4)) - 0.28 * np.sin(b * np.pi) * 1.0
    P = P + N * h[..., None]
    P[..., 2] += 0.42 * (np.abs(2 * a - 1) ** 3) * (1 - b) ** 2
    P[0, :, 2] -= 0.05 + 0.1 * fbm(a[0] * wide[0] * 1.2, a[0] * 0, seed, 3)
    i = np.arange(a.size).reshape(a.shape)
    p.add(
        P.reshape(-1, 3),
        np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4),
        2,
        np.zeros(a.size),
    )


ex, ey = ew + 0.12, ed + 0.12
quilt([(-ex, -ey, z0), (ex, -ey, z0), (rw_ + 0.1, 0.05, rz), (-rw_ - 0.1, 0.05, rz)], 0.62, 1)
quilt([(ex, -ey, z0), (ex, ey, z0), (rw_, 0.1, rz), (rw_, -0.1, rz)], 0.62, 2, (40, 34))
quilt([(-ex, ey, z0), (-ex, -ey, z0), (-rw_, -0.1, rz), (-rw_, 0.1, rz)], 0.62, 3, (40, 34))
p.slab((-rw_ - 0.5, -0.45, rz + 0.12), (2 * rw_ + 1, 0, 0), (0, 0.9, 0), 0.5, 2, (50, 14), 6, 0.3)
HU, HD, HT, HS = 812, 84, -0.10, 1.0
hz0 = s.gz(HU, HD) + 0.1
obj(p.done("bath"), (s.v.x(HU, HD), HD, hz0), (0, 0, HT), HS)
lt = lantern(s)
for q in (-1, 1):
    X = s.v.x(HU, HD) + q * (w / 2 + 0.9)
    Y = HD + y0 - 1.3 + q * (w / 2 + 0.9) * math.sin(HT)
    obj(lt, (X, Y, hz0 + 1.75), (0, 0, 0), 1.7)
    s.mark((X, Y, hz0 + 2.2), 7)
    lamp((1, 0.5, 0.16), 260, (X, Y - 0.6, hz0 + 2.0), 0.25, "warm")
for k in range(4):
    lamp((1, 0.5, 0.17), 230, (s.v.x(HU, HD) - 3.6 + 2.4 * k, HD + y0 - 1.9, hz0 + 1.3), 0.6, "warm")
# Stone lanterns light the way to the water.
stone = Parts([s.stone, s.fire, s.sn])
stone.tube((0, 0, 0), (0, 0, 0.18), 0.42, 0, k=6)
stone.tube((0, 0, 0.18), (0, 0, 0.95), 0.17, 0, k=8)
stone.tube((0, 0, 0.95), (0, 0, 1.12), 0.26, 0, 0.40, k=6)
stone.box((0, 0, 1.34), (0.36, 0.36, 0.36), 1)
for a in (-1, 1):
    for c in (-1, 1):
        stone.box((a * 0.21, c * 0.21, 1.34), (0.09, 0.09, 0.46), 0)
stone.tube((0, 0, 1.56), (0, 0, 1.86), 0.60, 0, 0.12, k=6)
stone.ball((0, 0, 1.80), (0.54, 0.54, 0.20), 2, 0.04, 3)
stone = stone.done("stonelantern")
for u, d_ in ((424, 58), (742, 70)):
    x_, y_, z_ = s.at(u, d_)
    obj(stone, (x_, y_, z_ - 0.05), (0, 0, 0.3), 1.35)
    s.mark((x_, y_ - 0.3, z_ + 1.8), 7)
    lamp((1, 0.5, 0.16), 170, (x_, y_ - 0.75, z_ + 1.75), 0.2, "warm")
for k, (i, u, d_, h) in enumerate(
    [
        (4, 26, 47, 176),
        (0, 96, 54, 150),
        (2, 158, 50, 168),
        (1, 228, 60, 128),
        (3, 292, 56, 142),
        (0, 352, 68, 104),
        (4, 404, 78, 84),
        (2, 440, 92, 66),
        (1, 1022, 50, 172),
        (0, 962, 58, 146),
        (4, 914, 70, 112),
        (2, 704, 104, 66),
        (3, 884, 88, 88),
        (0, 726, 112, 52),
    ]
):
    s.tree(s.firs[i], u, d_, h, k * 1.7)
s.shrubs(26, [(-10, 400), (880, 1050)], (52, 100), (16, 40))
s.wood_far(2300, 125, 420, (30, 60), lambda u, d: abs(u - 590) < 90 * (150 / d))
for x, y, w_, dp, h, q in [
    (260, 3000, 1300, 1100, 235, 21),
    (-900, 3200, 1500, 1100, 190, 9),
    (1150, 3300, 1500, 1100, 205, 12),
    (-2000, 3600, 1700, 1100, 200, 4),
    (-250, 4300, 2200, 1100, 150, 6),
]:
    ridge(f"m{q}", x, y, w_, dp, h, q, s.pk)
lamp((0.35, 0.95, 0.95), 60, (CX, CY - 3, 1.4), 1.5, "pool")
sun((1, 0.50, 0.42), 5.2, -64, 14, 3, "sun")
world((0.10, 0.17, 0.48), (0.50, 0.34, 0.48), 0.62)
s.shoot("spring", ("sun", "warm", "pool"))
