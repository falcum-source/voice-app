from kit import *

HZ = 1 - 40 / 150
s = Set(1.72, HZ, 45, seed=3)
k = s.v.k
D = 0.022 / k
r = s.r
X = lambda u: (u - 520) * 0.022


def yy(back):
    return D - back


pine = s.nd
red = diffuse("red", (0.50, 0.025, 0.03), tone=0.2)
cream = diffuse("cream", (0.80, 0.70, 0.55), tone=0.1)
green = diffuse("green", (0.04, 0.14, 0.10), tone=0.2)
gold = diffuse("gold", (0.85, 0.48, 0.10), gloss=0.6)
blue = diffuse("blue", (0.06, 0.12, 0.30), tone=0.2)
teal = diffuse("teal", (0.05, 0.15, 0.16), tone=0.15)
stones = [
    diffuse(f"st{i}", c, tone=0.25)
    for i, c in enumerate([(0.20, 0.16, 0.16), (0.27, 0.21, 0.19), (0.15, 0.13, 0.15), (0.32, 0.25, 0.21)])
]
mortar = diffuse("mortar", (0.06, 0.045, 0.05))
plank = diffuse("plank", (0.24, 0.115, 0.06), tone=0.38)
floor = diffuse("floor", (0.23, 0.11, 0.06), tone=0.45, gloss=0.35)


def emis(name, path, st):
    m, nt = node_mat(name)
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    e = nt.nodes.new("ShaderNodeEmission")
    t = nt.nodes.new("ShaderNodeTexImage")
    t.image = bpy.data.images.load(path)
    t.image.colorspace_settings.name = "sRGB"
    e.inputs[1].default_value = st
    nt.links.new(t.outputs[0], e.inputs[0])
    nt.links.new(e.outputs[0], o.inputs[0])
    return m


def picture(mat, c, w, h):
    me = mesh(
        "pic",
        [
            [c[0] - w / 2, c[1], c[2] - h / 2],
            [c[0] + w / 2, c[1], c[2] - h / 2],
            [c[0] + w / 2, c[1], c[2] + h / 2],
            [c[0] - w / 2, c[1], c[2] + h / 2],
        ],
        [[0, 1, 2, 3]],
        [mat],
    )
    u = me.uv_layers.new()
    u.data.foreach_set("uv", np.array([[0, 0], [1, 0], [1, 1], [0, 1]], np.float32).ravel())
    obj(me)


# walls of planks, a floor
p = Parts([plank, s.dark, floor])
for i in range(16):
    z = 0.1 + i * 0.2
    x = -14.0
    while x < 14:
        L = r.uniform(2.2, 4.5)
        p.box((x + L / 2, yy(-0.05) + r.normal(0, 0.008), z), (L - 0.012, 0.1, 0.188), 0)
        x += L
p.box((0, yy(-0.14), 1.6), (30, 0.05, 4), 1)
for j in range(38):
    y = yy(0.12 + j * 0.26)
    x = -14.0 + r.uniform(-1, 0)
    while x < 14:
        L = r.uniform(1.6, 3.8)
        p.box((x + L / 2, y, -0.03), (L - 0.014, 0.248, 0.06), 2)
        x += L
p.box((0, yy(0.03), 0.09), (30, 0.08, 0.2), 1)
for x in (-10.2, -5.05, 0.0, 3.63, 7.0, 11.2):
    p.box((x, yy(0.06), 1.5), (0.24, 0.24, 3.2), 1)
obj(p.done("room"))
wins = [X(352), X(905)]
# windows, with the snow outside
import cv2

im = cv2.imread("clearing_b.png")
H0, W0 = im.shape[:2]
q = H0 / 150
cv2.imwrite("win1.png", im[int(8 * q) : int(140 * q), int(150 * q) : int(330 * q)])
cv2.imwrite("win2.png", im[int(8 * q) : int(140 * q), int(740 * q) : int(920 * q)])
for i, x in enumerate(wins):
    picture(emis(f"out{i}", OUT + f"win{i+1}.png", 0.5), (x, yy(-0.02 + 0.05), 1.45), 1.9, 1.4)
    w = Parts([s.dark, red, s.sn, gold, cream, plank])
    y = yy(0.1)
    for a in (-1, 0, 1):
        w.box((x + a * 0.95, y, 1.45), (0.12 if a else 0.07, 0.16, 1.52), 0)
    for z in (0.72, 1.45, 2.18):
        w.box((x, y, z), (2.02, 0.16, 0.12 if z != 1.45 else 0.06), 0)
    for a in (-0.47, 0.47):
        w.slab((x + a - 0.4, y - 0.1, 0.77), (0.8, 0, 0), (0, 0.12, 0), 0.09, 2, (12, 5), 3)
    w.box((x, y - 0.12, 0.66), (2.3, 0.36, 0.07), 5)
    w.tube((x - 1.5, y - 0.15, 2.32), (x + 1.5, y - 0.15, 2.32), 0.03, 3)
    for a in (-1, 1):  # curtains, tied back
        n = 26
        t = np.linspace(0, 1, 14)
        V = []
        for tt in t:
            z = 2.32 - tt * 1.95
            wd = 0.62 - 0.42 * np.exp(-(((tt - 0.58) / 0.2) ** 2)) + 0.03 * tt
            for u in np.linspace(0, 1, n):
                V.append(
                    [
                        x + a * (1.42 - u * wd),
                        y - 0.17 - 0.055 * np.sin(u * 24 + tt * 1.5) * (1 - 0.4 * np.exp(-(((tt - 0.58) / 0.12) ** 2))),
                        z,
                    ]
                )
        g = np.arange(14 * n).reshape(14, n)
        w.add(
            V,
            np.stack([g[:-1, :-1], g[:-1, 1:], g[1:, 1:], g[1:, :-1]], -1).reshape(-1, 4),
            1,
            np.tile(np.sin(np.linspace(0, 24, n)) * 0.9, 14),
        )
        w.box((x + a * 1.32, y - 0.22, 2.32 - 0.58 * 1.95), (0.26, 0.16, 0.07), 3)
    obj(w.done("win"))
    l = bpy.data.lights.new("sky", "AREA")
    l.color = (0.45, 0.55, 1)
    l.energy = 26
    l.size = 1.8
    o = bpy.data.objects.new("sky", l)
    s.sc.collection.objects.link(o)
    o.location = (x, yy(0.35), 1.6)
    o.rotation_euler = (math.radians(62), 0, 0)
    o.lightgroup = "sun"
# a seat under the near one
q = Parts([plank, red, cream, green, blue])
x = wins[0]
q.box((x, yy(0.45), 0.24), (2.5, 0.7, 0.48), 0)
q.box((x, yy(0.45), 0.52), (2.44, 0.68, 0.12), 3)
for a, m, t in ((-0.85, 1, 0.3), (-0.35, 2, -0.2), (0.8, 4, -0.35)):
    q.box((x + a, yy(0.32), 0.76), (0.42, 0.16, 0.4), m, ry=t, rx=0.2)
obj(q.done("seat"))
# the chimney of stones, the fire's mouth in it
cx = X(602)
f = Parts(stones + [mortar, s.dark, plank])
bw, op, oh = 3.1, 0.78, 0.62
Y = yy(0.7)
for x0, x1, z0, z1 in (
    (-bw / 2, -op, 0, 1.42),
    (op, bw / 2, 0, 1.42),
    (-op, op, 1.02, 1.42),
    (-bw / 2 * 0.78, bw / 2 * 0.78, 1.55, 3.2),
):
    f.box((cx + (x0 + x1) / 2, Y + 0.42, (z0 + z1) / 2), (x1 - x0, 0.68, z1 - z0), 4)
    z = z0
    while z < z1 - 0.03:
        hh = min(r.uniform(0.15, 0.24), z1 - z)
        x = x0
        while x < x1 - 0.04:
            L = min(r.uniform(0.2, 0.46), x1 - x)
            f.box(
                (cx + x + L / 2, Y + 0.03 + r.normal(0, 0.02), z + hh / 2),
                (L - 0.025, 0.2, hh - 0.025),
                int(r.integers(4)),
                jit=0.012,
            )
            x += L
        z += hh
for i in range(11):
    a = np.pi * (i + 0.5) / 11
    f.box(
        (cx + np.cos(a) * (op + 0.08), Y - 0.05, 0.66 + np.sin(a) * 0.36),
        (0.26, 0.24, 0.2),
        3 if i % 2 else 1,
        ry=-(a - np.pi / 2) * 0.8,
        jit=0.012,
    )
for sx in (-1, 1):
    for i in range(3):
        f.box(
            (cx + sx * (op + 0.1), Y - 0.05, 0.11 + i * 0.21), (0.27, 0.24, 0.195), 3 if (i + sx) % 2 else 1, jit=0.012
        )
f.box((cx, Y + 0.68, 0.6), (2 * op + 0.3, 0.08, 1.4), 4)
f.box((cx, Y + 0.35, 0.0), (2 * op + 0.2, 0.9, 0.06), 4)
for i in range(9):
    f.box((cx - 1.75 + i * 0.44, Y - 0.38, 0.045), (0.42, 0.72, 0.13), int(r.integers(4)), jit=0.01)
f.box((cx, Y - 0.08, 1.49), (3.5, 0.62, 0.17), 5, jit=0.012)
f.box((cx, Y - 0.13, 1.6), (3.66, 0.68, 0.06), 6, jit=0.006)
for sx in (-1, 1):
    f.box((cx + sx * 1.42, Y - 0.06, 1.32), (0.2, 0.36, 0.24), 5)
obj(f.done("chimney"))
fl = Parts([s.dark, s.iron, diffuse("ember", (0.2, 0.03, 0.01), emit=(1, 0.22, 0.03), strength=2.2), plank])
for a, b, z, t in ((-0.42, 0.42, 0.20, 0.08), (-0.40, 0.44, 0.22, -0.12), (-0.33, 0.36, 0.36, 0.05)):
    fl.tube((cx + a, Y + 0.18 + t, z), (cx + b, Y + 0.3 - t, z + 0.02), 0.085, 0, k=9)
    fl.tube(
        (cx + a - 0.004, Y + 0.18 + t - 0.02, z - 0.03), (cx + b + 0.004, Y + 0.3 - t - 0.02, z - 0.01), 0.078, 2, k=9
    )
for i in range(9):
    fl.tube((cx - 0.6 + i * 0.15, Y - 0.02, 0.06), (cx - 0.6 + i * 0.15, Y - 0.02, 0.30), 0.012, 1, k=6)
fl.tube((cx - 0.66, Y - 0.02, 0.29), (cx + 0.66, Y - 0.02, 0.29), 0.016, 1, k=6)
for i, (a, b) in enumerate([(a * 0.2 + b * 0.1, b * 0.175) for b in range(4) for a in range(5 - b)]):
    fl.tube((cx - 2.75 + a, Y - 0.35, 0.1 + b), (cx - 2.75 + a, Y + 0.25, 0.1 + b), 0.095, 3 if i % 3 else 0, k=9)
obj(fl.done("logs"))
# what hangs and stands on the mantel
g = Parts([pine, red, cream, gold, green, blue, s.dark, s.fire])
mz = 1.63
for i in range(620):
    t = r.random()
    x = cx - 1.72 + 3.44 * t
    sag = 0.17 * abs(np.sin(t * np.pi * 4))
    g.spray((x, Y - 0.44 + r.normal(0, 0.03), 1.56 - sag + r.normal(0, 0.035)), 0.15, 0, (0, -0.35, -0.2), 1, 0.13)
for i in range(5):
    x = cx - 1.72 + i * 0.86
    for a in (-1, 1):
        g.ball((x + a * 0.1, Y - 0.55, 1.58), (0.1, 0.05, 0.065), 1)
        g.box((x + a * 0.05, Y - 0.55, 1.44), (0.055, 0.03, 0.22), 1, ry=a * 0.25)
    g.ball((x, Y - 0.58, 1.57), (0.045, 0.04, 0.045), 1)
for i in range(30):
    t = (i + 0.5) / 30
    x = cx - 1.72 + 3.44 * t
    pt = (x, Y - 0.56, 1.57 - 0.17 * abs(np.sin(t * np.pi * 4)))
    s.mark(pt, i % 5)
for i, (a, m) in enumerate([(-1.28, 1), (-0.43, 4), (0.43, 1), (1.28, 5)]):
    x = cx + a
    z = 1.36
    y = Y - 0.42
    w = 0.105
    g.tube((x, y, z), (x, y, z - 0.34), w, m, w * 0.92, 14)
    g.ball((x, y, z - 0.36), (w * 0.98, 0.1, w), m)
    g.tube((x, y, z - 0.37), (x + 0.17, y - 0.03, z - 0.45), w * 0.95, m, w * 0.72, 12)
    g.ball((x + 0.19, y - 0.03, z - 0.455), (0.085, 0.08, 0.078), 2)
    g.tube((x, y, z + 0.02), (x, y, z - 0.11), w * 1.22, 2, w * 1.25, 14)
for a, h in ((-1.5, 0.3), (-1.32, 0.2), (-1.12, 0.13), (1.52, 0.26), (1.36, 0.16)):
    g.tube((cx + a, Y - 0.15, mz), (cx + a, Y - 0.15, mz + h), 0.036, 2, k=9)
    g.tube((cx + a, Y - 0.15, mz), (cx + a, Y - 0.15, mz + 0.03), 0.07, 3, k=9)
    s.mark((cx + a, Y - 0.15, mz + h + 0.03), 6)
    lamp((1, 0.6, 0.22), 2.2, (cx + a, Y - 0.27, mz + h + 0.05), 0.03, "warm")
g.box((cx, Y - 0.12, mz + 0.42), (1.3, 0.07, 0.82), 3)
g.box((cx, Y - 0.16, mz + 0.42), (1.2, 0.05, 0.72), 6)
g.ball((cx + 0.98, Y - 0.15, mz + 0.09), (0.13, 0.13, 0.13), 1)
g.ball((cx + 0.98, Y - 0.15, mz + 0.27), (0.09, 0.09, 0.09), 2)
obj(g.done("mantel", False))
im = cv2.imread("cabin_b.png")
(
    cv2.imwrite("art.png", im[int(4 * q0) : int(146 * q0), int(480 * q0) : int(730 * q0)])
    if (q0 := im.shape[0] / 150)
    else 0
)
m = diffuse("art", (1, 1, 1))
nt = m.node_tree
t = nt.nodes.new("ShaderNodeTexImage")
t.image = bpy.data.images.load(OUT + "art.png")
nt.links.new(t.outputs[0], [n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"][0].inputs["Base Color"])
picture(m, (cx, Y - 0.19, mz + 0.42), 1.12, 0.64)
# the tree and what's under it
tx, ty = X(752), yy(1.15)
hh = 2.62
obj(
    conifer(77, [s.nd, s.tr, s.sn], spread=0.34, snow=0, bare=0.09, levels=16, ragged=0.2),
    (tx, ty, 0),
    (0, 0, 0.5),
    hh / 10,
)
R = np.random.default_rng(8)
b = Parts([red, gold, blue, cream, green, plank])
for i in range(74):
    q = (i + 0.5) / 74
    tt = q**0.8 * 0.9 + 0.03
    a = -np.pi / 2 + (R.random() - 0.5) * 2.9
    rad = 0.33 * hh * (1 - tt) ** 0.8 * 0.95
    pt = (tx + rad * math.cos(a), ty + rad * math.sin(a), hh * (0.11 + 0.86 * tt))
    if i % 3 == 0:
        b.ball(pt, (0.05, 0.05, 0.05), i % 4)
    else:
        s.mark(pt, i % 5)
    if i % 4 == 1:
        lamp((1, 0.6, 0.25), 0.9, (pt[0], pt[1] - 0.1, pt[2]), 0.03, "warm")
s.mark((tx, ty, hh * 1.015), 9)
lamp((1, 0.66, 0.3), 7, (tx, ty - 1.2, 0.9), 0.2, "warm")
[
    lamp((1, 0.52, 0.2), e, (X(u), yy(q), z), 0.25, "warm")
    for u, q, z, e in (
        (92, 1.5, 2.4, 16),
        (222, 1.6, 2.3, 16),
        (352, 2.4, 2.4, 9),
        (905, 2.0, 2.4, 12),
        (1000, 1.7, 2.2, 14),
        (430, 3.6, 2.2, 9),
        (560, 5.5, 2.6, 16),
        (740, 4.5, 2.6, 12),
    )
]
for a, c, w, h, m, n in (
    (-0.72, 0.75, 0.42, 0.32, 0, 1),
    (-0.3, 0.95, 0.34, 0.46, 2, 3),
    (0.2, 0.9, 0.46, 0.28, 4, 1),
    (0.62, 0.8, 0.32, 0.4, 0, 3),
    (0.95, 0.6, 0.36, 0.24, 1, 0),
    (-1.02, 0.55, 0.3, 0.22, 4, 3),
):
    c0 = (tx + a, ty - c, h / 2 + 0.01)
    t = r.uniform(-0.3, 0.3)
    b.box(c0, (w, w * 0.85, h), m, rz=t)
    b.box(c0, (w * 0.17, w * 0.87, h * 1.02), n, rz=t)
    b.box(c0, (w * 1.02, w * 0.16, h * 1.02), n, rz=t)
    for e in (-1, 1):
        b.ball((c0[0] + e * 0.05, c0[1], h + 0.05), (0.065, 0.035, 0.04), n)
obj(b.done("gifts", False))


# chairs, a rug, shelves
def chair(x, y, rz, cloth, sc=1.0):
    c = Parts([cloth, s.dark, red, cream])
    c.box((0, 0, 0.36), (0.92, 0.86, 0.2), 0)
    c.box((0, 0.02, 0.5), (0.72, 0.78, 0.14), 0)
    c.box((0, 0.38, 0.82), (0.86, 0.2, 0.95), 0, rx=-0.14)
    for a in (-1, 1):
        c.box((a * 0.44, -0.02, 0.52), (0.17, 0.84, 0.36), 0)
        c.tube((a * 0.44, -0.46, 0.7), (a * 0.44, 0.36, 0.7), 0.1, 0, k=12)
        c.ball((a * 0.36, 0.40, 1.22), (0.15, 0.12, 0.15), 0)
    for a in (-1, 1):
        for e in (-1, 1):
            c.tube((a * 0.38, e * 0.34, 0.26), (a * 0.40, e * 0.36, 0), 0.035, 1, k=8)
    c.box((-0.12, 0.27, 1.02), (0.62, 0.12, 0.66), 2, rx=-0.14)
    for i in range(4):
        c.box((-0.36 + i * 0.16, 0.21, 1.02), (0.03, 0.02, 0.66), 3, rx=-0.14)
        c.box((-0.12, 0.20, 0.78 + i * 0.16), (0.62, 0.02, 0.03), 3, rx=-0.14)
    me = c.done("chair")
    o = obj(me, (x, y, 0), (0, 0, rz), sc)
    b = o.modifiers.new("b", "BEVEL")
    b.width = 0.05
    b.segments = 3
    b.limit_method = "ANGLE"


chair(X(478), yy(2.0), 0.72, teal, 1.12)
chair(X(668), yy(2.9), -0.95, teal, 0.0001)
for q, (R0, m) in enumerate(
    ((1.9, red), (1.72, cream), (1.6, red), (1.15, gold), (1.05, blue), (0.6, cream), (0.5, red))
):
    a = np.linspace(0, 2 * np.pi, 72, endpoint=False)
    obj(
        mesh(
            "rug",
            np.concatenate(
                [
                    np.stack(
                        [
                            cx + 0.1 + R0 * 1.08 * np.cos(a),
                            yy(2.75) + R0 * 0.78 * np.sin(a),
                            np.full(72, 0.012 + q * 0.004),
                        ],
                        1,
                    ),
                    [[cx + 0.1, yy(2.75), 0.012 + q * 0.004]],
                ]
            ),
            [[i, (i + 1) % 72, 72, 72] for i in range(72)],
            [m],
        )
    )
c = Parts([diffuse("cat", (0.62, 0.26, 0.07), tone=0.1), diffuse("cat2", (0.33, 0.11, 0.03)), cream])
c.ball((0, 0, 0.13), (0.33, 0.2, 0.15), 0, sub=3)
c.ball((-0.27, -0.09, 0.13), (0.125, 0.115, 0.105), 0, sub=3)
for a in (-0.33, -0.21):
    c.add(
        [[a - 0.045, -0.09, 0.2], [a + 0.045, -0.09, 0.21], [a, -0.08, 0.31], [a, -0.04, 0.2]],
        [[0, 1, 2, 2], [1, 3, 2, 2], [3, 0, 2, 2]],
        0,
    )
for i in range(6):
    a = -0.16 + i * 0.085
    c.tube((a, -0.16, 0.17), (a + 0.02, -0.02, 0.285), 0.016, 1, k=6)
pr = None
for i in range(12):
    a = -0.3 + i * 0.27
    pt = (0.12 + 0.3 * np.cos(a * 0.9) * (1 if i < 8 else 0.9) - 0.02 * i, -0.05 - 0.2 * np.sin(a * 0.75), 0.06)
    (c.tube(pr, pt, 0.05, 0, k=8) if pr else 0)
    pr = pt
c.done("cat", True)


def shelf(x, w, rows=5):
    c = Parts([s.dark, red, green, blue, cream, gold, teal])
    y = yy(0.28)
    H = 2.5
    for a in (-1, 1):
        c.box((x + a * w / 2, y, H / 2), (0.08, 0.42, H), 0)
    c.box((x, y + 0.18, H / 2), (w, 0.05, H), 0)
    for q in range(rows + 1):
        z = 0.06 + q * (H - 0.1) / rows
        c.box((x, y, z), (w, 0.42, 0.06), 0)
        u = x - w / 2 + 0.08
        while q < rows and u < x + w / 2 - 0.14:
            if r.random() < 0.1:
                c.ball((u + 0.09, y - 0.05, z + 0.13), (0.08, 0.08, 0.1), int(r.integers(1, 7)))
                u += 0.24
                continue
            b = r.uniform(0.045, 0.09)
            h = r.uniform(0.25, 0.38)
            c.box(
                (u + b / 2, y - 0.05, z + 0.03 + h / 2),
                (b * 0.94, 0.26, h),
                int(r.integers(1, 7)),
                ry=r.choice([0, 0, 0, 0.12]),
            )
            u += b
    obj(c.done("shelf"))


shelf(X(222), 2.1)
shelf(X(1000), 1.7)
shelf(X(838), 0.95)
d = Parts([green, s.dark, gold, pine, red])
x = X(92)
d.box((x, yy(0.08), 1.1), (1.25, 0.12, 2.3), 1)
d.box((x, yy(0.12), 1.08), (1.05, 0.12, 2.16), 0)
for z in (0.55, 1.55):
    for a in (-0.25, 0.25):
        d.box((x + a, yy(0.19), z), (0.36, 0.03, 0.72), 0)
d.ball((x + 0.42, yy(0.22), 1.05), (0.045, 0.045, 0.045), 2)
for a in np.linspace(0, 2 * np.pi, 120):
    d.spray((x + 0.25 * np.cos(a), yy(0.25), 1.62 + 0.25 * np.sin(a)), 0.13, 3, n=2)
for a in (-1, 1):
    d.ball((x + a * 0.09, yy(0.3), 1.36), (0.09, 0.04, 0.06), 4)
obj(d.done("door"))
t = Parts([s.dark, cream, s.fire, red])
x = X(420)
y = yy(1.7)
t.tube((x, y, 0.0), (x, y, 0.55), 0.05, 0)
t.tube((x, y, 0.55), (x, y, 0.6), 0.34, 0, k=24)
t.tube((x + 0.1, y, 0.6), (x + 0.1, y, 0.75), 0.065, 3, k=14)
t.tube((x - 0.12, y, 0.6), (x - 0.12, y, 0.86), 0.04, 1)
obj(t.done("table"))
s.mark((x - 0.12, y, 0.89), 6)
lamp((1, 0.6, 0.22), 3.5, (x - 0.12, y - 0.15, 0.98), 0.04, "warm")
# strung along the ceiling
for i in range(66):
    x = -11.4 + i * 0.35
    w = (x + 11.4) % 2.8 / 2.8
    s.mark((x, yy(0.2), 2.52 - 0.30 * 4 * w * (1 - w)), i % 5)
lamp((1, 0.40, 0.10), 330, (cx, Y - 0.25, 0.52), 0.22, "fire")
lamp((1, 0.46, 0.14), 120, (cx, Y - 1.0, 0.55), 0.5, "fire")
lamp((1, 0.35, 0.08), 26, (cx, Y + 0.35, 0.5), 0.2, "fire")
world((0.10, 0.10, 0.24), (0.18, 0.12, 0.18), 0.62)
s.mark((cx, Y + 0.12, 0.16), 20)
s.shoot("hearth", ("sun", "warm", "fire"), 7)
